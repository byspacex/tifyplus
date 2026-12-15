using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Principal;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Windows.Media;
using System.Windows.Media.Imaging;

internal sealed class DesktopServices
{
    private readonly JavaScriptSerializer json = new JavaScriptSerializer();
    private readonly string local = Environment.GetEnvironmentVariable("LOCALAPPDATA");
    private readonly string roaming = Environment.GetEnvironmentVariable("APPDATA");
    private readonly string root = AppDomain.CurrentDomain.BaseDirectory;
    private readonly string account;
    private readonly string taskName;
    public readonly string Home;
    public readonly string App;

    public DesktopServices()
    {
        Home = Path.Combine(local, "TifyPlus");
        App = Path.Combine(root, "app");
        using (var identity = WindowsIdentity.GetCurrent())
        {
            account = identity.Name;
            taskName = "TifyPlus-SpotifyRepair-" + identity.User.Value;
        }
    }

    public Catalog ReadCatalog()
    {
        var bundled = ReadCatalogAt(Path.Combine(App, "theme-catalog"));
        try
        {
            var cached = ReadCatalogAt(Path.Combine(Home, "catalog-cache"));
            if (cached.serial > bundled.serial) return cached;
        }
        catch (IOException) { }
        catch (ArgumentException) { }
        catch (InvalidOperationException) { }
        return bundled;
    }

    private Catalog ReadCatalogAt(string location)
    {
        var result = json.Deserialize<Catalog>(File.ReadAllText(Path.Combine(location, "catalog.json")));
        if (result == null || result.schema != 1 || result.serial < 1 ||
            result.themes == null || result.themes.Length == 0)
            throw new InvalidDataException("Tema kataloğu okunamadı.");
        result.Root = location;
        return result;
    }

    public HashSet<string> ReadFavorites()
    {
        try
        {
            return new HashSet<string>(json.Deserialize<string[]>(File.ReadAllText(Path.Combine(Home, "favorites.json"))) ?? new string[0]);
        }
        catch (IOException) { return new HashSet<string>(); }
        catch (ArgumentException) { return new HashSet<string>(); }
    }

    public void SaveFavorites(HashSet<string> favorites)
    {
        Directory.CreateDirectory(Home);
        string file = Path.Combine(Home, "favorites.json");
        string staging = file + "." + Guid.NewGuid().ToString("N");
        File.WriteAllText(staging, json.Serialize(favorites.ToArray()));
        try
        {
            if (File.Exists(file)) File.Replace(staging, file, null);
            else File.Move(staging, file);
        }
        finally { File.Delete(staging); }
    }

    public OperationResult ReadResult()
    {
        try { return json.Deserialize<OperationResult>(File.ReadAllText(Path.Combine(Home, "status.json"))); }
        catch (IOException) { return null; }
        catch (ArgumentException) { return null; }
    }

