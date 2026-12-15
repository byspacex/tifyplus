using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Threading;

internal sealed class StudioWindow
{
    public readonly Window Window;
    private readonly DesktopServices service;
    private readonly HashSet<string> favorites;
    private readonly DispatcherTimer timer;
    private readonly Button[] maintenance;
    private Catalog catalog;
    private Theme theme;
    private int variant;
    private string section = "Discover";
    private string category = "";
    private bool busy;
    private string lastReport;

    public StudioWindow(DesktopServices service)
    {
        this.service = service;
        favorites = service.ReadFavorites();
        using (var stream = File.OpenRead(Path.Combine(service.App, "Studio.xaml")))
            Window = (Window)XamlReader.Load(stream);
        TifyPlusLauncher.UseDarkCaption(Window);
        Window.FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
        Window.Icon = Get<Image>("Brand").Source = DesktopServices.ReadImage(Path.Combine(service.App, "brand.png"));
        maintenance = new[] { "RefreshCatalog", "RepairNow", "UpdateCli", "UpdateMarketplace", "InstallTifyApp", "BackupSettings", "RestoreSpotify", "EnableRepair" }
            .Select(Get<Button>).ToArray();
        LoadCatalog();
        BindEvents();
        ShowPage("Discover");
        Post("Spotify tema kataloğu");
        timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        timer.Tick += (sender, args) => { if (!busy) ShowResult(); };
        Window.Closed += (sender, args) => timer.Stop();
        timer.Start();
        ShowResult();
    }

    private T Get<T>(string name) where T : class => (T)Window.FindName(name);
    private Brush Tone(string name) => (Brush)Window.Resources[name];
    private void Text(string name, string value) => Get<TextBlock>(name).Text = value;
    private void Post(string value) => Text("Status", value);
    private void Click(string name, Action action) => Get<Button>(name).Click += (sender, args) => Try(action);

    private void Try(Action run)
    {
        try { run(); }
        catch (Exception error) { Post(error.Message); }
    }

    private void BindEvents()
    {
        Click("Discover", () => ShowPage("Discover"));
        Click("Favorites", () => ShowPage("Favorites"));
        Click("SystemNav", () => ShowPage("SystemNav"));
        Click("PreviousTheme", () => StepTheme(-1));
        Click("NextTheme", () => StepTheme(1));
        Click("OpenWeb", () => Open("https://tifyplus.com/themes/?lang=tr"));
        Click("OpenLog", () => OpenLocal(Path.Combine(service.Home, "maintenance.log"), "Henüz işlem kaydı yok."));
        Click("OpenBackups", () => OpenLocal(Path.Combine(service.Home, "backups"), "Henüz ayar yedeği yok."));
        Click("ThemeSource", () =>
        {
            if (theme != null && Regex.IsMatch(theme.source, "^https://github\\.com/(spicetify/spicetify-themes|byspacex/tifyplus)/tree/[a-f0-9]{40}/[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*$"))
                Open(theme.source);
        });
        Click("LargePreview", ShowPreview);
        Click("Favorite", () =>
        {
            if (theme == null) return;
            if (!favorites.Remove(theme.id)) favorites.Add(theme.id);
            service.SaveFavorites(favorites);
            if (section == "Favorites") Filter();
            else UpdateActions();
        });
        Click("ApplyTheme", () =>
        {
            if (Confirm("Temayı uygula", "Bu temanın görünümü kurulu Spotify sürümünde doğrulanmadı. Uygulamadan önce Spotify’ı kapat.", "Temayı uygula"))
                Run("ApplyTheme", theme);
        });
        Click("UpdateTheme", () => Run("UpdateTheme", theme));
        Click("RefreshCatalog", () => Run("RefreshCatalog"));
        Click("RepairNow", () => Run("Repair"));
        Click("UpdateCli", () => Run("UpdateCli"));
        Click("UpdateMarketplace", () => Run("Marketplace"));
        Click("InstallTifyApp", () =>
        {
            if (Confirm("Spotify içine Tify Plus kur", "Ayarların yedeklenir. Kurulum için Spotify’ı kapat ve ardından devam et.", "Kur"))
                Run("InstallTifyApp");
        });
        Click("BackupSettings", () => Run("BackupSettings"));
        Click("RestoreSpotify", () =>
        {
            if (Confirm("Özgün Spotify görünümü", "Spotify’ın özgün görünümü geri yüklenecek ve otomatik onarım duracak.", "Geri yükle"))
                Run("Restore");
        });
        Click("EnableRepair", ToggleRepair);
        foreach (string name in new[] { "FilterAll", "FilterMinimal", "FilterDark", "FilterColor" })
            Get<RadioButton>(name).Checked += (sender, args) =>
            {
                category = (string)((RadioButton)sender).Tag ?? "";
                Try(Filter);
            };
        Get<TextBox>("Search").TextChanged += (sender, args) => Try(Filter);
        Get<ListBox>("ThemeList").SelectionChanged += (sender, args) => Try(SelectTheme);
        Window.PreviewKeyDown += (sender, args) =>
        {
            if (args.Key != Key.F || Keyboard.Modifiers != ModifierKeys.Control) return;
            if (section == "SystemNav") ShowPage("Discover");
            Get<TextBox>("Search").Focus();
            args.Handled = true;
        };
    }

