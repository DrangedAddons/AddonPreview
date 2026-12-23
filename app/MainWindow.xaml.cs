using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;

namespace AddonPreview;

/// <summary>The app's window: the page the engine serves, filling it. Remembers its size and place.</summary>
public partial class MainWindow : Window
{
    sealed record Placement(double Left, double Top, double Width, double Height, bool Maximized);

    static string PlacementFile => Path.Combine(AppInfo.DataDir, "window.json");

    readonly DispatcherTimer _updates = new() { Interval = TimeSpan.FromSeconds(20) };
    Engine? _engine;
    AppRelease? _update;
    bool _closing, _updating;

    public MainWindow()
    {
        InitializeComponent();
        Restore();
        SourceInitialized += (_, _) =>
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            int on = 1, caption = 0x002C2826; // #26282C as COLORREF, the page's toolbar
            DwmSetWindowAttribute(hwnd, 20, ref on, sizeof(int));
            DwmSetWindowAttribute(hwnd, 35, ref caption, sizeof(int));
        };
        Loaded += async (_, _) => await StartAsync();
        _updates.Tick += async (_, _) =>
        {
            _updates.Interval = TimeSpan.FromHours(1);
            await CheckForUpdateAsync();
        };
    }

    async Task StartAsync()
    {
        try
        {
            var engine = await Engine.StartAsync();
            if (_closing) { engine.Dispose(); return; }
            _engine = engine;
            engine.Stopped += () => Dispatcher.BeginInvoke(() =>
            {
                if (!_closing) Fail("The preview engine stopped. Close this window and open Addon Preview again.");
            });
            await Web.EnsureCoreWebView2Async(await engine.BrowserAsync());
            engine.Configure(Web.CoreWebView2);
            Web.CoreWebView2.DocumentTitleChanged += (_, _) => Title = Web.CoreWebView2.DocumentTitle;
            Web.CoreWebView2.NavigationCompleted += (_, _) =>
            {
                if (_closing) return;
                Splash.Visibility = Visibility.Collapsed;
                Web.Visibility = Visibility.Visible;
                Web.Focus();
                ShowUpdate();
            };
            // Dialogs must not open inside the web view's own event, so each request runs after it.
            Web.CoreWebView2.WebMessageReceived += (_, e) =>
            {
                var what = e.TryGetWebMessageAsString();
                Dispatcher.BeginInvoke(() => _ = HandleAsync(what));
            };
            Web.CoreWebView2.Navigate(engine.Url);
            if (AppUpdater.CanSelfUpdate) _updates.Start();
        }
        catch (WebView2RuntimeNotFoundException)
        {
            Fail("Addon Preview needs the Microsoft Edge WebView2 Runtime, which is normally part of Windows. Install it from Microsoft, then open the app again.");
        }
        catch (Exception ex)
        {
            AppInfo.Log(ex.ToString());
            Fail("Addon Preview couldn't start.\n\n" + ex.Message);
        }
    }

    void Fail(string message)
    {
        Web.Visibility = Visibility.Hidden;
        Splash.Visibility = Visibility.Visible;
        Status.Text = message;
    }

    async Task CheckForUpdateAsync()
    {
        if (_updating) return;
        try
        {
            _update = await AppUpdater.CheckAsync(includeBeta: AppUpdater.IsBeta) ?? _update;
            if (_updating || _closing) return;
            ShowUpdate();
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException) { } // offline: try again in an hour
    }

    /// <summary>What the page's buttons and menus ask of the app.</summary>
    async Task HandleAsync(string what)
    {
        switch (what)
        {
            case "update": await InstallUpdateAsync(); break;
            case "check": await AskForUpdateAsync(); break;
            case "releases": OpenPage(AppInfo.RepoUrl + "/releases"); break;
            case "github": OpenPage(AppInfo.RepoUrl); break;
            case "exit": Close(); break;
            case "about":
                DarkDialog.Show(this, AppInfo.Name, $"Version {AppUpdater.CurrentVersion}\n\nShows World of Warcraft addon windows outside the game, and lets you adjust them.\n\n{AppInfo.RepoUrl}", showLogo: true);
                break;
        }
    }

    static void OpenPage(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Win32Exception ex) { AppInfo.Log("open page: " + ex.Message); } // no default browser
    }

    /// <summary>Help > Check for updates: unlike the hourly check, this always says what it found.</summary>
    async Task AskForUpdateAsync()
    {
        if (_updating) return;
        _updating = true;
        try
        {
            ShowUpdate("Checking for updates...", busy: true);
            _update = await AppUpdater.CheckAsync(includeBeta: AppUpdater.IsBeta);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException)
        {
            if (!_closing) DarkDialog.Show(this, "Couldn't check for updates", ex.Message);
            return;
        }
        finally
        {
            _updating = false;
            if (!_closing) ShowUpdate();
        }
        if (_closing) return;
        if (_update is not { } release)
            DarkDialog.Show(this, $"{AppInfo.Name} is up to date", $"You have version {AppUpdater.CurrentVersion}.");
        else if (!AppUpdater.CanSelfUpdate)
            DarkDialog.Show(this, $"Version {release.Version} is available", "This is a development build, so it can't update itself.");
        else if (DarkDialog.Show(this, $"Version {release.Version} is available", $"You have {AppUpdater.CurrentVersion}.\n\n{Shorten(release.Notes)}", "Update and restart", "Later"))
            await InstallUpdateAsync();
    }

    /// <summary>Release notes as plain text, short enough for a dialog.</summary>
    static string Shorten(string notes)
    {
        var lines = notes.Replace("**", "").Replace("\r", "").Trim().Split('\n');
        return string.Join("\n", lines.Take(12)) + (lines.Length > 12 ? "\n..." : "");
    }

    void ShowUpdate(string? text = null, bool busy = false)
    {
        text ??= _update is { } u ? $"Update to {u.Version}" : "";
        _ = Web.CoreWebView2.ExecuteScriptAsync($"window.appUpdate && appUpdate({JsonSerializer.Serialize(text)}, {(busy ? "true" : "false")})");
    }

    async Task InstallUpdateAsync()
    {
        if (_updating || _update is not { } release) return;
        _updating = true;
        try
        {
            ShowUpdate("Downloading...", busy: true);
            await AppUpdater.ApplyAsync(release, new Progress<double>(p => ShowUpdate($"Downloading {p:P0}", busy: true)));
            Close();
        }
        catch (Exception ex)
        {
            AppInfo.Log("update: " + ex);
            _updating = false;
            ShowUpdate();
            DarkDialog.Show(this, "The update didn't install", ex.Message);
        }
    }

    void Restore()
    {
        try
        {
            if (JsonSerializer.Deserialize<Placement>(File.ReadAllText(PlacementFile)) is not { } p) return;
            var screens = new Rect(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop, SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight);
            var title = new Rect(p.Left + 40, p.Top, Math.Max(1, p.Width - 80), 30);
            if (!screens.Contains(title)) return; // a monitor went away
            WindowStartupLocation = WindowStartupLocation.Manual;
            (Left, Top, Width, Height) = (p.Left, p.Top, p.Width, p.Height);
            if (p.Maximized) WindowState = WindowState.Maximized;
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException) { } // first run
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        _closing = true;
        var r = RestoreBounds;
        try
        {
            if (!r.IsEmpty)
            {
                Directory.CreateDirectory(AppInfo.DataDir);
                File.WriteAllText(PlacementFile, JsonSerializer.Serialize(new Placement(r.Left, r.Top, r.Width, r.Height, WindowState == WindowState.Maximized)));
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        Hide();
        Web.Dispose();
        _engine?.Dispose();
        base.OnClosing(e);
    }

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
}
