using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;
using Microsoft.Web.WebView2.Core;

namespace AddonPreview;

/// <summary>
/// The preview engine: a small local web server with its own private Python, unpacked from this exe. It listens on
/// this PC only, on a free port, and ends when this process does because it holds the other end of its stdin.
/// </summary>
public sealed class Engine : IDisposable
{
    readonly Process _process;
    public string Url { get; }
    public string Folder { get; }
    public event Action? Stopped;

    Engine(Process process, string url, string folder)
    {
        _process = process;
        Url = url;
        Folder = folder;
        process.EnableRaisingEvents = true;
        process.Exited += (_, _) => Stopped?.Invoke();
    }

    public static async Task<Engine> StartAsync()
    {
        var folder = await Task.Run(Unpack);
        var start = new ProcessStartInfo(Path.Combine(folder, "python", "python.exe"))
        {
            WorkingDirectory = folder,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        foreach (var arg in new[] { "-X", "utf8", Path.Combine(folder, "engine", "server.py"), "--any-port", "--child" }) start.ArgumentList.Add(arg);
        start.Environment["ADDONPREVIEW_DATA"] = AppInfo.DataDir;
        start.Environment["PYTHONDONTWRITEBYTECODE"] = "1";
        start.Environment.Remove("ADDONPREVIEW_PORT");

        var process = Process.Start(start) ?? throw new InvalidOperationException("The preview engine didn't start.");
        var ready = new TaskCompletionSource<string>();
        process.OutputDataReceived += (_, e) =>
        {
            if (e.Data is null) { ready.TrySetException(new InvalidOperationException("The preview engine stopped while starting. See app.log in " + AppInfo.DataDir)); return; }
            var at = e.Data.IndexOf("http://localhost:", StringComparison.Ordinal);
            if (at >= 0) ready.TrySetResult(e.Data[at..].Trim());
            else AppInfo.Log("engine: " + e.Data);
        };
        process.ErrorDataReceived += (_, e) => { if (!string.IsNullOrEmpty(e.Data)) AppInfo.Log("engine: " + e.Data); };
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        try
        {
            return new Engine(process, await ready.Task.WaitAsync(TimeSpan.FromSeconds(30)), folder);
        }
        catch
        {
            if (!process.HasExited) process.Kill();
            throw;
        }
    }

    /// <summary>Unpacks the engine into its own folder once per build, and removes the ones older builds left.</summary>
    static string Unpack()
    {
        using var payload = typeof(Engine).Assembly.GetManifestResourceStream("payload.zip")!;
        var root = Path.Combine(AppInfo.DataDir, "engine");
        var folder = Path.Combine(root, Convert.ToHexString(SHA256.HashData(payload))[..12]);
        if (File.Exists(Path.Combine(folder, "ready"))) return folder;

        Directory.CreateDirectory(root);
        foreach (var old in Directory.GetDirectories(root))
        {
            try { Directory.Delete(old, recursive: true); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { } // still in use: next time
        }
        payload.Position = 0;
        using (var zip = new ZipArchive(payload, ZipArchiveMode.Read)) zip.ExtractToDirectory(folder, overwriteFiles: true);
        File.WriteAllText(Path.Combine(folder, "ready"), ""); // last, so a half-unpacked folder is done again
        return folder;
    }

    public async Task<CoreWebView2Environment> BrowserAsync()
    {
        CoreWebView2Environment.SetLoaderDllFolderPath(Folder);
        return await CoreWebView2Environment.CreateAsync(null, Path.Combine(AppInfo.DataDir, "webview"));
    }

    /// <summary>Makes the browser behave like an app's window: this page only, and none of the browser's own keys and menus.</summary>
    public void Configure(CoreWebView2 web)
    {
        var s = web.Settings;
        s.AreBrowserAcceleratorKeysEnabled = false;
        s.AreDefaultContextMenusEnabled = false;
        s.AreDevToolsEnabled = AppInfo.IsDev;
        s.IsStatusBarEnabled = false;
        s.IsZoomControlEnabled = false;
        s.IsPinchZoomEnabled = false;
        s.IsGeneralAutofillEnabled = false;
        s.IsPasswordAutosaveEnabled = false;
        var origin = new Uri(Url).GetLeftPart(UriPartial.Authority);
        web.NavigationStarting += (_, e) =>
        {
            if (!Uri.TryCreate(e.Uri, UriKind.Absolute, out var to) || to.GetLeftPart(UriPartial.Authority) != origin) e.Cancel = true;
        };
        web.NewWindowRequested += (_, e) => e.Handled = true;
    }

    public void Dispose()
    {
        try
        {
            _process.StandardInput.Close(); // it saves and exits
            if (!_process.WaitForExit(3000)) _process.Kill();
        }
        catch (Exception ex) when (ex is InvalidOperationException or IOException) { }
        _process.Dispose();
    }
}