    private void LoadCatalog()
    {
        catalog = service.ReadCatalog();
        foreach (Theme item in catalog.themes)
            item.Thumbnail = DesktopServices.ReadImage(catalog.ImagePath(item, item.variants[0]), 380);
    }

    private void ShowPage(string page)
    {
        section = page;
        foreach (string name in new[] { "Discover", "Favorites", "SystemNav" })
        {
            Button navigation = Get<Button>(name);
            navigation.Background = name == page ? Tone("Raised") : Brushes.Transparent;
            navigation.Foreground = name == page ? Tone("Accent") : Tone("Quiet");
        }
        bool system = page == "SystemNav";
        Get<StackPanel>("SystemPage").Visibility = system ? Visibility.Visible : Visibility.Collapsed;
        Get<StackPanel>("CatalogPage").Visibility = system ? Visibility.Collapsed : Visibility.Visible;
        Get<ScrollViewer>("PageScroll").ScrollToTop();
        if (system) UpdateSystem();
        else
        {
            Text("PageTitle", page == "Favorites" ? "Favoriler" : "Tema Stüdyosu");
            Filter();
        }
    }

    private void Filter()
    {
        string query = Get<TextBox>("Search").Text.Trim();
        Get<TextBlock>("SearchHint").Visibility = query.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        var matching = catalog.themes.Where(item =>
            (category.Length == 0 || category == item.group) &&
            (section != "Favorites" || favorites.Contains(item.id)) &&
            (item.name + " " + item.author + " " + String.Join(" ", item.variants.Select(color => color.scheme)))
                .IndexOf(query, StringComparison.CurrentCultureIgnoreCase) >= 0).ToArray();
        string previous = theme?.id;
        var list = Get<ListBox>("ThemeList");
        list.ItemsSource = matching;
        list.SelectedItem = matching.FirstOrDefault(item => item.id == previous) ?? matching.FirstOrDefault();
        if (list.SelectedItem != null) list.ScrollIntoView(list.SelectedItem);
        Text("ResultCount", matching.Length + " tema");
        Text("Empty", section == "Favorites" && favorites.Count == 0 ? "Henüz favori teman yok." : "Aramana uygun tema bulunamadı.");
        Get<TextBlock>("Empty").Visibility = matching.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        Get<Border>("Feature").Visibility = matching.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    private void SelectTheme()
    {
        theme = Get<ListBox>("ThemeList").SelectedItem as Theme;
        var variants = Get<WrapPanel>("Variants");
        variants.Children.Clear();
        Get<Image>("Preview").Source = null;
        UpdateActions();
        if (theme == null) return;
        Text("ThemeGroup", theme.group == "minimal" ? "Minimal" : theme.group == "dark" ? "Koyu" : "Renkli");
        Text("ThemeName", theme.name);
        Text("ThemeAuthor", theme.author);
        Text("Description", theme.description["tr"]);
        Text("Compatibility", theme.compatibility == "outdated" ? "Güncel değil · Yalnızca ön izleme" : "Tema uyumluluğu doğrulanmadı");
        string colors = Path.Combine(catalog.Root, theme.id, "color.ini");
        for (int index = 0; index < theme.variants.Length; index++)
        {
            var choice = theme.variants[index];
            var radio = new RadioButton { GroupName = "ThemeColors", Tag = index };
            AutomationProperties.SetName(radio, choice.scheme);
            var content = new StackPanel { Orientation = Orientation.Horizontal };
            string swatch = DesktopServices.Setting(colors, choice.scheme, "button");
            if (Regex.IsMatch(swatch, "^[0-9a-fA-F]{6}$"))
                content.Children.Add(new Border
                {
                    Width = 11, Height = 11, CornerRadius = new CornerRadius(6), Margin = new Thickness(0, 0, 6, 0),
                    BorderBrush = Tone("Quiet"), BorderThickness = new Thickness(1),
                    Background = new SolidColorBrush((Color)ColorConverter.ConvertFromString("#" + swatch))
                });
            content.Children.Add(new TextBlock { Text = choice.scheme });
            radio.Content = content;
            radio.Checked += (sender, args) => Try(() => SetVariant((int)((RadioButton)sender).Tag));
            variants.Children.Add(radio);
            if (index == 0) radio.IsChecked = true;
        }
    }

    private void StepTheme(int direction)
    {
        var list = Get<ListBox>("ThemeList");
        int index = list.SelectedIndex + direction;
        if (index < 0 || index >= list.Items.Count) return;
        list.SelectedIndex = index;
        list.ScrollIntoView(list.SelectedItem);
    }

    private void SetVariant(int index)
    {
        variant = index;
        var choice = theme.variants[index];
        var preview = Get<Image>("Preview");
        preview.Source = DesktopServices.ReadImage(catalog.ImagePath(theme, choice), 1280);
        AutomationProperties.SetName(preview, theme.name + " · " + choice.scheme + " ön izlemesi");
        UpdateActions();
    }

    private void UpdateActions()
    {
        bool selected = theme != null;
        var list = Get<ListBox>("ThemeList");
        Get<Button>("PreviousTheme").IsEnabled = list.SelectedIndex > 0;
        Get<Button>("NextTheme").IsEnabled = selected && list.SelectedIndex < list.Items.Count - 1;
        bool apply = selected && theme.compatibility != "outdated" && !busy;
        Get<Button>("ApplyTheme").IsEnabled = apply;
        Get<Button>("UpdateTheme").IsEnabled = apply;
        Get<Button>("ThemeSource").IsEnabled = selected;
        Get<Button>("Favorite").IsEnabled = selected;
        Get<Button>("Favorite").Content = selected && favorites.Contains(theme.id) ? "Favoriden çıkar" : "Favoriye ekle";
        Get<Button>("LargePreview").IsEnabled = Get<Image>("Preview").Source != null;
    }

    private void UpdateSystem()
    {
        var current = service.Inspect();
        Text("SpotifyState", current.Spotify);
        Text("CliState", current.Cli);
        Text("MarketState", current.Marketplace);
        bool repair = service.RepairEnabled();
        Text("RepairState", repair ? "Etkin" : "Kapalı");
        Get<Button>("EnableRepair").Content = repair ? "Otomatik onarımı kapat" : "Otomatik onarımı aç";
    }

    private async void ToggleRepair()
    {
        if (busy) return;
        SetBusy(true);
        try
        {
            bool enabled = await Task.Run(() =>
            {
                bool next = !service.RepairEnabled();
                service.SetRepair(next);
                return next;
            });
            UpdateSystem();
            Post(enabled ? "Otomatik onarım açıldı." : "Otomatik onarım kapatıldı.");
        }
        catch (Exception error) { Post(error.Message); }
        finally { SetBusy(false); }
    }

    private async void Run(string action, Theme selected = null)
    {
        if (busy) return;
        SetBusy(true);
        Post("İşlem sürüyor…");
        try
        {
            using (var process = service.Run(action, selected, variant, catalog.serial))
            {
                await Task.Run(() => process.WaitForExit());
                if (process.ExitCode == 2) Post("Başka bir onarım sürüyor. Biraz sonra yeniden dene.");
                else if (!ShowResult(action)) Post("İşlem sonucu okunamadı. İşlem günlüğünü kontrol et.");
                else if (process.ExitCode == 0 && action == "InstallTifyApp")
                {
                    service.SetRepair(true);
                    Post("Tify Plus Spotify içine kuruldu. Otomatik onarım açıldı.");
                }
            }
            if (section == "SystemNav") UpdateSystem();
        }
        catch (Exception error) { Post(error.Message); }
        finally { SetBusy(false); }
    }

    private bool ShowResult(string expected = null)
    {
        try
        {
            var result = service.ReadResult();
            if (result == null || result.time == lastReport || (expected != null && result.action != expected)) return false;
            lastReport = result.time;
            Post(result.message);
            if (result.success && result.action == "RefreshCatalog")
            {
                LoadCatalog();
                Filter();
            }
            if (result.success && result.action == "Restore" && File.Exists(Path.Combine(service.Home, "repair-paused")))
                service.SetRepair(false);
            return true;
        }
        catch (Exception error) { Post(error.Message); return false; }
    }

    private void SetBusy(bool value)
    {
        busy = value;
        foreach (var button in maintenance) button.IsEnabled = !value;
        UpdateActions();
    }

    private static void Open(string target) => Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });
    private void OpenLocal(string path, string missing)
    {
        if (File.Exists(path) || Directory.Exists(path)) Open(path);
        else Post(missing);
    }

    private Window Dialog(string title)
    {
        var dialog = new Window
        {
            Owner = Window, Title = title, Background = Tone("Canvas"), Foreground = Tone("Ink"), FontFamily = Window.FontFamily,
            FontSize = Window.FontSize, WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false
        };
        TifyPlusLauncher.UseDarkCaption(dialog);
        return dialog;
    }

    private bool Confirm(string title, string message, string label)
    {
        var dialog = Dialog(title);
        dialog.Width = 460;
        dialog.SizeToContent = SizeToContent.Height;
        dialog.ResizeMode = ResizeMode.NoResize;
        var body = new StackPanel { Margin = new Thickness(24) };
        body.Children.Add(new TextBlock { Text = title, FontSize = 25, FontWeight = FontWeights.SemiBold });
        body.Children.Add(new TextBlock { Text = message, Foreground = Tone("Quiet"), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 20) });
        var actions = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        var cancel = new Button { Content = "Vazgeç", IsCancel = true, Style = (Style)Window.Resources[typeof(Button)], Margin = new Thickness(0, 0, 8, 0) };
        var confirm = new Button { Content = label, Style = (Style)Window.Resources["PrimaryButton"] };
        confirm.Click += (sender, args) => dialog.DialogResult = true;
        actions.Children.Add(cancel);
        actions.Children.Add(confirm);
        body.Children.Add(actions);
        dialog.Content = body;
        dialog.Loaded += (sender, args) => cancel.Focus();
        return dialog.ShowDialog() == true;
    }

    private void ShowPreview()
    {
        if (theme == null) return;
        var choice = theme.variants[variant];
        var dialog = Dialog(theme.name + " · " + choice.scheme);
        dialog.Width = Math.Min(1280, SystemParameters.WorkArea.Width - 60);
        dialog.Height = Math.Min(850, SystemParameters.WorkArea.Height - 60);
        var image = new Image { Source = DesktopServices.ReadImage(catalog.ImagePath(theme, choice)), Stretch = Stretch.Uniform, Margin = new Thickness(16) };
        AutomationProperties.SetName(image, dialog.Title);
        dialog.Content = image;
        dialog.PreviewKeyDown += (sender, args) => { if (args.Key == Key.Escape) dialog.Close(); };
        dialog.ShowDialog();
        Get<Button>("LargePreview").Focus();
    }
}