    public SystemState Inspect()
    {
        string config = Environment.GetEnvironmentVariable("SPICETIFY_CONFIG") ?? Path.Combine(roaming, "spicetify");
        string ini = Path.Combine(config, "config-xpui.ini");
        string spotify = Setting(ini, "Setting", "spotify_path");
        spotify = spotify.Length == 0 ? Path.Combine(roaming, "Spotify") : Environment.ExpandEnvironmentVariables(spotify);
        string exe = Path.Combine(spotify, "Spotify.exe");
        string currentTheme = Setting(ini, "Setting", "current_theme");
        string color = Setting(ini, "Setting", "color_scheme");
        string marketFallback = Path.Combine(config, "Themes", "marketplace", "tifyplus-theme.txt");
        string appearanceName = currentTheme;
        if (currentTheme == "marketplace" && File.Exists(marketFallback))
            appearanceName = "Tify Plus / " + File.ReadAllText(marketFallback).Trim();
        bool marketFiles = File.Exists(Path.Combine(config, "CustomApps", "marketplace", "index.js"));
        bool marketEnabled = Setting(ini, "AdditionalOptions", "custom_apps").Split('|').Contains("marketplace");
        string appStatus = "Kurulum bulunamadı";
        if (spotify.IndexOf(@"\WindowsApps\", StringComparison.OrdinalIgnoreCase) >= 0 ||
            (!File.Exists(exe) && Directory.Exists(Path.Combine(local, "Packages", "SpotifyAB.SpotifyMusic_zpdnekdrzrea0"))))
            appStatus = "Microsoft Store sürümü";
        else if (File.Exists(exe))
        {
            string version = FileVersionInfo.GetVersionInfo(exe).ProductVersion;
            appStatus = "Sürüm " + (String.IsNullOrWhiteSpace(version) ? "okunamadı" : version);
            string appearance = File.Exists(Path.Combine(spotify, "Apps", "xpui.spa"))
                ? "Özgün görünüm"
                : String.IsNullOrEmpty(currentTheme) ? "Görünüm durumu bilinmiyor" : appearanceName + " · " + color;
            appStatus += Environment.NewLine + appearance;
        }
        var processes = Process.GetProcessesByName("Spotify");
        if (processes.Length != 0) appStatus += Environment.NewLine + "Spotify açık";
        foreach (var process in processes) process.Dispose();
        bool cli = File.Exists(Path.Combine(local, "spicetify", "spicetify.exe")) ||
            (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';')
                .Where(path => !String.IsNullOrWhiteSpace(path))
                .Any(path => File.Exists(Path.Combine(path.Trim().Trim('"'), "spicetify.exe")));
        return new SystemState
        {
            Spotify = appStatus,
            Cli = cli ? "Kurulu" : "Kurulum bulunamadı",
            Marketplace = marketFiles ? (marketEnabled ? "Etkin" : "Kurulu · devre dışı") : "Kurulum bulunamadı"
        };
    }

    internal static string Setting(string file, string section, string key)
    {
        if (!File.Exists(file)) return "";
        bool selected = false;
        foreach (string raw in File.ReadAllLines(file))
        {
            string line = raw.Trim();
            if (line.StartsWith("[") && line.EndsWith("]"))
                selected = String.Equals(line.Trim('[', ']'), section, StringComparison.OrdinalIgnoreCase);
            else if (selected)
            {
                int equals = line.IndexOf('=');
                if (equals >= 0 && String.Equals(line.Substring(0, equals).Trim(), key, StringComparison.OrdinalIgnoreCase))
                    return line.Substring(equals + 1).Trim().Trim('"');
            }
        }
        return "";
    }

    private static dynamic TaskService()
    {
        dynamic service = Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service", true));
        service.Connect();
        return service;
    }

    private dynamic ReadTask(dynamic folder)
    {
        try { return folder.GetTask(taskName); }
        catch (Exception error) when (error.HResult == unchecked((int)0x80070002) ||
                                     error.HResult == unchecked((int)0x8004130F))
        { return null; }
    }

    public bool RepairEnabled()
    {
        dynamic folder = TaskService().GetFolder(@"\");
        dynamic task = ReadTask(folder);
        return task != null && (bool)task.Enabled && !File.Exists(Path.Combine(Home, "repair-paused"));
    }

    public void SetRepair(bool enabled)
    {
        dynamic service = TaskService();
        dynamic folder = service.GetFolder(@"\");
        if (!enabled)
        {
            if (ReadTask(folder) != null) folder.DeleteTask(taskName, 0);
            try { folder.DeleteTask(taskName + "-Bridge", 0); } catch (Exception) { }
            return;
        }

        string release = File.ReadAllText(Path.Combine(App, "release.txt")).Trim();
        if (!Regex.IsMatch(release, "^[a-f0-9]{16}$")) throw new InvalidDataException("Paket kimliği okunamadı.");
        string destination = Path.Combine(Home, "app-" + release);
        if (!Directory.Exists(destination))
        {
            Directory.CreateDirectory(Home);
            string staging = Path.Combine(Home, Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(staging);
            try
            {
                foreach (string name in new[] { "Maintenance.ps1", "Catalog.ps1" })
                    File.Copy(Path.Combine(App, name), Path.Combine(staging, name));
                foreach (string name in new[] { "tifyplus", "theme-catalog" })
                    CopyDirectory(Path.Combine(App, name), Path.Combine(staging, name));
                File.Copy(Path.Combine(root, "TifyPlus.exe"), Path.Combine(staging, "TifyPlus.exe"));
                Directory.Move(staging, destination);
            }
            finally { if (Directory.Exists(staging)) Directory.Delete(staging, true); }
        }

        dynamic definition = service.NewTask(0);
        definition.RegistrationInfo.Description = "Checks whether Spotify customizations need repair.";
        definition.Principal.UserId = account;
        definition.Principal.LogonType = 3;
        definition.Principal.RunLevel = 0;
        definition.Settings.MultipleInstances = 2;
        definition.Settings.DisallowStartIfOnBatteries = false;
        definition.Settings.StopIfGoingOnBatteries = false;
        definition.Settings.ExecutionTimeLimit = "PT25M";
        dynamic logon = definition.Triggers.Create(9);
        logon.UserId = account;
        dynamic repeat = definition.Triggers.Create(1);
        repeat.StartBoundary = DateTime.Now.AddMinutes(1).ToString("yyyy-MM-ddTHH:mm:ss", CultureInfo.InvariantCulture);
        repeat.Repetition.Interval = "PT5M";
        dynamic action = definition.Actions.Create(0);
        action.Path = Path.Combine(destination, "TifyPlus.exe");
        action.WorkingDirectory = destination;
        action.Arguments = "--scheduled";
        folder.RegisterTaskDefinition(taskName, definition, 6, account, null, 3, null);
        dynamic bridge = service.NewTask(0);
        bridge.RegistrationInfo.Description = "Connects the Spotify Tify Plus page to local theme maintenance.";
        bridge.Principal.UserId = account;
        bridge.Principal.LogonType = 3;
        bridge.Principal.RunLevel = 0;
        bridge.Settings.MultipleInstances = 2;
        bridge.Settings.DisallowStartIfOnBatteries = false;
        bridge.Settings.StopIfGoingOnBatteries = false;
        bridge.Settings.ExecutionTimeLimit = "PT0S";
        dynamic bridgeLogon = bridge.Triggers.Create(9);
        bridgeLogon.UserId = account;
        dynamic bridgeAction = bridge.Actions.Create(0);
        bridgeAction.Path = Path.Combine(destination, "TifyPlus.exe");
        bridgeAction.WorkingDirectory = destination;
        bridgeAction.Arguments = "--bridge";
        try
        {
            dynamic previous = folder.GetTask(taskName + "-Bridge");
            previous.Stop(0);
            for (int i = 0; i < 20 && (int)previous.State == 4; i++)
                System.Threading.Thread.Sleep(100);
        }
        catch (Exception) { }
        dynamic registered = folder.RegisterTaskDefinition(taskName + "-Bridge", bridge, 6, account, null, 3, null);
        File.Delete(Path.Combine(Home, "repair-paused"));
        if (File.Exists(Path.Combine(Home, "bridge.key")))
        {
            System.Threading.Thread.Sleep(1000);
            registered.Run(null);
            for (int attempt = 0; attempt < 20; attempt++)
            {
                try
                {
                    using (var client = new System.Net.Sockets.TcpClient())
                    {
                        client.Connect(System.Net.IPAddress.Loopback, 47831);
                        return;
                    }
                }
                catch (System.Net.Sockets.SocketException) { }
                if (attempt == 8) { try { registered.Run(null); } catch (Exception) { } }
                System.Threading.Thread.Sleep(300);
            }
            throw new IOException("Yerel Spotify bağlantısı başlatılamadı. Windows görevini kontrol edin.");
        }
    }

    private static void CopyDirectory(string source, string destination)
    {
        Directory.CreateDirectory(destination);
        foreach (string file in Directory.GetFiles(source))
            File.Copy(file, Path.Combine(destination, Path.GetFileName(file)));
        foreach (string directory in Directory.GetDirectories(source))
            CopyDirectory(directory, Path.Combine(destination, Path.GetFileName(directory)));
    }

    public Process Run(string action, Theme theme, int variant, int serial)
    {
        string args = "-Action " + action;
        if (theme != null)
        {
            if (!Regex.IsMatch(theme.id, "^[a-z][a-z0-9-]{0,35}$")) throw new InvalidDataException("Tema kimliği geçersiz.");
            args += String.Format(CultureInfo.InvariantCulture, " -ThemeId {0} -Variant {1} -CatalogSerial {2}", theme.id, variant, serial);
        }
        return StartWorker(Path.Combine(App, "Maintenance.ps1"), args);
    }

    public static Process StartWorker(string script, string args)
    {
        if (!File.Exists(script)) throw new FileNotFoundException("ZIP paketinin tamamını çıkarın.", script);
        return Process.Start(new ProcessStartInfo
        {
            FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
            Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\" " + args,
            WorkingDirectory = Path.GetDirectoryName(script),
            UseShellExecute = false,
            CreateNoWindow = true
        });
    }

    public static ImageSource ReadImage(string file, int requestedWidth = 0)
    {
        try
        {
            if (!File.Exists(file)) return null;
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.CreateOptions = BitmapCreateOptions.IgnoreImageCache;
            image.UriSource = new Uri(file);
            if (requestedWidth > 0) image.DecodePixelWidth = requestedWidth;
            image.EndInit();
            image.Freeze();
            return image;
        }
        catch (IOException) { return null; }
        catch (NotSupportedException) { return null; }
    }
}

public sealed class Catalog
{
    public int schema { get; set; }
    public int serial { get; set; }
    public Theme[] themes { get; set; }
    public string Root { get; set; }

    public string ImagePath(Theme theme, Variant variant)
    {
        string expected = "^" + Regex.Escape(theme.id) + "/[a-z0-9_-]+\\.(jpg|png)$";
        return Regex.IsMatch(variant.image, expected)
            ? Path.Combine(Root, variant.image.Replace('/', Path.DirectorySeparatorChar))
            : Path.Combine(Root, "missing");
    }
}

public sealed class Theme
{
    public string id { get; set; }
    public string name { get; set; }
    public string author { get; set; }
    public string group { get; set; }
    public string source { get; set; }
    public string compatibility { get; set; }
    public Dictionary<string, string> description { get; set; }
    public Variant[] variants { get; set; }
    public string DisplayName => name;
    public string ColorCount => variants.Length + " renk";
    public ImageSource Thumbnail { get; set; }
}

public sealed class Variant
{
    public string scheme { get; set; }
    public string image { get; set; }
}

public sealed class OperationResult
{
    public string action { get; set; }
    public string message { get; set; }
    public string time { get; set; }
    public bool success { get; set; }
}

internal sealed class SystemState
{
    public string Spotify { get; set; }
    public string Cli { get; set; }
    public string Marketplace { get; set; }
}
