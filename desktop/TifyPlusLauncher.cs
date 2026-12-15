using System;
using System.IO;
using System.Windows;
using System.Windows.Interop;
using System.Runtime.InteropServices;

internal static class TifyPlusLauncher
{
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

    public static void UseDarkCaption(Window window)
    {
        window.SourceInitialized += (sender, args) =>
        {
            var handle = new WindowInteropHelper(window).Handle;
            int enabled = 1;
            if (DwmSetWindowAttribute(handle, 20, ref enabled, sizeof(int)) != 0)
                DwmSetWindowAttribute(handle, 19, ref enabled, sizeof(int));
        };
    }

    [STAThread]
    private static int Main(string[] args)
    {
        bool scheduled = args.Length == 1 && args[0] == "--scheduled";
        bool bridge = args.Length == 1 && args[0] == "--bridge";
        bool enable = args.Length == 1 && args[0] == "--enable-repair";
        bool studio = args.Length == 1 && args[0] == "--studio";
        if (!scheduled && !bridge && !enable && !studio && args.Length != 0) return 2;
        try
        {
            if (bridge) return SpotifyBridge.Run();
            if (enable) { new DesktopServices().SetRepair(true); return 0; }
            if (scheduled)
            {
                string worker = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Maintenance.ps1");
                using (var child = DesktopServices.StartWorker(worker, "-Action ScheduledRepair"))
                {
                    child.WaitForExit();
                    return child.ExitCode;
                }
            }
            var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
            var services = new DesktopServices();
            return app.Run(studio ? new StudioWindow(services).Window : new SetupWindow(services).Window);
        }
        catch (Exception error)
        {
            if (!scheduled) MessageBox.Show(error.Message, "Tify Plus Desktop", MessageBoxButton.OK, MessageBoxImage.Error);
            return 1;
        }
    }
}
