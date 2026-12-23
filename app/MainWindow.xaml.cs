using System.ComponentModel;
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
    bool _closing;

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
            Web.CoreWebView2.WebMessageReceived += async (_, e) =>
            {
                if (e.TryGetWebMessageAsString() == "update") await InstallUpdateAsync();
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
        try
        {
            _update = await AppUpdater.CheckAsync(includeBeta: AppUpdater.IsBeta) ?? _update;
            ShowUpdate();
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException) { } // offline: try again in an hour
    }

    void ShowUpdate(string? text = null, bool busy = false)
    {
        text ??= _update is { } u ? $"Update to {u.Version}" : "";
        _ = Web.CoreWebView2.ExecuteScriptAsync($"window.appUpdate && appUpdate({JsonSerializer.Serialize(text)}, {(busy ? "true" : "false")})");
    }

    async Task InstallUpdateAsync()
    {
        if (_update is not { } release) return;
        try
        {
            ShowUpdate("Downloading...", busy: true);
            await AppUpdater.ApplyAsync(release, new Progress<double>(p => ShowUpdate($"Downloading {p:P0}", busy: true)));
            Close();
        }
        catch (Exception ex)
        {
            AppInfo.Log("update: " + ex);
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
