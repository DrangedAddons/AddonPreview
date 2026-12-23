using System.IO;
using System.Windows;
using System.Windows.Threading;

namespace AddonPreview;

public static class AppInfo
{
    /// <summary>The name people see.</summary>
    public const string Name = "Addon Preview";
    /// <summary>The name in paths, registry keys and the exe: no space.</summary>
    public const string Id = "AddonPreview";
    public const string Org = "DrangedAddons";
    public const string Repo = Org + "/" + Id;
    public const string RepoUrl = "https://github.com/" + Repo;

    /// <summary>Test builds (ADDONPREVIEW_DEV=1) run in place and use their own single-instance names.</summary>
    public static readonly bool IsDev = Environment.GetEnvironmentVariable("ADDONPREVIEW_DEV") == "1";

    /// <summary>
    /// ADDONPREVIEW_TEST_ROOT=folder runs the installer unattended against that folder: install, shortcuts, data and a
    /// separate registry entry, with no windows and nothing started. Null in normal use.
    /// </summary>
    public static readonly string? TestRoot = Environment.GetEnvironmentVariable("ADDONPREVIEW_TEST_ROOT") is { Length: > 0 } root ? root : null;

    public static readonly string DataDir = TestRoot is { } test ? Path.Combine(test, "data")
        : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Id + (IsDev ? "-dev" : ""));

    public static void Log(string text)
    {
        try
        {
            Directory.CreateDirectory(DataDir);
            var path = Path.Combine(DataDir, "app.log");
            if (File.Exists(path) && new FileInfo(path).Length > 1_000_000) File.Delete(path);
            File.AppendAllText(path, $"[{DateTime.Now:u}] {text}\n");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }
}

public partial class App : Application
{
    static readonly string InstanceName = $@"Local\{AppInfo.Id}" + (AppInfo.IsDev ? "-dev" : "") + (AppInfo.TestRoot is null ? "" : "-test");

    Mutex? _instance;
    bool _ownsInstance;

    async void App_Startup(object sender, StartupEventArgs e)
    {
        if (e.Args is ["--selftest", var folder]) // checks the engine and page without showing a window
        {
            Shutdown(await SelfTest.RunAsync(folder));
            return;
        }

        bool keepRunning;
        try
        {
            keepRunning = AppInstaller.HandleStartup(e.Args);
        }
        catch (Exception ex)
        {
            AppInfo.Log("install: " + ex);
            DarkDialog.Show(null, $"Couldn't install {AppInfo.Name}", $"{ex.Message}\n\nIt will run from where it is for now.");
            keepRunning = true;
        }

        if (!keepRunning || !ClaimInstance(replace: e.Args.Contains("--replace")))
        {
            Shutdown();
            return;
        }
        _ = AppUpdater.CleanUpAsync();
        MainWindow = new MainWindow();
        MainWindow.Closed += (_, _) => Shutdown();
        MainWindow.Show();
    }

    /// <summary>
    /// Makes this the only running copy. If another copy is running, it's asked to show its window and this one
    /// exits; with --replace (after an update) the old copy is asked to quit instead, and this one takes over.
    /// </summary>
    bool ClaimInstance(bool replace)
    {
        _instance = new Mutex(false, InstanceName + ".Instance");
        var show = new EventWaitHandle(false, EventResetMode.AutoReset, InstanceName + ".Show");
        var quit = new EventWaitHandle(false, EventResetMode.AutoReset, InstanceName + ".Quit");

        _ownsInstance = TryTake(TimeSpan.Zero);
        if (!_ownsInstance && replace)
        {
            quit.Set();
            _ownsInstance = TryTake(TimeSpan.FromSeconds(20));
        }
        if (!_ownsInstance)
        {
            show.Set();
            return false;
        }
        quit.Reset();

        var listener = new Thread(() =>
        {
            while (true)
            {
                var which = WaitHandle.WaitAny([show, quit]);
                Dispatcher.BeginInvoke(() =>
                {
                    if (which == 1) MainWindow?.Close();
                    else if (MainWindow is { } window)
                    {
                        if (window.WindowState == WindowState.Minimized) window.WindowState = WindowState.Normal;
                        window.Activate();
                    }
                });
                if (which == 1) return;
            }
        }) { IsBackground = true, Name = "Single instance" };
        listener.Start();
        return true;
    }

    /// <summary>Closes a running copy and waits a moment, so its files can be removed.</summary>
    public static void AskOtherCopyToQuit()
    {
        using var instance = new Mutex(false, InstanceName + ".Instance");
        using var quit = new EventWaitHandle(false, EventResetMode.AutoReset, InstanceName + ".Quit");
        try
        {
            if (!instance.WaitOne(0))
            {
                quit.Set();
                if (!instance.WaitOne(TimeSpan.FromSeconds(10))) return;
            }
            instance.ReleaseMutex();
        }
        catch (AbandonedMutexException) { instance.ReleaseMutex(); }
    }

    bool TryTake(TimeSpan timeout)
    {
        try
        {
            return _instance!.WaitOne(timeout);
        }
        catch (AbandonedMutexException)
        {
            return true; // the previous copy ended without releasing it
        }
    }

    protected override void OnExit(ExitEventArgs e)
    {
        if (_ownsInstance) _instance?.ReleaseMutex();
        base.OnExit(e);
    }

    void OnUnhandledException(object sender, DispatcherUnhandledExceptionEventArgs e)
    {
        AppInfo.Log(e.Exception.ToString());
        DarkDialog.Show(null, $"{AppInfo.Name} hit a problem", e.Exception.Message);
        e.Handled = true;
        if (MainWindow is not { IsVisible: true }) Shutdown(1);
    }
}
