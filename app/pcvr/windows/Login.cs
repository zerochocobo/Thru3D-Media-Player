using System;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

// One InPrivate WebView per explicit sign-in. This application does not use the
// installed browser's profile, register URI schemes or listen on a callback port.
sealed class SignIn : Form {
    readonly WebView2 view = new WebView2();
    readonly JavaScriptSerializer json = new JavaScriptSerializer();
    readonly Timer timer = new Timer();
    readonly Timer parent = new Timer();
    readonly Timer preview = new Timer();
    // A verification page may keep its text box in a frame, even of another site (Xunlei does).
    readonly List<CoreWebView2Frame> frames = new List<CoreWebView2Frame>();
    readonly TaskCompletionSource<bool> closing = new TaskCompletionSource<bool>();
    bool capturing, pressed;
    protected override bool ShowWithoutActivation { get { return true; } }
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int handle);
    [DllImport("kernel32.dll")] static extern bool PeekNamedPipe(IntPtr pipe, IntPtr data, uint size, IntPtr read, IntPtr available, IntPtr left);
    readonly string profile;
    bool finished, polling;
    const string ReviewPage = "https://i.xunlei.com/xlcaptcha/android.html";

    SignIn(string folder) {
        profile = folder;
        Text = "Thru3D";
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Location = new System.Drawing.Point(-30000,-30000);
        ClientSize = new System.Drawing.Size(1200,720);
        view.Dock = DockStyle.Fill;
        Controls.Add(view);
        Shown += Start;
        FormClosing += (s, e) => { finished = true; timer.Stop(); parent.Stop(); preview.Stop(); closing.TrySetResult(true); };
    }
    async Task DropFocus(CoreWebView2 web) {
        foreach(var frame in frames.ToArray())
            try {if(frame.IsDestroyed()==0)await Task.WhenAny(frame.ExecuteScriptAsync(VRBrowser.DropFocus),Task.Delay(300));}
            catch(InvalidOperationException) {}
            catch(COMException) {}
        await web.ExecuteScriptAsync(VRBrowser.DropFocus);
    }

    string Send(object message) {
        if (finished) return "block";
        try {
            Console.WriteLine(json.Serialize(message));
            var result = json.Deserialize<string>(Console.ReadLine());
            if (result == "done") End();
            return result ?? "block";
        } catch { End(); return "block"; }
    }
    void End() {
        if (finished) return;
        finished = true;
        BeginInvoke(new Action(Close));
    }
    void Route(CoreWebView2NavigationStartingEventArgs e, bool main) {
        var next = Send(new { @event = "navigation", url = e.Uri, main });
        e.Cancel = next != "allow";
        if (main && next.StartsWith("https://", StringComparison.Ordinal)) {
            BeginInvoke(new Action(() => { if (!finished) view.CoreWebView2.Navigate(next); }));
        }
    }
    async void Preview(object sender, EventArgs args) {
        if(finished || capturing) return;
        capturing=true;
        var web=view.CoreWebView2;
        try {
            var info=json.Deserialize<Dictionary<string,object>>(await web.ExecuteScriptAsync(
                "(()=>({top:Math.round(scrollY),range:Math.ceil(document.documentElement.scrollHeight),height:innerHeight,width:innerWidth,editing:"+VRBrowser.FocusState+"}))()"));
            if(info==null || finished)return;
            string focus=(string)info["editing"];
            bool editing=focus=="yes" || VRBrowser.InFrame(focus) && await VRBrowser.FrameEditing(focus,frames,closing.Task);
            if(finished)return;
            using(var stream=new MemoryStream()) {
                await web.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Jpeg,stream);
                if(finished || stream.Length>1400000)return;
                Console.WriteLine(json.Serialize(new { @event="preview",frame=Convert.ToBase64String(stream.ToArray()),
                    top=info["top"],range=info["range"],height=info["height"],editing }));
            }
            var commands=json.Deserialize<Dictionary<string,object>[]>(Console.ReadLine());
            foreach(var item in commands) {
                if(finished)return;
                string op=(string)item["action"];
                double y=Convert.ToDouble(item["y"]);
                switch(op) {
                    case "back":if(web.CanGoBack)web.GoBack();break;
                    case "reload":web.Reload();break;
                    case "zoom_in":case "zoom_out":
                        view.ZoomFactor=Math.Min(2,Math.Max(0.5,view.ZoomFactor+(op=="zoom_in"?0.1:-0.1)));break;
                    case "keyboard_close":await DropFocus(web);break;
                    case "scroll_to": await web.ExecuteScriptAsync("scrollTo(0,(document.documentElement.scrollHeight-innerHeight)*"+
                        Math.Max(0,Math.Min(1,y)).ToString(System.Globalization.CultureInfo.InvariantCulture)+")");break;
                    case "scroll":case "move":case "down":case "up":case "cancel":
                        bool wheel=op=="scroll";
                        pressed=await VRBrowser.Mouse(web,json,op,pressed,wheel?0.5:Convert.ToDouble(item["x"]),wheel?0.5:y,-y,
                            Convert.ToInt32(info["width"]),Convert.ToInt32(info["height"]));
                        break;
                    case "text":case "paste":case "backspace":case "enter":case "delete":
                        await VRBrowser.Key(web,json,op,(string)item["text"]);break;
                    case "finish":
                        await DropFocus(web);
                        if(timer.Enabled) {timer.Stop();timer.Start();}
                        break;
                }
            }
        } catch(System.Runtime.InteropServices.COMException) { }
        catch(Exception) { End(); }
        finally { capturing=false; }
    }
    async void Start(object sender, EventArgs args) {
        try {
            var spec = json.Deserialize<Dictionary<string, object>>(Console.ReadLine());
            // EOF means the player closed, canceled this attempt or timed out.
            parent.Interval = 300;
            parent.Tick += (s, e) => {
                if (!PeekNamedPipe(GetStdHandle(-10), IntPtr.Zero, 0, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero)) End();
            };
            parent.Start();
            var env = await CoreWebView2Environment.CreateAsync(null, profile, VRBrowser.Route(spec));
            var options = env.CreateCoreWebView2ControllerOptions();
            options.IsInPrivateModeEnabled = true;
            await view.EnsureCoreWebView2Async(env, options);
            var web = view.CoreWebView2;
            web.Settings.AreDevToolsEnabled = false;
            web.Settings.AreHostObjectsAllowed = false;
            web.Settings.AreDefaultContextMenusEnabled = false;
            web.Settings.IsGeneralAutofillEnabled = false;
            web.Settings.IsPasswordAutosaveEnabled = false;
            web.Settings.IsWebMessageEnabled = spec["review"] != null;
            web.PermissionRequested += (s, e) => e.State = CoreWebView2PermissionState.Deny;
            web.DownloadStarting += (s, e) => e.Cancel = true;
            web.NavigationStarting += (s, e) => Route(e, true);
            web.FrameNavigationStarting += (s, e) => Route(e, false);
            web.FrameCreated += (s, e) => {
                var frame = e.Frame;
                frames.Add(frame);
                frame.Destroyed += (o, a) => frames.Remove(frame);
            };
            web.LaunchingExternalUriScheme += (s, e) => {
                e.Cancel = true;
                Send(new { @event = "navigation", url = e.Uri, main = true });
            };
            web.NewWindowRequested += (s, e) => {
                e.Handled = true;
                if (!finished) web.Navigate(e.Uri);
            };
            web.SourceChanged += (s, e) => {
                Uri u;
                if (Uri.TryCreate(web.Source, UriKind.Absolute, out u)) Text = "Thru3D  ·  " + u.Host;
            };
            if ((string)spec["provider"] == "115_client") {
                timer.Interval = 1000;
                timer.Tick += async (s, e) => {
                    if (polling || finished) return;
                    polling = true;
                    try {
                        var fields = new Dictionary<string,string>();
                        foreach (var c in await web.CookieManager.GetCookiesAsync("https://115.com/")) {
                            if (c.Name == "UID" || c.Name == "CID" || c.Name == "SEID" || c.Name == "KID")
                                fields[c.Name] = c.Value;
                        }
                        if (fields.ContainsKey("UID") && fields.ContainsKey("CID") && fields.ContainsKey("SEID")) {
                            fields["event"] = "session"; Send(fields);
                        }
                    } catch { End(); } finally { polling = false; }
                };
                timer.Start();
            }
            if (spec["review"] != null) {
                // The same restricted handshake as the project's Gecko review.js.
                web.WebMessageReceived += (s, e) => {
                    if (e.Source != ReviewPage || web.Source != ReviewPage) return;
                    try { Send(new { @event = "review", credit_key = e.TryGetWebMessageAsString() }); } catch { End(); }
                };
                await web.AddScriptToExecuteOnDocumentCreatedAsync(@"
                    if (window.top === window && location.href === 'https://i.xunlei.com/xlcaptcha/android.html') {
                      const review = " + json.Serialize(spec["review"]) + @";
                      window.XLJSWebViewBridge = {sendMessage(name,raw,cb){
                        if (name==='nativeGetUserDeviceInfo' && cb==='reviewCb' && typeof reviewCb==='function') reviewCb(review);
                        if (name!=='nativeRecvOperationResult'||typeof raw!=='string'||raw.length>16384) return;
                        const v=JSON.parse(raw);
                        if (v.roCommand==='android_review'&&String(v.roErrorCode)==='0'&&typeof v.roData?.creditkey==='string')
                          window.chrome.webview.postMessage(v.roData.creditkey);
                      }};
                      let ticks=0;const timer=setInterval(()=>{
                        if (++ticks>100) clearInterval(timer);
                        if(typeof reviewCb==='function'){clearInterval(timer);reviewCb(review);}
                      },50);
                    }");
            }
            if(spec.ContainsKey("vr") && (bool)spec["vr"]) {
                preview.Interval=190;preview.Tick+=Preview;preview.Start();
            } else {
                Location=new System.Drawing.Point(80,80);ShowInTaskbar=true;
            }
            web.Navigate((string)spec["url"]);
        } catch(Exception error) {
            if (!finished) Console.WriteLine(error is WebView2RuntimeNotFoundException ?
                "{\"event\":\"runtime_missing\"}" : "{\"event\":\"failed\"}");
            End();
        }
    }

    const string AuthPrefix = "Thru3D-Auth-";
    // Only profiles created with a matching exclusive lease are eligible.
    // A live host keeps the lease open even if Windows suspends the app.
    static bool ReleaseSession(string dir) {
        if(!Directory.Exists(dir))return true;
        var attr=File.GetAttributes(dir);
        if((attr&(FileAttributes.Hidden|FileAttributes.ReparsePoint))!=FileAttributes.Hidden)return false;
        var names=Directory.GetFileSystemEntries(dir);
        if(names.Length>1)return false;
        if(names.Length==1) {
            string profile=names[0];
            if(Path.GetFileName(profile)!="session" || !Directory.Exists(profile) ||
               (File.GetAttributes(profile)&FileAttributes.ReparsePoint)!=0)return false;
            Directory.Delete(profile,true);
        }
        // Do not remove siblings that arrived after the ownership check.
        Directory.Delete(dir,false);
        return true;
    }

    static void ReapSessions(string root) {
        try {
            if(!Directory.Exists(root) || (File.GetAttributes(root)&FileAttributes.ReparsePoint)!=0)return;
            int checkedCount=0;
            foreach(var path in Directory.EnumerateFiles(root,AuthPrefix+"*.lease")) {
                if(++checkedCount>16)break;
                try {
                    string name=Path.GetFileNameWithoutExtension(path);
                    Guid id;
                    if(!name.StartsWith(AuthPrefix,StringComparison.Ordinal) ||
                       !Guid.TryParseExact(name.Substring(AuthPrefix.Length),"N",out id) ||
                       (File.GetAttributes(path)&FileAttributes.ReparsePoint)!=0)continue;
                    string dir=Path.Combine(root,name);
                    using(var lease=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.None)) {
                        byte[] tag=new byte[16];
                        if(lease.Length!=tag.Length || lease.Read(tag,0,tag.Length)!=tag.Length || new Guid(tag)!=id)continue;
                        if(!ReleaseSession(dir))continue;
                    }
                    File.Delete(path);
                } catch(IOException) {} catch(UnauthorizedAccessException) {}
            }
        } catch(IOException) {} catch(UnauthorizedAccessException) {}
    }

    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);

    [STAThread] static void Main(string[] args) {
        // Match the player's physical pixels only on our off-screen page host.
        if(args.Length==1 && args[0]=="--vr-page"){
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch(EntryPointNotFoundException) {}
        }
        Console.SetIn(new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false)));
        Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush = true });
        Application.EnableVisualStyles();
        var programs = new DirectoryInfo(AppDomain.CurrentDomain.BaseDirectory);
        string temp = programs.FullName;
        if (String.Equals(programs.Name, "runtime", StringComparison.OrdinalIgnoreCase)) {
            temp = programs.Parent.FullName;
            if (!File.Exists(Path.Combine(temp, "Thru3D-PCVR.exe"))) return;
            temp = Path.Combine(temp, "user_data");
        }
        Directory.CreateDirectory(temp);
        if((File.GetAttributes(temp)&FileAttributes.ReparsePoint)!=0)return;
        ReapSessions(temp);
        if (args.Length==1 && args[0]=="--vr-page") {
            var browser=Path.Combine(temp,"WebView2");
            Directory.CreateDirectory(browser);
            if ((File.GetAttributes(browser)&FileAttributes.ReparsePoint)!=0) return;
            using(var app=new VRBrowser(browser)) Application.Run(app);
            return;
        }
        if (args.Length!=0) return;
        var sessionId=Guid.NewGuid();
        string folder = Path.Combine(temp, AuthPrefix + sessionId.ToString("N"));
        string mark=folder+".lease";
        if (Directory.Exists(folder)) return;
        using(var lease=new FileStream(mark,FileMode.CreateNew,FileAccess.Write,FileShare.None)) {
            lease.Write(sessionId.ToByteArray(),0,16);
            lease.Flush();
            File.SetAttributes(mark,File.GetAttributes(mark)|FileAttributes.Hidden);
            Directory.CreateDirectory(folder);
            File.SetAttributes(folder, File.GetAttributes(folder) | FileAttributes.Hidden);
            try {
                using (var app = new SignIn(Path.Combine(folder,"session"))) Application.Run(app);
            }
            finally {
                // Remove only this freshly created session after WebView2 lets go.
                if (Path.GetDirectoryName(Path.GetFullPath(folder)) == temp.TrimEnd('\\'))
                    for (int n=0; n<50 && Directory.Exists(folder); ++n) {
                        try {
                            ReleaseSession(folder);
                            break;
                        } catch (IOException) { System.Threading.Thread.Sleep(100); }
                          catch (UnauthorizedAccessException) { System.Threading.Thread.Sleep(100); }
                    }
            }
        }
        if(!Directory.Exists(folder)) {
            try {File.Delete(mark);} catch(IOException) {} catch(UnauthorizedAccessException) {}
        }
    }
}
