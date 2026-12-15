using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

internal static class TifyPlusLauncher
{
    [STAThread]
    private static int Main(string[] args)
    {
        bool scheduled = args.Length == 1 && args[0] == "--scheduled";
        if (!scheduled && args.Length != 0) return 2;

        try
        {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            string script = scheduled
                ? Path.Combine(root, "Maintenance.ps1")
                : Path.Combine(root, "app", "TifyPlus.ps1");
            if (!File.Exists(script))
                throw new FileNotFoundException("Tify Plus dosyalarını ZIP arşivinden tamamen çıkarın.");

            string powershell = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo
            {
                FileName = powershell,
                Arguments = (scheduled ? "-NonInteractive " : "-STA ") +
                    "-NoProfile -ExecutionPolicy Bypass -File \"" + script + "\"" +
                    (scheduled ? " -Action ScheduledRepair" : ""),
                WorkingDirectory = Path.GetDirectoryName(script),
                UseShellExecute = false,
                CreateNoWindow = true
            };
            using (var child = Process.Start(start))
            {
                child.WaitForExit();
                return child.ExitCode;
            }
        }
        catch (Exception error)
        {
            if (!scheduled)
                MessageBox.Show(error.Message, "Tify Plus Desktop", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
