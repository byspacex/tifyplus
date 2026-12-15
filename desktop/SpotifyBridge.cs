using System;
using System.Diagnostics;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

internal static class SpotifyBridge
{
    private static readonly string Home = Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA"), "TifyPlus");
    private static int working;
    private static string key;
    private static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024 };

    public static int Run()
    {
        bool owns;
        using (var mutex = new Mutex(true, "Local\\TifyPlusSpotifyBridge", out owns))
        {
            if (!owns) return 0;
            try
            {
                key = File.ReadAllText(Path.Combine(Home, "bridge.key")).Trim();
                if (!Regex.IsMatch(key, "^[a-f0-9]{64}$")) return 1;
                var listener = new TcpListener(IPAddress.Loopback, 47831);
                listener.Start(8);
                try
                {
                    while (true)
                    {
                        using (var client = listener.AcceptTcpClient())
                        {
                            try { Handle(client); } catch (IOException) { } catch (SocketException) { }
                            catch (Exception error) { Log(error.Message); }
                        }
                    }
                }
                finally { listener.Stop(); }
            }
            catch (Exception error) { Log(error.Message); return 1; }
            finally { mutex.ReleaseMutex(); }
        }
    }

    private static void Log(string message)
    {
        try { Directory.CreateDirectory(Home); File.AppendAllText(Path.Combine(Home, "bridge.log"), DateTime.Now.ToString("s") + " " + message + Environment.NewLine); }
        catch (IOException) { }
    }

    private static void Handle(TcpClient client)
    {
        client.ReceiveTimeout = 4000;
        client.SendTimeout = 4000;
        var stream = client.GetStream();
        var bytes = new MemoryStream();
        int value;
        while ((value = stream.ReadByte()) >= 0 && bytes.Length < 8192)
        {
            bytes.WriteByte((byte)value);
            if (bytes.Length >= 4)
            {
                var buffer = bytes.GetBuffer();
                int n = (int)bytes.Length;
                if (buffer[n-4] == 13 && buffer[n-3] == 10 && buffer[n-2] == 13 && buffer[n-1] == 10) break;
            }
        }
        var lines = Encoding.ASCII.GetString(bytes.ToArray()).Split(new[] { "\r\n" }, StringSplitOptions.None);
        string origin = "", token = "", length = "", host = "";
        foreach (string line in lines)
        {
            int colon = line.IndexOf(':');
            if (colon < 0) continue;
            string name = line.Substring(0, colon).Trim().ToLowerInvariant(), val = line.Substring(colon + 1).Trim();
            if (name == "origin") origin = val;
            if (name == "x-tify-key") token = val;
            if (name == "content-length") length = val;
            if (name == "host") host = val;
        }
        bool allowed = origin == "" || origin == "null" || origin == "https://xpui.app.spotify.com" ||
            origin == "https://open.spotify.com";
        if (!allowed || host != "127.0.0.1:47831") { Respond(stream, 403, "", ""); return; }
        if (lines[0] == "OPTIONS /apply HTTP/1.1" || lines[0] == "OPTIONS /catalog HTTP/1.1" ||
            lines[0] == "OPTIONS /cached-catalog HTTP/1.1")
        { Respond(stream, 204, "", origin); return; }
        int count;
        bool catalogRequest = lines[0] == "POST /catalog HTTP/1.1";
        bool cacheRequest = lines[0] == "POST /cached-catalog HTTP/1.1";
        if ((!catalogRequest && !cacheRequest && lines[0] != "POST /apply HTTP/1.1") || token != key || !Int32.TryParse(length, out count) || count < 1 || count > 1024)
        { Respond(stream, 403, "", origin); return; }
        byte[] body = new byte[count];
        int read = 0;
        while (read < count)
        {
            int n = stream.Read(body, read, count - read);
            if (n == 0) { Respond(stream, 400, "", origin); return; }
            read += n;
        }
        if (cacheRequest) { Respond(stream, 200, ReadCatalog(), origin); return; }
        if (catalogRequest)
        {
            if (Interlocked.CompareExchange(ref working, 1, 0) != 0) { Respond(stream, 409, "", origin); return; }
            try
            {
                string script = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Maintenance.ps1");
                using (var worker = DesktopServices.StartWorker(script, "-Action RefreshCatalog"))
                {
                    if (!worker.WaitForExit(90000) || worker.ExitCode != 0) { Respond(stream, 503, "", origin); return; }
                }
                Respond(stream, 200, ReadCatalog(), origin);
            }
            finally { Interlocked.Exchange(ref working, 0); }
            return;
        }
        var request = Json.DeserializeObject(Encoding.UTF8.GetString(body)) as System.Collections.Generic.Dictionary<string, object>;
        object idValue, variantValue;
        if (request == null || !request.TryGetValue("id", out idValue) || !request.TryGetValue("variant", out variantValue))
        { Respond(stream, 400, "", origin); return; }
        string id = idValue as string;
        int variant;
        if (id == null || !Regex.IsMatch(id, "^[a-z][a-z0-9-]{0,35}$") ||
            !Int32.TryParse(Convert.ToString(variantValue), out variant) || variant < 0 || variant > 24)
        { Respond(stream, 400, "", origin); return; }
        if (Interlocked.CompareExchange(ref working, 1, 0) != 0) { Respond(stream, 409, "", origin); return; }
        Respond(stream, 202, "{\"accepted\":true}", origin);
        ThreadPool.QueueUserWorkItem(_ =>
        {
            try { Thread.Sleep(700); Apply(id, variant); }
            catch (Exception error) { Log(error.Message); }
            finally { Interlocked.Exchange(ref working, 0); }
        });
    }

    private static string ReadCatalog()
    {
        string root = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "theme-catalog");
        string cached = Path.Combine(Home, "catalog-cache");
        Func<string, Dictionary<string, object>> read = folder =>
            Json.Deserialize<Dictionary<string, object>>(File.ReadAllText(Path.Combine(folder, "catalog.json")));
        var catalog = read(root);
        if (File.Exists(Path.Combine(cached, "catalog.json")))
        {
            var next = read(cached);
            if (Convert.ToInt32(next["serial"]) > Convert.ToInt32(catalog["serial"])) { root = cached; catalog = next; }
        }
        var result = new List<object>();
        foreach (object raw in (System.Collections.IEnumerable)catalog["themes"])
        {
            var theme = (Dictionary<string, object>)raw;
            string id = Convert.ToString(theme["id"]);
            if (!Regex.IsMatch(id, "^[a-z][a-z0-9-]{0,35}$")) throw new InvalidDataException("Invalid catalog ID.");
            var variants = new List<object>();
            foreach (object v in (System.Collections.IEnumerable)theme["variants"])
            {
                var variant = (Dictionary<string, object>)v;
                string image = Convert.ToString(variant["image"]);
                if (!Regex.IsMatch(image, "^" + id + "/[a-z0-9_-]+\\.(jpg|png)$")) throw new InvalidDataException("Invalid preview.");
                byte[] bytes = File.ReadAllBytes(Path.Combine(root, image.Replace('/', Path.DirectorySeparatorChar)));
                if (bytes.Length > 8 * 1024 * 1024) throw new InvalidDataException("Preview too large.");
                variants.Add(new { scheme = variant["scheme"], image = "data:image/" + (image.EndsWith(".png") ? "png" : "jpeg") + ";base64," + Convert.ToBase64String(bytes) });
            }
            result.Add(new { id, name = theme["name"], author = theme["author"], group = theme["group"],
                source = theme["source"], compatibility = theme["compatibility"], variants });
        }
        return Json.Serialize(new { themes = result });
    }

    private static void Respond(Stream stream, int status, string body, string origin)
    {
        string cors = origin.Length == 0 ? "" : "Access-Control-Allow-Origin: " + origin + "\r\nVary: Origin\r\n";
        byte[] data = Encoding.UTF8.GetBytes(body);
        string header = "HTTP/1.1 " + status + " Response\r\n" + cors +
            "Access-Control-Allow-Methods: POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type, X-Tify-Key\r\n" +
            "Access-Control-Allow-Private-Network: true\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: " +
            data.Length + "\r\nConnection: close\r\n\r\n";
        byte[] prefix = Encoding.ASCII.GetBytes(header);
        stream.Write(prefix, 0, prefix.Length);
        stream.Write(data, 0, data.Length);
    }

    private static void Apply(string id, int variant)
    {
        var spotify = Process.GetProcessesByName("Spotify");
        bool wasOpen = spotify.Length > 0;
        string executable = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Spotify", "Spotify.exe");
        try
        {
            foreach (var process in spotify)
            {
                try { if (process.MainWindowHandle != IntPtr.Zero) process.CloseMainWindow(); }
                catch (InvalidOperationException) { }
            }
            for (int i = 0; i < 30 && Process.GetProcessesByName("Spotify").Length > 0; i++) Thread.Sleep(1000);
            if (Process.GetProcessesByName("Spotify").Length > 0) { Log("Spotify could not close safely. Theme was not applied."); return; }
            string script = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Maintenance.ps1");
            using (var worker = DesktopServices.StartWorker(script, "-Action ApplyTheme -ThemeId " + id + " -Variant " + variant))
            {
                worker.WaitForExit();
                Log("Apply " + id + " exit " + worker.ExitCode);
            }
        }
        finally
        {
            foreach (var process in spotify) process.Dispose();
            if (wasOpen && File.Exists(executable))
                Process.Start(new ProcessStartInfo(executable) { UseShellExecute = true });
        }
    }
}
