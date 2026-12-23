using System.Drawing;
using System.IO;
using System.Windows.Interop;
using Microsoft.Web.WebView2.Core;

namespace AddonPreview;

/// <summary>
/// AddonPreview.exe --selftest folder: starts the engine and the page in a window that is never shown, runs every
/// *.js in the folder in name order, and writes each one's result (.txt) and a picture of the page (.png) beside it.
/// </summary>
static class SelfTest
{
    public static async Task<int> RunAsync(string folder)
    {
        try
        {
            using var engine = await Engine.StartAsync();
            using var host = new HwndSource(new HwndSourceParameters("AddonPreview self-test") { Width = 1700, Height = 950, WindowStyle = unchecked((int)0x80000000) });
            var controller = await (await engine.BrowserAsync()).CreateCoreWebView2ControllerAsync(host.Handle);
            controller.Bounds = new Rectangle(0, 0, 1700, 950);
            controller.IsVisible = true;
            var web = controller.CoreWebView2;
            engine.Configure(web);
            var loaded = new TaskCompletionSource();
            web.NavigationCompleted += (_, _) => loaded.TrySetResult();
            web.Navigate(engine.Url);
            await loaded.Task.WaitAsync(TimeSpan.FromSeconds(20));
            foreach (var script in Directory.GetFiles(folder, "*.js").Order())
            {
                var result = new TaskCompletionSource<string>();
                void Got(object? s, CoreWebView2WebMessageReceivedEventArgs e) => result.TrySetResult(e.WebMessageAsJson);
                web.WebMessageReceived += Got;
                await web.ExecuteScriptAsync("(async()=>{" + await File.ReadAllTextAsync(script) + "\n})().then(r=>chrome.webview.postMessage(r===undefined?null:r),e=>chrome.webview.postMessage('FAILED '+(e.stack||e)))");
                await File.WriteAllTextAsync(Path.ChangeExtension(script, ".txt"), await result.Task.WaitAsync(TimeSpan.FromSeconds(60)));
                web.WebMessageReceived -= Got;
                await using var png = File.Create(Path.ChangeExtension(script, ".png"));
                await web.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, png).WaitAsync(TimeSpan.FromSeconds(20));
            }
            controller.Close();
            return 0;
        }
        catch (Exception ex)
        {
            await File.WriteAllTextAsync(Path.Combine(folder, "error.txt"), ex.ToString());
            return 1;
        }
    }
}
