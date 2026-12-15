using System;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

internal sealed class SetupWindow
{
    public readonly Window Window;
    private readonly DesktopServices service;
    private readonly TextBlock status;
    private readonly Button install;
    private readonly Button open;
    private readonly Button web;
    private readonly Brush panel = BrushFrom("#211C30");
    private readonly Brush accent = BrushFrom("#A78BFA");

    private static Brush BrushFrom(string value) => (Brush)new BrushConverter().ConvertFromString(value);

    public SetupWindow(DesktopServices service)
    {
        this.service = service;
        Window = new Window
        {
            Title = "Tify Plus", Width = 470, SizeToContent = SizeToContent.Height,
            ResizeMode = ResizeMode.NoResize, WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Background = BrushFrom("#14111E"), Foreground = Brushes.White,
            FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI"), FontSize = 14
        };
        TifyPlusLauncher.UseDarkCaption(Window);
        var body = new StackPanel { Margin = new Thickness(24) };
        var brand = new Border
        {
            Width = 42, Height = 42, CornerRadius = new CornerRadius(12), Background = accent,
            HorizontalAlignment = HorizontalAlignment.Left,
            Child = new TextBlock { Text = "T", FontSize = 27, FontWeight = FontWeights.Bold,
                Foreground = BrushFrom("#181326"), HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center }
        };
        body.Children.Add(brand);
        body.Children.Add(new TextBlock { Text = "Tify Plus", FontSize = 30, FontWeight = FontWeights.SemiBold,
            Margin = new Thickness(0, 10, 0, 0) });
        body.Children.Add(new TextBlock { Text = "Spotify içindeki Tema Stüdyosu", Foreground = BrushFrom("#C4B9D8"),
            Margin = new Thickness(0, 2, 0, 16) });
        status = new TextBlock { TextWrapping = TextWrapping.Wrap, Foreground = BrushFrom("#D8D0E5"),
            LineHeight = 21 };
        body.Children.Add(new Border { Background = panel, CornerRadius = new CornerRadius(12),
            Padding = new Thickness(14), Child = status, Margin = new Thickness(0, 0, 0, 16) });
        install = MakeButton("Kur veya güncelle", true);
        open = MakeButton("Spotify’ı aç", false);
        web = MakeButton("Web stüdyosu", false);
        body.Children.Add(install);
        var links = new WrapPanel();
        links.Children.Add(open);
        links.Children.Add(web);
        body.Children.Add(links);
        Window.Content = body;
        install.Click += async (s, e) => await Install();
        open.Click += (s, e) => { try { OpenSpotify(); } catch (Exception error) { status.Text = error.Message; } };
        web.Click += (s, e) => Process.Start(new ProcessStartInfo("https://tifyplus.com/themes/") { UseShellExecute = true });
        Refresh();
    }

    private Button MakeButton(string text, bool primary)
    {
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(10));
        border.SetValue(Border.BackgroundProperty, primary ? accent : panel);
        border.SetValue(Border.PaddingProperty, new Thickness(14, 10, 14, 10));
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(ContentPresenter.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        border.AppendChild(content);
        return new Button
        {
            Content = text, Foreground = primary ? BrushFrom("#181326") : Brushes.White,
            FontWeight = FontWeights.SemiBold, BorderThickness = new Thickness(0),
            Margin = new Thickness(0, 0, 8, 8),
            Template = new ControlTemplate(typeof(Button)) { VisualTree = border }
        };
    }

    private void Refresh()
    {
        try
        {
            var state = service.Inspect();
            bool repair = service.RepairEnabled();
            status.Text = "Spotify · " + state.Spotify + "\nMarketplace · " + state.Marketplace +
                "\nOtomatik onarım · " + (repair ? "Etkin" : "Kapalı");
            install.Content = repair ? "Spotify bağlantısını güncelle" : "Kur ve otomatik onarımı aç";
        }
        catch (Exception error) { status.Text = error.Message; }
    }

    private static string SpotifyPath()
    {
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Spotify", "Spotify.exe");
    }

    private static void OpenSpotify()
    {
        if (!File.Exists(SpotifyPath())) throw new FileNotFoundException("Spotify masaüstü kurulumu bulunamadı.");
        Process.Start(new ProcessStartInfo(SpotifyPath()) { UseShellExecute = true });
    }

    private async Task Install()
    {
        install.IsEnabled = open.IsEnabled = web.IsEnabled = false;
        bool reopen = false;
        try
        {
            status.Text = "Ayarlar yedekleniyor…";
            using (var backup = service.Run("BackupSettings", null, 0, 0))
            {
                await Task.Run(() => backup.WaitForExit());
                if (backup.ExitCode != 0) throw new Exception("Ayarlar yedeklenemedi.");
            }
            status.Text = "Spotify güvenle kapatılıyor…";
            await Task.Run(() =>
            {
                var processes = Process.GetProcessesByName("Spotify");
                reopen = processes.Length > 0;
                foreach (var process in processes)
                {
                    try { if (process.MainWindowHandle != IntPtr.Zero) process.CloseMainWindow(); }
                    finally { process.Dispose(); }
                }
                for (int i = 0; i < 30 && Process.GetProcessesByName("Spotify").Length > 0; i++) System.Threading.Thread.Sleep(1000);
                if (Process.GetProcessesByName("Spotify").Length > 0) throw new Exception("Spotify kapanmadı. Kurulum yapılmadı.");
            });
            status.Text = "Spotify içine Tify Plus kuruluyor…";
            using (var worker = service.Run("InstallTifyApp", null, 0, 0))
            {
                await Task.Run(() => worker.WaitForExit());
                if (worker.ExitCode != 0) throw new Exception(service.ReadResult()?.message ?? "Kurulum tamamlanamadı.");
            }
            await Task.Run(() => service.SetRepair(true));
            Refresh();
            status.Text += "\nKurulum tamamlandı. Spotify’da Tify Plus kısayolunu kullan.";
        }
        catch (Exception error) { status.Text = error.Message; }
        finally
        {
            if (reopen && Process.GetProcessesByName("Spotify").Length == 0 && File.Exists(SpotifyPath()))
                try { OpenSpotify(); } catch { }
            install.IsEnabled = open.IsEnabled = web.IsEnabled = true;
        }
    }
}
