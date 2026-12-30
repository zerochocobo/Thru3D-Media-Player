using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Drawing;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Map=System.Collections.Generic.Dictionary<string,object>;

// The browser runs in a different process and a separate persistent profile from sign-in.
// Only the parent pipe supplies input. Web content has no host objects or message bridge.
sealed class VRBrowser : Form {
    readonly string profile;
    WebView2 view;
    CoreWebView2Environment environment;
    readonly Dictionary<int,WebView2> tabs=new Dictionary<int,WebView2>();
    const int TabLimit=12;
    int nextId, current;
    bool paused, dragging, picking, privateSession;
    // A private window's pages share one profile with those of the other private windows and with nothing else.
    // WebView2 keeps it in memory and forgets it when the last page of it closes, in whichever process.
    const string PrivateProfile="Thru3D-Private";
    bool incognito;
    bool unkept; // the history is off: ordinary pages leave nothing either
    CoreWebView2ControllerOptions Own() {
        var options=environment.CreateCoreWebView2ControllerOptions();
        if(incognito)options.ProfileName=PrivateProfile;
        options.IsInPrivateModeEnabled=privateSession;
        return options;
    }
    // Never shown and never sent anywhere.
    async Task<WebView2> Blank(CoreWebView2ControllerOptions options) {
        var blank=new WebView2{Visible=false,Size=new Size(8,8)};
        Controls.Add(blank);
        try {await blank.EnsureCoreWebView2Async(environment,options);}
        catch {Discard(blank);throw;}
        return blank;
    }
    void Discard(WebView2 old) {
        Controls.Remove(old);
        try {old.Dispose();}
        catch(InvalidOperationException) {}
        catch(System.Runtime.InteropServices.COMException) {}
    }
    double anchorX, anchorY, lastY;
    DateTime lastGesture, navigationGesture;
    string downloadNavigation="", pausedStream="";
    readonly List<Map> downloads=new List<Map>();
    int downloadId;
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength=12000000 };
    readonly BinaryReader input = new BinaryReader(Console.OpenStandardInput());
    readonly BinaryWriter output = new BinaryWriter(Console.OpenStandardOutput());
    CoreWebView2 web;
    int nav, epoch, logicalWidth, logicalHeight, density;
    void ApplyViewport(Map packet) {
        var size = packet.ContainsKey("viewport") ? packet["viewport"] as Map : null;
        if(size==null)return;
        int w=Convert.ToInt32(size["width"]),h=Convert.ToInt32(size["height"]),units=Convert.ToInt32(size["units"]);
        if(w<120 || h<120 || w>1920 || h>1920 || w*h>1440*900 || units<3 || units>5)return;
        if(w==logicalWidth && h==logicalHeight && units==density)return;
        // Windows caps a top-level Form to the monitor's maximum tracking size.
        // The child controller needs the full requested raster even on 720p PCs.
        surfaceEpoch++;StopCast();
        view.Size=new Size(w*units/3,h*units/3);
        Fit(view.Size);
        // WebView2 preview captures the controller's pixel bounds. CDP metrics
        // override also clamps the preview to CSS pixels, losing the extra detail.
        Fix(view,units);
        logicalWidth=w;logicalHeight=h;density=units;
        Unmeasured();
    }
    // Select a visible video, including same-origin embeds. Keep pause and resume
    // tied to the exact URL validated by the parent. Do not scrape page traffic.
    // A video fed by script has no address: src stays empty, and the key alone
    // lets the page be paused and resumed while the player opens it by its address.
    const string FindVideo=@"(wanted=>{
        const hits=[];
        function visit(root,width,height){
            for(const v of root.querySelectorAll('video')){
                const fed=v.srcObject;
                if(v.mediaKeys||Object.prototype.toString.call(fed)==='[object MediaStream]'||!v.videoWidth||v.readyState<1)continue;
                const r=v.getBoundingClientRect();
                const area=Math.max(0,Math.min(width,r.right)-Math.max(0,r.left))*Math.max(0,Math.min(height,r.bottom)-Math.max(0,r.top));
                if(!area||v.ownerDocument.defaultView.getComputedStyle(v).visibility==='hidden')continue;
                let src=fed?'':v.currentSrc;
                if(src.startsWith('blob:')){
                    const links=[...new Set([...v.querySelectorAll('source')].map(s=>s.src).filter(u=>/^https?:/.test(u)))];
                    if(links.length===1)src=links[0];
                }
                const file=/^https?:/.test(src),key=file?src:'page:'+(fed?'':v.currentSrc);
                if(!wanted||key===wanted)hits.push({v,src:file?src:'',key,area});
            }
            for(const f of root.querySelectorAll('iframe')){
                const r=f.getBoundingClientRect();
                if(r.width&&r.height&&r.bottom>0&&r.right>0&&r.left<width&&r.top<height&&f.contentDocument)
                    visit(f.contentDocument,f.clientWidth,f.clientHeight);
            }
        }
        visit(document,innerWidth,innerHeight);
        return hits.sort((a,b)=>Number(!!b.src)-Number(!!a.src)||Number(a.v.paused)-Number(b.v.paused)||b.area-a.area)[0];
    })";
    readonly Dictionary<int,ulong> navigating=new Dictionary<int,ulong>();
    readonly HashSet<int> uncommitted=new HashSet<int>();
    bool loading { get {return navigating.ContainsKey(current);} }
    bool pressed, keyboard;
    int httpStatus;
    string issue = "", streamUrl = "", videoKey = "";
    int pauseToken;
    bool pausedByPlayer, nothingPlays;
    DateTime inspectAfter;
    Map video, videoLocate;
    async Task Locate(Map command) {
        if(!command.ContainsKey("navigation") || Convert.ToInt32(command["navigation"])!=nav ||
           !command.ContainsKey("request") || !command.ContainsKey("tab") || Convert.ToInt32(command["tab"])!=current)return;
        int before=nav;
        string script=@"(()=>{
          const videos=[],frames=[{top:true,screen:[0,0],view:[0,0,innerWidth,innerHeight],videos:videos}];
          function measure(doc,x,y,level) {
            if(level>6||videos.length>=16)return;
            for(const v of doc.querySelectorAll('video')) {
              const r=v.getBoundingClientRect(),s=doc.defaultView.getComputedStyle(v);
              if(r.width>0&&r.height>0&&s.visibility!=='hidden'&&s.opacity!=='0'&&videos.length<16)
                videos.push({rect:[x+r.left,y+r.top,r.width,r.height],playing:!v.paused&&!v.ended});
            }
            for(const f of doc.querySelectorAll('iframe'))try {
              const r=f.getBoundingClientRect();
              if(f.contentDocument&&r.width&&r.height)measure(f.contentDocument,x+r.left+f.clientLeft,y+r.top+f.clientTop,level+1);
            }catch(e){}
          }
          measure(document,0,0,0);return frames;
        })()";
        var frames=json.DeserializeObject(await ReadDocument(script));
        if(nav==before && frames!=null)videoLocate=new Map{{"request",command["request"]},{"ports",1},{"frames",frames}};
    }
    // Remember only whether WebView2 itself sent the current origin for a
    // media request. Never hand the page path, cookies or other headers to AVIO.
    readonly System.Collections.Generic.HashSet<string> referred = new System.Collections.Generic.HashSet<string>();
    string MediaReferer() {
        Uri page;
        if(!referred.Contains(streamUrl) || !Uri.TryCreate(web.Source,UriKind.Absolute,out page))return "";
        return page.GetLeftPart(UriPartial.Authority)+"/";
    }
    void MediaRequest(object sender, CoreWebView2WebResourceRequestedEventArgs args) {
        string url=args.Request.Uri;
        referred.Remove(url);
        var headers=args.Request.Headers;
        if(!headers.Contains("Referer") || !Page(url) || !Page(web.Source) || web.Source=="about:blank")return;
        Uri referer;
        if(!Uri.TryCreate(headers.GetHeader("Referer"),UriKind.Absolute,out referer))return;
        var page=new Uri(web.Source);
        if(page.GetLeftPart(UriPartial.Authority)!=referer.GetLeftPart(UriPartial.Authority))return;
        if(referred.Count>=128)referred.Clear();
        referred.Add(url);
    }
    // A script requested during a link click may be deferred until the next
    // document loads. Keep the command pipe responsive in the meantime.
    TaskCompletionSource<bool> documentChanged=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
    Map prompt;
    int promptSerial;
    CoreWebView2ScriptDialogOpeningEventArgs scriptDialog;
    CoreWebView2Deferral dialogWait;
    string selectQuery,selectState;
    void EndPrompt(bool accepted=false) {
        var saved=scriptDialog;
        var wait=dialogWait;
        prompt=null;dialogWait=null;scriptDialog=null;selectQuery=null;selectState=null;
        if(wait!=null) {
            try {if(accepted)saved.Accept();}
            finally {wait.Complete();}
        }
    }
    void OnDialog(int tab,CoreWebView2ScriptDialogOpeningEventArgs e) {
        if(tab!=current || prompt!=null || paused || uncommitted.Contains(tab))return;
        if(e.Kind!=CoreWebView2ScriptDialogKind.Alert && e.Kind!=CoreWebView2ScriptDialogKind.Confirm)return;
        Uri uri;
        string host=Uri.TryCreate(e.Uri,UriKind.Absolute,out uri)?uri.Host:"";
        var text=e.Message??"";
        ClearElement();dialogWait=e.GetDeferral();scriptDialog=e;
        prompt=new Map {{"id",++promptSerial},{"kind",e.Kind==CoreWebView2ScriptDialogKind.Alert?"alert":"confirm"},
                        {"title",host},{"message",text.Substring(0,Math.Min(512,text.Length))}};
        keyboard=false;
        documentChanged.TrySetResult(true);
        documentChanged=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    // The shared VR prompt panel handles selection and paging. Avoid the
    // desktop popup by checking the element under an actual pointer click.
    async Task<bool> PickSelect(double x,double y) {
        int before=nav;
        var lookup=@"const [x,y]="+json.Serialize(new[]{x,y})+@";
            const s=document.elementFromPoint(innerWidth*x,innerHeight*y);
            if(!(s instanceof HTMLSelectElement)||s.matches(':disabled')||!s.options.length||s.options.length>512)return null;
            const view={kind:s.multiple?'multiple':'single',title:(s.getAttribute('aria-label')||s.name||'').slice(0,128),
              items:Array.from(s.options,(o,i)=>({id:String(i),label:o.label.slice(0,128),disabled:o.matches(':disabled'),selected:o.selected}))};";
        var result=json.Deserialize<string>(await ReadDocument("(()=>{"+lookup+"return JSON.stringify(view);})()"));
        if(nav!=before || prompt!=null)return true;
        if(String.IsNullOrEmpty(result) || result=="null" || result.Length>200000)return false;
        var options=json.Deserialize<Map>(result);
        if(options==null)return false;
        selectQuery=lookup;selectState=result;
        options["id"]=++promptSerial;prompt=options;keyboard=false;
        return true;
    }
    async Task Answer(Map cmd) {
        if(prompt==null || !cmd.ContainsKey("tab") || !cmd.ContainsKey("prompt") ||
            Convert.ToInt32(cmd["tab"])!=current || Convert.ToInt32(cmd["prompt"])!=promptSerial)return;
        bool accepted=Field(cmd,"response")=="confirm";
        string lookup=selectQuery, state=selectState;
        EndPrompt(accepted);
        if(lookup==null || !accepted)return;
        var ids=new List<int>();
        if(cmd.ContainsKey("ids"))foreach(var raw in (System.Collections.IEnumerable)cmd["ids"]) {
            int index;
            if(Int32.TryParse(Convert.ToString(raw),out index) && index>=0 && index<512)ids.Add(index);
        }
        await ReadDocument("(()=>{"+lookup+"if(JSON.stringify(view)!=="+json.Serialize(state)+")return;"+
            "const chosen="+json.Serialize(ids)+@";
             if(!s.multiple && chosen.length!==1)return;
             for(const o of s.options)if(!o.matches(':disabled'))o.selected=chosen.includes(o.index);
             for(const type of ['input','change'])s.dispatchEvent(new Event(type,{bubbles:true}));})()");
    }
    // A page in an endless loop never answers. Give up on that answer only.
    // The browser, its other tabs and every control keep working.
    const int AnswerLimit=1200;
    const string PauseMedia="document.querySelectorAll('video,audio').forEach(x=>x.pause())";
    readonly HashSet<int> hung=new HashSet<int>();
    async Task<bool> Answers(Task query,int limit=AnswerLimit) {
        var changed=documentChanged.Task;
        int asked=current;
        var first=await Task.WhenAny(query,changed,Task.Delay(limit));
        if(first==query)return true;
        if(first!=changed && asked==current && dialogWait==null){hung.Add(asked);AwaitRecovery(query,asked);}
        else ObserveAbandoned(query);
        return false;
    }
    // Clicks and keys wait here meanwhile, in order. Moves are not worth it.
    readonly List<Map> deferred=new List<Map>();
    async void AwaitRecovery(Task query,int asked) {
        var page=web;
        try {await query;} catch(Exception) {}
        // The page may recover while another tab is in front.
        try {
            WebView2 tab;
            if(!tabs.TryGetValue(asked,out tab) || tab.CoreWebView2!=page || !hung.Remove(asked))return;
            if(paused)await page.ExecuteScriptAsync(PauseMedia);
        } catch(Exception) {}
    }
    bool Defer(Map command) {
        string kind=Field(command,"action");
        if(!hung.Contains(current) || (kind!="pointer" && kind!="custom"))return false;
        if(Field(command,"command")!="move" && deferred.Count<24)deferred.Add(command);
        return true;
    }
    async Task<string> ReadDocument(string script,int limit=AnswerLimit) {
        if(uncommitted.Contains(current) || dialogWait!=null || hung.Contains(current))return "null";
        var query=web.ExecuteScriptAsync(script);
        return await Answers(query,limit)?await query:"null";
    }
    // Renderer and browser processes can exit at any time. Reload one tab with
    // its history, or reopen every address after the shared process is gone.
    readonly Dictionary<int,DateTime> crashed=new Dictionary<int,DateTime>();
    readonly HashSet<int> dead=new HashSet<int>();
    readonly Dictionary<int,string> addresses=new Dictionary<int,string>();
    readonly Queue<KeyValuePair<int,string>> reopen=new Queue<KeyValuePair<int,string>>();
    bool browserLost;
    int restarts;
    DateTime restartedAt;
    void Failed(int id,CoreWebView2ProcessFailedEventArgs args) {
        switch(args.ProcessFailedKind) {
            case CoreWebView2ProcessFailedKind.BrowserProcessExited:
                browserLost=true;break;
            case CoreWebView2ProcessFailedKind.RenderProcessExited:
                dead.Add(id);navigating.Remove(id);uncommitted.Remove(id);break;
            default:return;
        }
        if(id!=current && !browserLost)return;
        try {ResetPage();}
        catch(InvalidOperationException) {}
        catch(System.Runtime.InteropServices.COMException) {}
    }
    void Revive() {
        if(!dead.Remove(current))return;
        DateTime before;
        bool again=crashed.TryGetValue(current,out before) && (DateTime.UtcNow-before).TotalSeconds<20;
        crashed[current]=DateTime.UtcNow;
        // A page that crashes right after its reload stays closed until asked.
        if(again){issue="RenderProcessExited";return;}
        web.Reload();
    }
    // Dispose of the tab's controller too. A hung renderer ignores Reload.
    async Task Rebuild(int id,string address) {
        // The only private page would take the sign-in with it. Another stands in for that moment.
        var other=incognito?await Blank(Own()):null;
        try {
            Drop(id);
            await OpenTab(id,address);
        } finally {if(other!=null)Discard(other);}
    }
    void Drop(int id) {
        WebView2 old;
        if(!tabs.TryGetValue(id,out old))return;
        sites.Closed(id);
        if(live!=null && id==current){latest=null;live=null;}
        tabs.Remove(id);frames.Remove(id);navigating.Remove(id);uncommitted.Remove(id);hung.Remove(id);dead.Remove(id);empty.Remove(id);openers.Remove(id);
        if(current==id){current=0;view=null;}
        Discard(old);
    }
    async Task Restart() {
        if((DateTime.UtcNow-restartedAt).TotalMinutes>2)restarts=0;
        if(++restarts>3)throw new InvalidOperationException("Browser keeps exiting");
        restartedAt=DateTime.UtcNow;
        int shown=current;
        var rows=tabs.Keys.OrderBy(i=>i==shown?0:1).ThenBy(i=>i).Select(i=>new KeyValuePair<int,string>(i,addresses.ContainsKey(i)?addresses[i]:"about:blank")).ToList();
        foreach(var waiting in reopen)rows.Add(waiting);
        reopen.Clear();
        latest=null;live=null;
        LeaveStore();
        foreach(int id in tabs.Keys.ToArray())Drop(id);
        browserLost=false;
        environment=await CoreWebView2Environment.CreateAsync(null,profile,options);
        sites.Dispose();sites=Bridge();sites.Restarted();
        await OpenTab(rows[0].Key,rows[0].Value);
        foreach(var row in rows.Skip(1))reopen.Enqueue(row);
    }
    static async void ObserveAbandoned(Task query) {
        try {await query;} catch(Exception) {}
    }
    async Task InspectMedia() {
        if(DateTime.UtcNow<inspectAfter || loading)return;
        inspectAfter=DateTime.UtcNow.AddMilliseconds(350);
        int generation=nav;
        string page=web.Source;
        var state=json.Deserialize<Map>(await ReadDocument("(()=>{const hit="+FindVideo+"("+
            (pausedByPlayer && videoKey!=""?json.Serialize(videoKey):"null")+@");
            if(!hit)return null;
            const v=hit.v;
            return {src:hit.src,key:hit.key,time:v.currentTime||0,playing:!v.paused,width:v.videoWidth,height:v.videoHeight};
        })()"));
        if(nav!=generation || page!=web.Source)return;
        streamUrl="";
        video=null;
        if(state==null)return;
        string link=Field(state,"src"),key=Field(state,"key");
        state.Remove("src");state.Remove("key");
        if(link==""){videoKey=key;video=state;return;}
        if(!Page(link)||link=="about:blank")return;
        Uri target=new Uri(link),origin=new Uri(page);
        if(!origin.IsLoopback && (target.IsLoopback || target.HostNameType!=UriHostNameType.Dns && origin.Host!=target.Host))return;
        if(origin.Scheme=="https" && target.Scheme!="https")return;
        streamUrl=videoKey=link;
        video=state;
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    // Windows keeps a window no larger than the desktop. At high clarity a page is 1500 pixels tall, more than a
    // 1440p or 1080p screen has: cut short, the window was refused for capture and every picture went through the
    // slow previews. Nobody sees this window, so it may have the size of its page.
    protected override void WndProc(ref Message m) {
        base.WndProc(ref m);
        if(m.Msg!=0x24)return; // WM_GETMINMAXINFO
        System.Runtime.InteropServices.Marshal.WriteInt32(m.LParam,32,4096); // ptMaxTrackSize
        System.Runtime.InteropServices.Marshal.WriteInt32(m.LParam,36,4096);
    }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool SetWindowPos(IntPtr handle,IntPtr after,int x,int y,int width,int height,uint flags);
    // A Form cuts its size to the desktop once more by itself, so Windows is asked directly.
    void Fit(Size size) {
        ClientSize=size;
        SetWindowPos(Handle,IntPtr.Zero,0,0,size.Width,size.Height,0x0002|0x0004|0x0010); // no move, z-order or focus
    }
    // Beside the desktop, which grows or shrinks when streaming software adds or removes its own screens. A window
    // that has come to lie on a screen is not captured either.
    int row;
    void Beside() {
        var bounds=SystemInformation.VirtualScreen;
        var place=new Point(bounds.Right+8,bounds.Top+3300*row);
        if(Location!=place)Location=place;
    }
    [System.Runtime.InteropServices.DllImport("user32.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
    static extern bool SetProp(IntPtr handle,string name,IntPtr value);
    protected override void OnHandleCreated(EventArgs args) {
        base.OnHandleCreated(args);
        SetProp(Handle,"Thru3D.VRBrowser.Surface",new IntPtr(System.Diagnostics.Process.GetCurrentProcess().Id));
    }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern uint GetDpiForWindow(IntPtr handle);
    uint Dpi() {
        try { uint dpi=GetDpiForWindow(Handle);return dpi>0?dpi:96; } catch(EntryPointNotFoundException) {return 96;}
    }
    // The engine follows the monitor this hidden window counts as, and the user's text size. Either changes how
    // much page fits in the picture, so the scale is ours: the control keeps its controller to itself.
    static readonly System.Reflection.FieldInfo Controller=typeof(WebView2).GetFields(System.Reflection.BindingFlags.Instance|
        System.Reflection.BindingFlags.NonPublic).FirstOrDefault(f=>typeof(CoreWebView2Controller).IsAssignableFrom(f.FieldType));
    bool fixedScale;
    void Fix(WebView2 page,int units) {
        fixedScale=false;
        try {
            var own=Controller==null?null:Controller.GetValue(page) as CoreWebView2Controller;
            if(own!=null){
                own.ShouldDetectMonitorScaleChanges=false;
                own.RasterizationScale=1; // Any fraction makes the previews a pixel or two off, and the window is never read.
                fixedScale=true;
            }
        } catch(NotImplementedException) {} catch(InvalidOperationException) {} catch(System.Runtime.InteropServices.COMException) {}
        page.ZoomFactor=units*32.0/(fixedScale?96:Dpi());
    }
    // The page as it lies in the picture. Clicks go by this, whatever the scale turned out to be.
    int pageWidth,pageHeight;
    bool measured;
    void Unmeasured() {pageWidth=logicalWidth;pageHeight=logicalHeight;measured=false;}
    async Task Measure() {
        var lifetime=documentChanged.Task;
        var size=json.Deserialize<int[]>(await ReadDocument("[innerWidth|0,innerHeight|0]"));
        if(lifetime.IsCompleted || size==null || size.Length!=2 || size[0]<60 || size[1]<60)return;
        pageWidth=size[0];pageHeight=size[1];measured=true;
    }
    public VRBrowser(string folder) {
        profile=folder;
        AutoScaleMode=AutoScaleMode.None;
        ShowInTaskbar=false;
        FormBorderStyle=FormBorderStyle.None;
        StartPosition=FormStartPosition.Manual;
        Beside();
        ClientSize=new Size(1440,900);
        Shown+=Run;
    }
    static string Field(Map m,string k) { return m.ContainsKey(k)?Convert.ToString(m[k]):""; }
    static bool Page(string s) {
        Uri u;
        return s=="about:blank" || (s.Length<=8192 && Uri.TryCreate(s,UriKind.Absolute,out u) &&
            (u.Scheme=="https" || u.Scheme=="http") && u.UserInfo=="" && !u.IsUnc);
    }
    byte[] Receive() {
        int len=input.ReadInt32();
        if(len<=0 || len>1048576)throw new InvalidDataException();
        var data=input.ReadBytes(len);
        if(data.Length!=len)throw new EndOfStreamException();
        return data;
    }
    void Reply(object result,byte[] pixels=null) {
        byte[] data=System.Text.Encoding.UTF8.GetBytes(json.Serialize(result));
        output.Write(data.Length);output.Write(data);if(pixels!=null)output.Write(pixels);output.Flush();
    }
    // Only the active embedded page can produce frames. This DevTools
    // connection is internal to WebView2. It opens no debugging port.
    CoreWebView2 live;
    CoreWebView2DevToolsProtocolEventReceiver receiver;
    int liveEpoch=-1;
    byte[] latest;
    long arrived, delivered, previews;
    // Strip the large base64 field before parsing the small CDP envelope.
    // DevTools can change field order or escape data, so retain the JSON path.
    Map CastData(string payload, out string jpg) {
        const string marker="\"data\":\"";
        int begin=payload.IndexOf(marker,StringComparison.Ordinal);
        if(begin>=0) {
            begin+=marker.Length;
            int end=payload.IndexOf('"',begin);
            if(end>begin && end-begin<5300000 && payload.IndexOf('\\',begin,end-begin)<0) {
                jpg=payload.Substring(begin,end-begin);
                return json.Deserialize<Map>(payload.Remove(begin,end-begin));
            }
        }
        var data=json.Deserialize<Map>(payload);
        jpg=Field(data,"data");return data;
    }
    DateTime fallbackAt;
    int missEpoch=-1;
    async void StopCast() {
        var old=live;
        latest=null;live=null;
        if(old==null)return;
        try {
            receiver.DevToolsProtocolEventReceived-=OnFrame;
            await old.CallDevToolsProtocolMethodAsync("Page.stopScreencast","{}");
        } catch(Exception) {}
    }
    async void OnFrame(object sender,CoreWebView2DevToolsProtocolEventReceivedEventArgs args) {
        var producer=live;
        if(producer==null || receiver!=sender)return;
        try {
            string jpg;
            var data=CastData(args.ParameterObjectAsJson,out jpg);
            arrived++;
            int id=Convert.ToInt32(data["sessionId"]);
            if(liveEpoch==surfaceEpoch && producer==web && !paused && !pausedByPlayer) {
                if(jpg.Length>0 && jpg.Length<5300000) {
                    latest=Convert.FromBase64String(jpg);
                    fallbackAt=DateTime.UtcNow.AddMilliseconds(850);
                }
            }
            await producer.CallDevToolsProtocolMethodAsync("Page.screencastFrameAck",json.Serialize(new{sessionId=id}));
        } catch(Exception) { if(live==producer){missEpoch=liveEpoch;StopCast();} }
    }
    async Task<byte[]> PageFrame() {
        int epochId=surfaceEpoch;
        if(missEpoch!=epochId && (live!=web || liveEpoch!=epochId)) {
            StopCast();
            fallbackAt=DateTime.MinValue;
            if(missEpoch!=epochId) {
                try {
                    live=web;liveEpoch=epochId;
                    receiver=web.GetDevToolsProtocolEventReceiver("Page.screencastFrame");
                    receiver.DevToolsProtocolEventReceived+=OnFrame;
                    var starting=web.CallDevToolsProtocolMethodAsync("Page.startScreencast",json.Serialize(new {
                        format="jpeg",quality=88,maxWidth=view.Width,maxHeight=view.Height,everyNthFrame=1
                    }));
                    if(await Answers(starting,3000))await starting;
                } catch(Exception) {missEpoch=epochId;StopCast();}
            }
        }
        if(epochId!=surfaceEpoch)return null;
        if(latest!=null){var data=latest;latest=null;delivered++;return data;}
        if(DateTime.UtcNow<fallbackAt)return null;
        fallbackAt=DateTime.UtcNow.AddMilliseconds(180);
        previews++;
        return await CapturePage(web,epochId);
    }
    int surfaceEpoch;
    async Task<byte[]> CapturePage(CoreWebView2 source,int stamp) {
        // An abandoned capture still writes here, so leave disposal to the GC.
        var stream=new MemoryStream();
        try {
            var shot=source.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Jpeg,stream);
            if(!await Answers(shot,1500))return null;
            await shot;
            if(stamp==surfaceEpoch && source==web && stream.Length<=4000000)return stream.ToArray();
        } catch(System.Runtime.InteropServices.COMException) {}
          catch(InvalidOperationException) {}
        return null;
    }

    internal static CoreWebView2EnvironmentOptions Route(Map setup) {
            var settings=new CoreWebView2EnvironmentOptions();
            string server=Field(setup,"server"), bypass=Field(setup,"bypass");
            if(server.Length!=0) {
                if(!System.Text.RegularExpressions.Regex.IsMatch(server,@"\Ahttp://[a-zA-Z0-9.\[\]:_-]+:\d{1,5}\z") ||
                    !System.Text.RegularExpressions.Regex.IsMatch(bypass,@"\A[a-zA-Z0-9.\[\]:_,*/<>-]*\z"))
                    throw new InvalidDataException();
                var rules=new List<string>();
                foreach(var rule in bypass.Split(',')) {
                    if(rule.Length==0)continue;
                    rules.Add(rule);
                    System.Net.IPAddress ip;
                    if(rule.IndexOfAny(new[]{'/','<','[','*',':'})<0 && !System.Net.IPAddress.TryParse(rule,out ip))
                        rules.Add("*."+rule);
                }
                settings.AdditionalBrowserArguments="--proxy-server="+server+" --proxy-bypass-list="+string.Join(";",rules);
            }
            return settings;
    }

    CoreWebView2EnvironmentOptions options;
    SiteBridge sites;
    SiteData siteData;
    Extensions extensions;
    // What a tab may show: a page of the web, or one of an extension the user added.
    bool Opens(string s) {return Page(s) || extensions.Owner(s)!=null;}
    string Address(string s) {return Opens(s)?s:"about:blank";}
    async void TellStore(CoreWebView2 only=null) {
        foreach(var tab in tabs.Values.Select(t=>t.CoreWebView2).Where(t=>only==null || t==only).ToArray()) {
            try {if(extensions.InStore(tab.Source))await tab.ExecuteScriptAsync(extensions.Tell());}
            catch(InvalidOperationException) {}
            catch(System.Runtime.InteropServices.COMException) {}
        }
    }
    // Its pages were part of the copy that is gone.
    void ExtensionMoved(string id,bool there) {
        foreach(var tab in tabs.ToArray()) {
            string address;
            if(!addresses.TryGetValue(tab.Key,out address) || !address.StartsWith("chrome-extension://"+id+"/",StringComparison.Ordinal))continue;
            if(there)tab.Value.CoreWebView2.Navigate(address);
            else if(tabs.Count>1)finished.Add(tab.Key);
            else tab.Value.CoreWebView2.Navigate("about:blank");
        }
    }
    async Task ShowExtension(string id,bool settings) {
        string address=extensions.Address(id,settings);
        if(address=="")return;
        if(!settings && view.Visible) {
            // The page its button is about is the one shown last, over all windows of the browser.
            view.Visible=false;view.Visible=true;
        }
        int same=tabs.Keys.FirstOrDefault(i=>addresses.ContainsKey(i) && addresses[i]==address);
        if(same==0)await NewTab(address,current);
        else if(same!=current) {
            openers[same]=current;
            ActivateTab(same);web.Reload();
        }
    }
    readonly HashSet<int> finished=new HashSet<int>();
    // Back to the page an extension's popup was opened over.
    void Finish(int id) {
        int back;
        if(!tabs.ContainsKey(id))return;
        if(tabs.Count<2){tabs[id].CoreWebView2.Navigate("about:blank");return;}
        if(current==id)ActivateTab(openers.TryGetValue(id,out back) && tabs.ContainsKey(back)?back:tabs.Keys.First(i=>i!=id));
        Drop(id);addresses.Remove(id);crashed.Remove(id);
    }
    // The website data page is about the ordinary windows. A private one asks their profile through a page of its own.
    Task<WebView2> store;
    async Task<CoreWebView2> Store() {
        if(!incognito)return web;
        if(store==null || store.IsFaulted) {
            var options=environment.CreateCoreWebView2ControllerOptions();
            options.IsInPrivateModeEnabled=unkept;
            store=Blank(options);
        }
        return (await store).CoreWebView2;
    }
    async void LeaveStore() {
        var old=store;store=null;
        if(old==null)return;
        try {Discard(await old);}
        catch(InvalidOperationException) {}
        catch(System.Runtime.InteropServices.COMException) {}
    }
    // Runs beside the other commands: a long list may take a moment.
    async void Websites(string action,Map item) {
        var visited=((System.Collections.IEnumerable)(item.ContainsKey("visited")?item["visited"]:new object[0])).Cast<object>().Select(Convert.ToString)
            .Concat(tabs.Values.Where(t=>!incognito).Select(t=>t.CoreWebView2.Source)).Where(u=>u!="about:blank" && Page(u)).Select(u=>new Uri(u).GetLeftPart(UriPartial.Authority)).Distinct().ToList();
        string site=action=="clear_site"?Field(item,"site"):null;
        bool cleared=false;
        if(action=="site_data")await siteData.Show(Convert.ToBoolean(item["open"]),visited);
        else if(site!="")cleared=await siteData.Clear(site,visited);
        if(incognito){if(siteData.State.Count==0)LeaveStore();return;}
        if(!cleared)return;
        // A page left standing would go on as signed in.
        foreach(var tab in tabs.ToArray()) {
            string address=tab.Value.CoreWebView2.Source;
            if(address=="about:blank" || !Page(address) || hung.Contains(tab.Key) || tab.Key==current && pauseToken>0)continue;
            if(site==null || SiteData.Site(new Uri(address).Host)==site)tab.Value.CoreWebView2.Reload();
        }
    }
    internal static string Adapter(string name) {
        using(var stream=System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using(var reader=new StreamReader(stream,System.Text.Encoding.UTF8))return reader.ReadToEnd();
    }
    SiteBridge Bridge() {return new SiteBridge(Adapter("web-background.js"),Adapter("web-content.js"),privateSession,incognito?PrivateProfile:"");}
    async void Run(object sender,EventArgs args) {
        try {
            var initial=await Task.Run(()=>Receive());
            var setup=json.Deserialize<Map>(System.Text.Encoding.UTF8.GetString(initial));
            unkept=!setup.ContainsKey("private") || Convert.ToBoolean(setup["private"]);
            incognito=setup.ContainsKey("incognito") && Convert.ToBoolean(setup["incognito"]);
            privateSession=unkept || incognito;
            // Another window of the player's browser is another process over the same profile. Its tabs have
            // numbers of their own, and its surface does not lie over the others'.
            if(setup.ContainsKey("first"))nextId=downloadId=Convert.ToInt32(setup["first"]);
            if(setup.ContainsKey("slot"))row=Convert.ToInt32(setup["slot"]);
            var settings=Route(setup);
            settings.AdditionalBrowserArguments=(settings.AdditionalBrowserArguments??"")+" --disable-background-timer-throttling --disable-renderer-backgrounding --disable-backgrounding-occluded-windows";
            // Every browser over this profile must say the same here, or the second one does not start.
            settings.AreBrowserExtensionsEnabled=true;
            options=settings;
            sites=Bridge();
            extensions=new Extensions(profile,()=>web,()=>environment.BrowserVersionString,Field(setup,"server"),Field(setup,"bypass"),privateSession);
            extensions.Moved+=ExtensionMoved;
            extensions.Told+=()=>TellStore();
            siteData=new SiteData(Store,unkept);
            environment=await CoreWebView2Environment.CreateAsync(null,profile,settings);
            await NewTab("about:blank");
            if(incognito && Convert.ToBoolean(setup["fresh"]))await web.Profile.ClearBrowsingDataAsync();
            if(!incognito)extensions.Start(!setup.ContainsKey("slot") || Convert.ToInt32(setup["slot"])==0);
            while(!IsDisposed) {
                var data=initial??await Task.Run(()=>Receive());
                initial=null;
                var packet=json.Deserialize<Map>(System.Text.Encoding.UTF8.GetString(data));
                Exception fault=null;
                try {await Serve(packet);}
                catch(InvalidOperationException error){fault=error;}
                catch(System.Runtime.InteropServices.COMException error){fault=error;}
                if(fault==null)continue;
                // The failure event may arrive after the call that noticed it.
                for(int i=0;i<20 && !browserLost && dead.Count==0;i++)await Task.Delay(50);
                if(!browserLost && dead.Count==0)throw fault;
                packet["commands"]=new object[0];
                await Serve(packet);
            }
        } catch(Exception error){
            try { Reply(new {success=true,failure=error is WebView2RuntimeNotFoundException?"WebView2 Runtime unavailable":"Browser unavailable"}); } catch(IOException){}
        }
        finally { EndPrompt();Close(); }
    }
    // Exactly one reply per packet. It is written last, so a failed attempt
    // can be repeated after the browser process has been replaced.
    async Task Serve(Map packet) {
        if(browserLost)await Restart();
        else if(reopen.Count>0 && tabs.Count<TabLimit){
            var row=reopen.Dequeue();
            await OpenTab(row.Key,row.Value,false);
        }
        Revive();
        Beside();
        ApplyViewport(packet);
        var batch=new List<Map>();
        if(!hung.Contains(current)){batch.AddRange(deferred);deferred.Clear();}
        foreach(Map command in (System.Collections.IEnumerable)packet["commands"])batch.Add(command);
        foreach(Map command in batch) {
            if(Defer(command))continue;
            var input=Dispatch(command);
            string kind=Field(command,"action");
            // Creating or replacing a tab legitimately takes seconds.
            if(await Answers(input,kind=="pointer" || kind=="custom"?2000:12000))await input;
        }
        if(pendingTab!=null){
            var to=pendingTab;pendingTab=null;
            await NewTab(to,current,pendingClick);
        }
        // An attachment opened "in a new window" leaves a tab without a page.
        if(emptyTab!=0){
            int id=emptyTab,back;emptyTab=0;
            if(id==current && openers.TryGetValue(id,out back) && tabs.ContainsKey(back))ActivateTab(back);
        }
        foreach(int id in savedTabs.ToArray()){
            if(id==current || !tabs.ContainsKey(id))continue;
            Drop(id);addresses.Remove(id);crashed.Remove(id);
        }
        savedTabs.Clear();
        foreach(int id in finished.ToArray()){finished.Remove(id);Finish(id);}
        extensions.Look();
        if(!paused && !loading && !hung.Contains(current) && prompt==null && web.Source!="about:blank" && Page(web.Source))await InspectMedia();
        var url=Address(web.Source);
        if(!loading && url!="about:blank")addresses[current]=url;
        var title=web.DocumentTitle??"";
        if(title.Length>200)title=title.Substring(0,200);
        byte[] frame=null;
        bool canShow=!paused && !hung.Contains(current) && !pausedByPlayer && dialogWait==null && !uncommitted.Contains(current) && url!="about:blank";
        int captureEpoch=surfaceEpoch;
        bool nativeReady=canShow && !loading && ClientSize==view.Size;
        if(canShow && (!nativeReady || !packet.ContainsKey("capture") || Convert.ToInt32(packet["capture"])!=surfaceEpoch)) {
            frame=await PageFrame();
        } else { StopCast(); }
        if(captureEpoch!=surfaceEpoch) {
            nativeReady=false; frame=null;
            url=Address(web.Source);
            title=web.DocumentTitle??"";
            if(title.Length>200)title=title.Substring(0,200);
        }
        Reply(new {success=true,arrived,delivered,previews,surface=surfaceEpoch,window=nativeReady?Handle.ToInt64():0,
            client=new[]{ClientSize.Width,ClientSize.Height},pixel_width=view.Width,pixel_height=view.Height,bytes=frame==null?0:frame.Length,media=streamUrl,referer=MediaReferer(),sites=sites.Take(),session=TakeSession(),state=new {active=true,viewport_width=logicalWidth,viewport_height=logicalHeight,
            video_locate=videoLocate??new Map(),videos=video==null?new Map[0]:new[]{video},pc_media=video!=null && streamUrl!="",
            pause_token=pauseToken,pause_confirmed=pauseToken>0 && (video==null?nothingPlays:!Convert.ToBoolean(video["playing"])),custom_keyboard=keyboard,url=url,title=title,loading=loading,error=issue,page_notice=Newest(siteData.Notice,extensions.Notice),extensions=extensions.State,extension_page=extensions.Name(url),site_data=siteData.State,http_status=httpStatus,
            focused_window=1,tab_id=current,navigation=nav,press=press,prompt=prompt??new Map(),element=element??new Map(),max_windows=1,downloads=downloads,editing=keyboard,can_back=web.CanGoBack,can_forward=web.CanGoForward,
            keyboard_visible=keyboard,keyboard_epoch=epoch, start_page=url=="about:blank",
            @private=incognito,tab_list=tabs.Select(p=>new {id=p.Key,window=1,@private=incognito,title=(p.Value.CoreWebView2.DocumentTitle??"").Substring(0,Math.Min(200,(p.Value.CoreWebView2.DocumentTitle??"").Length)),
                url=Address(p.Value.CoreWebView2.Source),active=p.Key==current}).Concat(reopen.Select(p=>new {id=p.Key,window=1,@private=incognito,title="",url=p.Value,active=false})).ToArray()}},frame);
    }
    static Map Newest(Map a,Map b) {
        return a.Count==0 || b.Count>0 && Convert.ToInt32(b["serial"])>Convert.ToInt32(a["serial"])?b:a;
    }
    // The sign-in of one site, for the page the user just asked to open in the player.
    // Goes to the parent once, over its pipe. Only the paired domains of WebVideoSessionScope.
    Map session;
    Map TakeSession() {var value=session;session=null;return value;}
    async Task Session(string address,object request) {
        var kept=new List<Map>();
        Uri uri;
        if(Page(address) && Uri.TryCreate(address,UriKind.Absolute,out uri)) {
            var group=json.Deserialize<string[][]>(Adapter("web-scope.json")).FirstOrDefault(g=>g.Any(d=>Under(uri.Host,d)));
            if(group!=null)foreach(var c in await web.CookieManager.GetCookiesAsync("")) {
                if(kept.Count>=256 || c.Value.Length>8192 || !group.Any(d=>Under(c.Domain.TrimStart('.'),d)))continue;
                var row=new Map{{"name",c.Name},{"value",c.Value},{"domain",c.Domain},{"path",c.Path},{"secure",c.IsSecure},
                    {"httpOnly",c.IsHttpOnly},{"hostOnly",!c.Domain.StartsWith(".")}};
                if(!c.IsSession)row["expirationDate"]=(c.Expires.ToUniversalTime()-new DateTime(1970,1,1)).TotalSeconds;
                kept.Add(row);
            }
        }
        session=new Map{{"id",request},{"cookies",kept}};
    }
    static bool Under(string host,string domain) {
        return host.Equals(domain,StringComparison.OrdinalIgnoreCase) || host.EndsWith("."+domain,StringComparison.OrdinalIgnoreCase);
    }
    void ResetPage() {
        ClearElement();requestedDownload=null;deferred.Clear();EndPrompt();
        downloadNavigation="";pausedStream="";
        documentChanged.TrySetResult(true);
        documentChanged=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        surfaceEpoch++;StopCast();
        lastGesture=DateTime.MinValue;nav++;videoLocate=null;referred.Clear();video=null;streamUrl=videoKey="";pauseToken=0;pausedByPlayer=nothingPlays=false;
        keyboard=false;pressed=false;dragging=false;httpStatus=0;issue="";inspectAfter=DateTime.MinValue;
    }
    void ActivateTab(int id) {
        if(id==current || !tabs.ContainsKey(id))return;
        if(view!=null){view.CoreWebView2.IsMuted=true;view.Visible=false;}
        current=id;view=tabs[id];web=view.CoreWebView2;
        if(logicalWidth>0){
            view.Size=new Size(logicalWidth*density/3,logicalHeight*density/3);
            Fit(view.Size);
            Fix(view,density);
        }
        Unmeasured();
        view.Visible=true;view.BringToFront();web.IsMuted=paused;
        ResetPage();
    }
    async Task NewTab(string address,int opener=0,DateTime click=default(DateTime)) {
        if(tabs.Count+reopen.Count>=TabLimit || !Opens(address))return;
        int id=++nextId;
        if(opener!=0)openers[id]=opener;
        await OpenTab(id,address,true,click);
    }
    async Task OpenTab(int id,string address,bool show=true,DateTime gesture=default(DateTime)) {
        addresses[id]=address;empty.Add(id);
        var next=new WebView2{Size=ClientSize};
        Controls.Add(next);
        await next.EnsureCoreWebView2Async(environment,Own());
        var target=next.CoreWebView2;
        target.Settings.AreDevToolsEnabled=false;
        target.Settings.AreHostObjectsAllowed=false;
        target.Settings.IsWebMessageEnabled=false;
        target.Settings.AreDefaultContextMenusEnabled=false;
        target.Settings.AreDefaultScriptDialogsEnabled=false;
        target.Settings.IsGeneralAutofillEnabled=false;
        target.Settings.IsPasswordAutosaveEnabled=false;
        target.Settings.AreBrowserAcceleratorKeysEnabled=false;
        target.PermissionRequested+=(s,e)=>{
            e.State=CoreWebView2PermissionState.Deny;
            if(e.PermissionKind!=CoreWebView2PermissionKind.MultipleAutomaticDownloads)return;
            try {e.SavesInProfile=false;}
            catch(NotImplementedException){return;}
            Uri from;
            if(id==current && picking && !paused && !pausedByPlayer && requestedDownload!=null &&
               (DateTime.UtcNow-lastGesture).TotalSeconds<=4 && CanSave(requestedDownload.AbsoluteUri) &&
               Uri.TryCreate(e.Uri,UriKind.Absolute,out from) &&
               from.GetLeftPart(UriPartial.Authority)==requestedDownload.GetLeftPart(UriPartial.Authority))
                e.State=CoreWebView2PermissionState.Allow;
        };
        target.AddWebResourceRequestedFilter("*",CoreWebView2WebResourceContext.Media);
        target.WebResourceRequested+=(s,e)=>{if(current==id)MediaRequest(s,e);};
        target.DownloadStarting+=Download;
        var children=new List<CoreWebView2Frame>();
        frames[id]=children;
        target.FrameCreated+=(s,e)=>{
            var frame=e.Frame;
            children.Add(frame);
            frame.Destroyed+=(o,a)=>children.Remove(frame);
        };
        target.ProcessFailed+=(s,e)=>{if(tabs.ContainsKey(id) && tabs[id]==next)Failed(id,e);};
        target.LaunchingExternalUriScheme+=(s,e)=>e.Cancel=true;
        target.NewWindowRequested+=(s,e)=>{
            e.Handled=true;
            string open;
            if(extensions.Called(e.Uri,out open)){if(open!=""){pendingTab=open;pendingClick=lastGesture;}return;}
            // What an extension opens from its background comes through the first tab, whichever is in front.
            if(e.IsUserInitiated && Opens(e.Uri) && (current==id || extensions.Any)){pendingTab=e.Uri;pendingClick=lastGesture;}
        };
        target.FrameNavigationStarting+=(s,e)=>{if(!Opens(e.Uri) && e.Uri!="about:srcdoc")e.Cancel=true;};
        target.WindowCloseRequested+=(s,e)=>{if(extensions.Owner(target.Source)!=null)finished.Add(id);};
        target.ScriptDialogOpening+=(s,e)=>OnDialog(id,e);
        target.NavigationStarting+=(s,e)=>{
            if(!Opens(e.Uri)){e.Cancel=true;return;}
            string wanted=extensions.Wanted(e.Uri,target.Source);
            if(wanted!=null) {
                e.Cancel=true;
                if(e.IsUserInitiated && current==id && wanted!="")extensions.FromStore(wanted);
                return;
            }
            if(sites.Hold(id,target,e.Uri,environment,this)){e.Cancel=true;return;}
            navigating[id]=e.NavigationId;hung.Remove(id);
            if(e.Uri!="about:blank")addresses[id]=e.Uri;
            uncommitted.Add(id);
            if(current==id){
                var click=lastGesture;
                // A redirect belongs to the same click as the address before it.
                bool follows=e.IsRedirected && e.NavigationId==gestureNavigation && downloadNavigation.Length>0;
                ResetPage();
                if(follows)downloadNavigation=e.Uri;
                // A link with Content-Disposition: attachment can start a navigation
                // before DownloadStarting. Never transfer this gesture to a new page.
                if(e.IsUserInitiated && !e.IsRedirected && (DateTime.UtcNow-click).TotalSeconds<=4){
                    downloadNavigation=e.Uri;clickedAddress=e.Uri;navigationGesture=click;gestureNavigation=e.NavigationId;
                }
            }
        };
        // Until the main document commits, the surface can still be the previous page.
        target.ContentLoading+=(s,e)=>{
            ulong expected;
            if(navigating.TryGetValue(id,out expected) && expected==e.NavigationId) {
                uncommitted.Remove(id);empty.Remove(id);
                if(current==id){downloadNavigation="";surfaceEpoch++;StopCast();}
            }
        };
        // The application's encrypted history owns visits and its clear action.
        // Keep a regular cookie jar only when history recording is enabled.
        target.NavigationCompleted+=async (s,e)=>{
            ulong expected;
            if(!navigating.TryGetValue(id,out expected) || expected!=e.NavigationId)return;
            navigating.Remove(id);
            // Non-document responses (downloads, HTTP 204) may never send ContentLoading.
            uncommitted.Remove(id);
            // An attachment ends its navigation as ConnectionAborted, before DownloadStarting.
            if(current==id && (e.IsSuccess || (e.WebErrorStatus!=CoreWebView2WebErrorStatus.OperationCanceled &&
                e.WebErrorStatus!=CoreWebView2WebErrorStatus.ConnectionAborted)))downloadNavigation="";
            TellStore(target);
            if(current==id){httpStatus=e.HttpStatusCode;issue=e.IsSuccess || httpStatus>=400 || e.WebErrorStatus==CoreWebView2WebErrorStatus.OperationCanceled?"":e.WebErrorStatus.ToString();}
            if(!privateSession){
                try {await target.Profile.ClearBrowsingDataAsync(CoreWebView2BrowsingDataKinds.BrowsingHistory);}
                catch(InvalidOperationException){}
                catch(System.Runtime.InteropServices.COMException){}
            }
        };
        // Only what is registered by now runs in the first page.
        if(!privateSession)await target.AddScriptToExecuteOnDocumentCreatedAsync(extensions.Script());
        tabs.Add(id,next);
        if(show)ActivateTab(id);
        else {target.IsMuted=true;next.Visible=false;}
        // Showing the tab already lets the next command run. Its address must
        // come after this one, so nothing may be awaited in between.
        var focus=target.CallDevToolsProtocolMethodAsync("Emulation.setFocusEmulationEnabled","{\"enabled\":true}");
        if(show && current==id)lastGesture=gesture;
        target.Navigate(address);
        await focus;
    }
    // Tabs that never showed a page, and the tab each new window came from.
    readonly HashSet<int> empty=new HashSet<int>();
    readonly HashSet<int> savedTabs=new HashSet<int>();
    readonly Dictionary<int,int> openers=new Dictionary<int,int>();
    int emptyTab;
    DateTime pendingClick;
    ulong gestureNavigation;
    string clickedAddress="";
    string pendingTab;
    // Pick mode delegates rendering, focus, hit testing and action labels to
    // WebBrowserPromptPanel. The page cannot choose the action or its path.
    Map element;
    string pickedLink, pickedMedia, pickedText;
    string[] choices;
    Uri requestedDownload;
    void ClearElement() {
        element=null; pickedLink=pickedMedia=pickedText=null; choices=null;
    }
    static string PickUrl(Map result,string key) {
        var s=Field(result,key);
        return s!="about:blank" && Page(s)?s:"";
    }
    static bool Downloadable(string ext) {
        return new[]{".jpg",".jpeg",".webp",".png",".gif",".avif",".mp4",".webm",".mkv",".mov",".mp3",".flac",".wav",".m4a",".ogg",".srt",".vtt",".ass",".pdf",".epub"}.Contains(ext);
    }
    bool CanSave(string address) {
        if(String.IsNullOrEmpty(address) || !Page(web.Source) || web.Source=="about:blank")return false;
        var uri=new Uri(address);
        return uri.GetLeftPart(UriPartial.Authority)==new Uri(web.Source).GetLeftPart(UriPartial.Authority)
            && Downloadable(Path.GetExtension(uri.AbsolutePath).ToLowerInvariant());
    }
    async Task InspectElement(double x,double y) {
        var lifetime=documentChanged.Task;
        if(!picking || element!=null || paused || loading || pausedByPlayer)return;
        var data=await ReadDocument(@"(()=>{const [x,y]="+json.Serialize(new[]{x,y})+@";
          const node=document.elementFromPoint(innerWidth*x,innerHeight*y);
          if(!node)return null;
          const a=node.closest('a[href]'), m=node.closest('img,video,audio');
          return {link:a?String(a.href).slice(0,8193):'',text:a?String(a.innerText||'').trim().slice(0,4096):'',
            kind:m?m.tagName:'',src:m?String(m.currentSrc||m.src||'').slice(0,8193):''};})()");
        if(lifetime.IsCompleted || prompt!=null || !picking || data=="null" || String.IsNullOrEmpty(data) || data.Length>65536)return;
        var hit=json.Deserialize<Map>(data);
        if(hit==null)return;
        string link=PickUrl(hit,"link"), media=PickUrl(hit,"src"), label=Field(hit,"text");
        var menu=new List<string>();
        if(media!="") {
            if(CanSave(media)) {
                switch(Field(hit,"kind")) {
                    case "IMG":menu.Add("save_image");break;
                    case "VIDEO":menu.Add("save_video");break;
                    case "AUDIO":menu.Add("save_audio");break;
                }
            }
            menu.Add("copy_source");
        }
        if(link!="") {
            menu.Add("open_link");
            if(CanSave(link) && link!=media)menu.Add("save_link");
            menu.Add("copy_link");
            if(label!="")menu.Add("copy_link_text");
        }
        if(menu.Count==0)return;
        pickedLink=link; pickedMedia=media; pickedText=label; choices=menu.ToArray();
        var display=new Uri(link!=""?link:media);
        bool mixed=media!="" && link!="" && media!=link;
        element=new Map{{"id",++promptSerial},{"title",mixed?"":display.Host},{"address",mixed?"":display.GetLeftPart(UriPartial.Path)},{"actions",choices}};
    }
    async Task ElementAction(Map cmd) {
        if(element==null || !picking || paused || pausedByPlayer || loading || uncommitted.Contains(current)
           || !cmd.ContainsKey("window") || Convert.ToInt32(cmd["window"])!=1 || prompt!=null || !cmd.ContainsKey("tab") || !cmd.ContainsKey("element")
           || Convert.ToInt32(cmd["tab"])!=current || Convert.ToInt32(cmd["element"])!=(int)element["id"])return;
        var command=Field(cmd,"choice");
        var value=command=="copy_link_text"?pickedText:command=="copy_source" || command=="save_audio" ||
            command=="save_image" || command=="save_video"?pickedMedia:pickedLink;
        bool offered=choices.Contains(command);
        ClearElement();
        if(!offered || String.IsNullOrEmpty(value))return;
        if(command=="open_link") {web.Navigate(value);return;}
        if(command.StartsWith("copy_",StringComparison.Ordinal)) {
            try{Clipboard.SetText(value);}catch(System.Runtime.InteropServices.ExternalException){}
            return;
        }
        if(!CanSave(value))return;
        // Cross-origin download attributes are ignored and could navigate instead.
        requestedDownload=new Uri(value);lastGesture=DateTime.UtcNow;
        await ReadDocument("(()=>{const a=document.createElement('a');a.href="+json.Serialize(value)+
            ";a.download='';a.click();})()");
    }
    void Download(object sender,CoreWebView2DownloadStartingEventArgs args) {
        args.Handled=true;
        var op=args.DownloadOperation;
        var name=Path.GetFileName(args.ResultFilePath);
        var item=new Map{{"id",++downloadId},{"state","failed"},{"name",name},{"private",incognito}};
        if(downloads.Count>=64)downloads.RemoveAt(0);
        downloads.Add(item);
        // Only a recent user gesture may start a media download. Retain the
        // runtime's default Downloads location, never run or overwrite a file.
        string ext=Path.GetExtension(name).ToLowerInvariant();
        bool attachment=sender==web && downloadNavigation.Length>0 &&
            (String.Equals(downloadNavigation,op.Uri,StringComparison.Ordinal) || String.Equals(clickedAddress,op.Uri,StringComparison.Ordinal)) && (DateTime.UtcNow-navigationGesture).TotalSeconds<=4;
        if(attachment){
            downloadNavigation="";
            uncommitted.Remove(current);
            issue="";httpStatus=0;
        }
        // Closing the tab now would cancel the transfer.
        int owner=attachment && empty.Contains(current) && openers.ContainsKey(current)?current:0;
        if(owner!=0)emptyTab=owner;
        if(sender!=web || paused || pausedByPlayer || (picking && requestedDownload==null) ||
           (!attachment && (DateTime.UtcNow-lastGesture).TotalSeconds>4) ||
           !Downloadable(ext) || (requestedDownload!=null && !String.Equals(requestedDownload.AbsoluteUri,op.Uri,StringComparison.Ordinal)) ||
           name.IndexOfAny(Path.GetInvalidFileNameChars())>=0) {args.Cancel=true;if(owner!=0)savedTabs.Add(owner);return;}
        lastGesture=DateTime.MinValue;requestedDownload=null;
        string dest=args.ResultFilePath;
        for(int i=1;File.Exists(dest)&&i<100;i++)
            dest=Path.Combine(Path.GetDirectoryName(args.ResultFilePath),Path.GetFileNameWithoutExtension(name)+" ("+i+")"+ext);
        if(File.Exists(dest)){args.Cancel=true;if(owner!=0)savedTabs.Add(owner);return;}
        args.ResultFilePath=dest;
        item["state"]="running";item["name"]=Path.GetFileName(dest);
        op.BytesReceivedChanged+=(s,e)=>{item["received"]=op.BytesReceived;item["total"]=op.TotalBytesToReceive;};
        op.StateChanged+=(s,e)=>{item["state"]=op.State==CoreWebView2DownloadState.Completed?"done":op.State==CoreWebView2DownloadState.InProgress?"running":"failed";
            if(owner!=0 && op.State!=CoreWebView2DownloadState.InProgress)savedTabs.Add(owner);};
    }
    // Sliders, maps, progress bars and swipe strips follow the pointer itself.
    // Everything else scrolls, along the direction the drag started in. A hand slips while the
    // trigger closes: where nothing can scroll that is always a click, and elsewhere as long as it
    // stays small, or is over quickly. Pages that scroll took such a press for the start of a drag.
    bool grabbed, sideways;
    double lastX;
    string dragKind="";
    const double SlipPixels=64, TapPixels=24, QuickPixels=48, QuickMs=300;
    DateTime pressedAt;
    double Slip(string kind) {
        if(kind=="still")return SlipPixels;
        if(kind=="grab")return 0;
        return (DateTime.UtcNow-pressedAt).TotalMilliseconds<=QuickMs?QuickPixels:TapPixels;
    }
    // What became of the last press, for the log. No address, no text of the page.
    Map press=new Map();
    int pressSerial;
    void Pressed(string end,double across,double down) {
        press=new Map{{"serial",++pressSerial},{"end",end},{"kind",dragKind},{"across",(int)across},{"down",(int)down},
            {"wide",pageWidth},{"tall",pageHeight},{"asked",logicalWidth},{"dpi",(int)Dpi()},{"fixed",fixedScale},{"ms",(int)Math.Min(60000,(DateTime.UtcNow-pressedAt).TotalMilliseconds)}};
    }
    async Task<string> DragKind(double x,double y,bool across) {
        return (await ReadDocument("(()=>{const [x,y,across]="+json.Serialize(new object[]{x,y,across})+@";
          let node=document.elementFromPoint(innerWidth*x,innerHeight*y),view=window,left=innerWidth*x,top=innerHeight*y;
          for(let i=0;i<6&&node&&node.tagName==='IFRAME';i++){
            let inner=null;try{inner=node.contentDocument}catch(e){}
            if(!inner)return 'scroll';
            const r=node.getBoundingClientRect();left-=r.left+node.clientLeft;top-=r.top+node.clientTop;
            view=inner.defaultView;node=inner.elementFromPoint(left,top);
          }
          if(!node)return 'scroll';
          const rolls=(n,s)=>across?n.scrollWidth>n.clientWidth+1&&/auto|scroll/.test(s.overflowX):n.scrollHeight>n.clientHeight+1&&/auto|scroll/.test(s.overflowY);
          const plain=view.getComputedStyle(view.document.documentElement).cursor,body=view.document.body?view.getComputedStyle(view.document.body).cursor:plain;
          if(node.tagName==='CANVAS')return 'grab';
          const button=!!node.closest('a,button,[role=button]');
          for(let n=node,i=0;n&&n!==view.document.body&&n!==view.document.documentElement&&i<14;n=n.parentElement,i++){
            const s=view.getComputedStyle(n),r=n.getBoundingClientRect(),name=(typeof n.className==='string'?n.className:'')+' '+n.id;
            if(n.matches('input[type=range],[role=slider],[role=scrollbar]'))return 'grab';
            if(s.touchAction==='none')return button?'strip':'grab';
            if(s.cursor!==plain&&s.cursor!==body&&/grab|move|resize|url\(/.test(s.cursor))return 'grab';
            if(r.height<=48&&r.width>=120&&/progress|slider|seek|scrub|timeline/i.test(name))return 'grab';
            if(rolls(n,s))return 'scroll';
            // A strip named after a slider may lie in an ordinary scrolling box.
            if(across&&/swiper|carousel|slick|slider/i.test(name)){
              const box=n.parentElement;
              return box&&rolls(box,view.getComputedStyle(box))?'scroll':'strip';
            }
          }
          for(let n=node;n;n=n.parentElement)if(rolls(n,view.getComputedStyle(n)))return 'scroll';
          for(let w=view;;w=w.parent){
            const page=w.document.scrollingElement,fixed=[w.document.documentElement,w.document.body].some(e=>{
              if(!e)return false;
              const s=w.getComputedStyle(e);return (across?s.overflowX:s.overflowY)==='hidden'});
            if(page&&!fixed&&(across?page.scrollWidth>page.clientWidth+1:page.scrollHeight>page.clientHeight+1))return 'scroll';
            if(w===window)return 'still';
          }})()")).Trim('"');
    }
    async Task<bool> SameTarget(double x,double y) {
        return "true"==await ReadDocument("(()=>{const [a,b,x,y]="+json.Serialize(new object[]{anchorX,anchorY,x,y})+@";
          const at=(x,y)=>{
            const hit=document.elementFromPoint(innerWidth*x,innerHeight*y),known=hit?.closest('a,button,label,summary,input,select,textarea,iframe,[role],[onclick],[tabindex]');
            if(known||!hit||getComputedStyle(hit).cursor!=='pointer')return known;
            let top=hit;while(top.parentElement&&getComputedStyle(top.parentElement).cursor==='pointer')top=top.parentElement;
            return top;
          };
          const first=at(a,b);return !!first&&first===at(x,y);})()");
    }
    // Sign-in forms often live in a frame of another site. The top document
    // only sees the frame, so ask the frame itself.
    readonly Dictionary<int,List<CoreWebView2Frame>> frames=new Dictionary<int,List<CoreWebView2Frame>>();
    internal const string FocusState=@"(()=>{let a=document.activeElement;
        for(let i=0;i<8&&a;i++){
          if(a.shadowRoot&&a.shadowRoot.activeElement){a=a.shadowRoot.activeElement;continue;}
          if(a.tagName!=='IFRAME')break;
          let d=null;try{d=a.contentDocument}catch(e){}
          if(!d)return 'frame:'+(a.name||'');
          a=d.activeElement;
        }
        return a&&a.matches&&(a.isContentEditable||a.matches('textarea')||a.matches('input')&&/^(text|email|url|tel|search|password|number)$/.test(a.type))&&!a.disabled&&!a.readOnly?'yes':'no'})()";
    // Leave the text box. Run it in the page and in its frames: each reaches only its own site.
    internal const string DropFocus=@"(()=>{let a=document.activeElement;
        for(let i=0;i<8&&a;i++){
          let inner=a.shadowRoot?a.shadowRoot.activeElement:null;
          if(a.tagName==='IFRAME')try{inner=a.contentDocument.activeElement}catch(e){}
          if(!inner)break;
          a=inner;
        }
        if(a)a.blur()})()";
    internal static bool InFrame(string state) {return state!=null && state.StartsWith("frame:",StringComparison.Ordinal);}
    // One question to the frames of another site, after the page itself answered with the frame that has the focus.
    internal static async Task<bool> FrameEditing(string state,IEnumerable<CoreWebView2Frame> known,Task lifetime) {
        string name=state.Substring(6);
        var asked=new List<Task<string>>();
        foreach(var frame in known.Take(48).ToArray()) {
            // Another frame can keep an old focus. Only the one that has it now counts.
            try {if(frame.IsDestroyed()==0 && (name=="" || frame.Name==name))asked.Add(frame.ExecuteScriptAsync("document.hasFocus()?"+FocusState+":'no'"));}
            catch(InvalidOperationException) {}
            catch(System.Runtime.InteropServices.COMException) {}
        }
        var all=Task.WhenAll(asked);
        ObserveAbandoned(all);
        await Task.WhenAny(all,lifetime,Task.Delay(500));
        return asked.Any(t=>t.Status==TaskStatus.RanToCompletion && t.Result=="\"yes\"");
    }
    async Task<bool> Editing() {
        string state=json.Deserialize<string>(await ReadDocument(FocusState));
        if(state=="yes")return true;
        List<CoreWebView2Frame> known;
        if(!InFrame(state) || !frames.TryGetValue(current,out known))return false;
        var lifetime=documentChanged.Task;
        // The frame's own process may apply the focus slightly later.
        for(int turn=0;turn<3 && !lifetime.IsCompleted;turn++) {
            if(turn>0)await Task.Delay(80);
            if(await FrameEditing(state,known,lifetime))return true;
        }
        return false;
    }
    async Task Pointer(Map item) {
        if(prompt!=null || uncommitted.Contains(current))return;
        var lifetime=documentChanged.Task;
        var origin=web;
        string op=Field(item,"command");
        double x=Convert.ToDouble(item["x"]),y=Convert.ToDouble(item["y"]),scroll=Convert.ToDouble(item["scroll"]);
        if(op=="context") {await InspectElement(x,y);return;}
        if(element!=null)return;
        if(op=="down" || op=="select_down"){
            requestedDownload=null;
            downloadNavigation="";lastGesture=DateTime.MinValue;
        }
        if(op=="down" || op=="select_down" || !measured){
            await Measure();
            if(lifetime.IsCompleted)return;
        }
        if(picking || op.StartsWith("select_") || op=="scroll"){
            bool held=await Mouse(origin,json,op,pressed,x,y,scroll,pageWidth,pageHeight,lifetime);
            if(!lifetime.IsCompleted)pressed=held;
            return;
        }
        if(op=="down"){pressed=true;dragging=grabbed=sideways=false;dragKind="";anchorX=lastX=x;anchorY=lastY=y;pressedAt=DateTime.UtcNow;return;}
        if(op=="cancel"){
            if(grabbed)await Mouse(origin,json,"cancel",true,x,y,0,pageWidth,pageHeight,lifetime);
            pressed=dragging=grabbed=false;return;
        }
        if(pressed){
            double across=Math.Abs(anchorX-x)*pageWidth,down=Math.Abs(anchorY-y)*pageHeight;
            if(!dragging && dragKind=="" && (down>7 || across>7)){
                sideways=across>down;
                dragKind=await DragKind(anchorX,anchorY,sideways);
                if(lifetime.IsCompleted)return;
            }
            if(dragKind!="" && !dragging && Math.Max(down,across)<=Slip(dragKind)){
                if(op!="up")return;
                bool same=Math.Max(down,across)<=TapPixels || await SameTarget(x,y);
                if(lifetime.IsCompleted)return;
                if(!same){Pressed("left",across,down);pressed=false;return;}
                x=anchorX;y=anchorY;
            }
            else if(!dragging && dragKind!=""){
                dragging=true;
                grabbed=dragKind=="grab" || dragKind=="strip";
                if(grabbed){
                    // Dragging a picture must not start a desktop drag and drop.
                    try {await origin.CallDevToolsProtocolMethodAsync("Input.setInterceptDrags","{\"enabled\":true}");}
                    catch(System.Runtime.InteropServices.COMException) {}
                    catch(ArgumentException) {}
                    await Mouse(origin,json,"down",false,anchorX,anchorY,0,pageWidth,pageHeight,lifetime);
                }
                if(lifetime.IsCompleted)return;
            }
            if(dragging){
                if(grabbed)await Mouse(origin,json,op=="up"?"up":"move",true,x,y,0,pageWidth,pageHeight,lifetime);
                else if(sideways){
                    if(Math.Abs(lastX-x)>0.0001)await Mouse(origin,json,"scroll",false,anchorX,anchorY,0,pageWidth,pageHeight,lifetime,(x-lastX)*pageWidth/160);
                }
                else if(Math.Abs(lastY-y)>0.0001)await Mouse(origin,json,"scroll",false,anchorX,anchorY,(y-lastY)*pageHeight/160,pageWidth,pageHeight,lifetime);
                if(lifetime.IsCompleted)return;
                lastX=x;lastY=y;
            }
            if(op!="up")return;
            pressed=false;
            if(dragging){Pressed(grabbed?"drag":"scroll",across,down);dragging=grabbed=false;return;}
            Pressed("click",across,down);
            int before=nav;
            if(await PickSelect(anchorX,anchorY) || lifetime.IsCompleted)return;
            lastGesture=DateTime.UtcNow;
            await Mouse(origin,json,"down",false,anchorX,anchorY,0,pageWidth,pageHeight,lifetime);
            if(lifetime.IsCompleted)return;
            await Mouse(origin,json,"up",true,x,y,0,pageWidth,pageHeight,lifetime);
            if(before!=nav || lifetime.IsCompleted)return;
            bool editing=await Editing();
            if(before!=nav || lifetime.IsCompleted)return;
            keyboard=editing;if(keyboard)epoch++;
        }else if(op=="move")await Mouse(web,json,op,false,x,y,0,pageWidth,pageHeight);
    }
    async Task Dispatch(Map item) {
        var lifetime=documentChanged.Task;

        string action=Field(item,"action"), text=Field(item,"text");
        switch(action) {
            case "prompt":await Answer(item);break;
            case "site_restart":sites.Disconnect();break;
            case "site_session":await Session(Field(item,"url"),item["request"]);break;
            case "site_post":sites.Send(Field(item,"port"),Field(item,"data"));break;
            case "locate_video":await Locate(item);break;
            case "navigate":
                if(!Page(text))break;
                if(hung.Contains(current))await Rebuild(current,text);
                else web.Navigate(text);
                break;
            case "site_data":case "clear_site":case "clear_sites":Websites(action,item);break;
            case "extensions_store":
                if(incognito)break;
                if(web.Source=="about:blank" || tabs.Count+reopen.Count>=TabLimit)web.Navigate(extensions.StoreHome);
                else await NewTab(extensions.StoreHome);
                break;
            case "extension_run":case "extension_options":await ShowExtension(Field(item,"id"),action=="extension_options");break;
            case "extension_answer":case "extension_enable":case "extension_remove":case "extension_folder":extensions.Do(action,item);break;
            case "back":if(web.CanGoBack)web.GoBack();break;
            case "forward":if(web.CanGoForward)web.GoForward();break;
            case "reload":
                if(hung.Contains(current))await Rebuild(current,addresses.ContainsKey(current)?addresses[current]:web.Source);
                else web.Reload();
                break;
            case "stop":web.Stop();break;
            case "new":
                var address=text.Length>0?Address(text):"about:blank";
                if(!item.ContainsKey("show") || Convert.ToBoolean(item["show"]))await NewTab(address);
                else if(tabs.Count+reopen.Count<TabLimit)await OpenTab(++nextId,address,false);
                break;
            case "select":ActivateTab(Convert.ToInt32(item["tab"]));break;
            case "close_tab":
                int id=Convert.ToInt32(item["tab"]);
                if(tabs.ContainsKey(id) && extensions.Owner(addresses[id])!=null)Finish(id);
                else if(tabs.Count>1 && tabs.ContainsKey(id)){
                    if(current==id)ActivateTab(tabs.Keys.First(i=>i!=id));
                    Drop(id);addresses.Remove(id);crashed.Remove(id);
                }else if(id==current && hung.Contains(id))await Rebuild(id,"about:blank");
                else if(id==current)web.Navigate("about:blank");
                break;
            case "element_action":await ElementAction(item);break;
            case "pick_mode":ClearElement();downloadNavigation="";requestedDownload=null;lastGesture=DateTime.MinValue;picking=Convert.ToBoolean(item["on"]);pressed=false;break;
            case "copy_selection":
                var selected=json.Deserialize<string>(await ReadDocument("window.getSelection().toString().substring(0,8192)"));
                if(!lifetime.IsCompleted && !String.IsNullOrEmpty(selected))try{Clipboard.SetText(selected);}catch(System.Runtime.InteropServices.ExternalException){}
                break;
            case "blur":case "close":keyboard=false;break;
            case "show":keyboard=true;epoch++;break;
            case "pause_tab":case "resume_tab":
                if(Convert.ToInt32(item["navigation"])!=nav)return;
                if(action=="resume_tab"){
                    if(!pausedByPlayer || !item.ContainsKey("pause_token") || Convert.ToInt32(item["pause_token"])!=pauseToken)break;
                    // Release the page even if a single-page app removed/replaced its video.
                    pauseToken=0;pausedByPlayer=nothingPlays=false;inspectAfter=DateTime.MinValue;
                    if(pausedStream!=videoKey)break;
                }
                if(Field(item,"origin")!=web.Source || video==null && action!="pause_tab")break;
                if(action=="pause_tab"){
                    // The address can be opened before the page has shown its video at all.
                    string wanted=video==null?"":videoKey;
                    var ok=await ReadDocument(wanted==""?"(()=>{if("+FindVideo+"(null))return false;"+PauseMedia+";return true;})()":
                        "(()=>{let v="+FindVideo+"("+json.Serialize(wanted)+")?.v;if(!v)return false;v.pause();return v.paused;})()",4000); // the player waits 5 s for this
                    if(lifetime.IsCompleted)return;
                    if(ok=="true"){ClearElement();downloadNavigation="";requestedDownload=null;lastGesture=DateTime.MinValue;pausedStream=videoKey=wanted;nothingPlays=wanted=="";pausedByPlayer=true;pauseToken=Convert.ToInt32(item["pause_token"]);}
                } else {
                    int at=item.ContainsKey("position_ms")?Convert.ToInt32(item["position_ms"]):0;
                    bool play=item.ContainsKey("was_playing") && Convert.ToBoolean(item["was_playing"]);
                    await ReadDocument("(()=>{let v="+FindVideo+"("+json.Serialize(videoKey)+")?.v;if(!v)return;"+
                        (at>0?"v.currentTime="+at+"/1000;":"")+(play?"v.play().catch(()=>{});":"")+"})()");
                    if(lifetime.IsCompleted)return;
                }
                inspectAfter=DateTime.MinValue;
                break;
            case "pause":ClearElement();downloadNavigation="";requestedDownload=null;EndPrompt();lastGesture=DateTime.MinValue;paused=true;keyboard=false;pressed=false;web.IsMuted=true;await ReadDocument(PauseMedia);break;
            case "resume":paused=false;web.IsMuted=false;break;
            case "pointer":
                if(item.ContainsKey("tab") && Convert.ToInt32(item["tab"])!=current)break;
                if(item.ContainsKey("navigation") && Convert.ToInt32(item["navigation"])!=nav)break;
                await Pointer(item);break;
            case "custom":
                if(!keyboard || (item.ContainsKey("tab") && Convert.ToInt32(item["tab"])!=current) || Convert.ToInt32(item["navigation"])!=nav || Convert.ToInt32(item["epoch"])!=epoch)break;
                string key=Field(item,"command");
                await Key(web,json,key,text,lifetime);
                break;
        }
    }
    internal static async Task<bool> Mouse(CoreWebView2 web,JavaScriptSerializer json,string op,bool pressed,double x,double y,double scroll,int width,int height,Task lifetime=null,double across=0) {
                bool down=op=="down" || op=="select_down";
                bool up=op=="up" || op=="cancel" || op=="select_up";
                bool wheel=op=="scroll";
                if(up && !pressed)return false;
                if(down || up)pressed=down;
                var ev=new Map {{"type",wheel?"mouseWheel":down?"mousePressed":up?"mouseReleased":"mouseMoved"},
                    {"x",Math.Max(0,Math.Min(width-1,x*width))},
                    {"y",Math.Max(0,Math.Min(height-1,y*height))},
                    {"button",down||up||pressed?"left":"none"},{"buttons",pressed?1:0},{"clickCount",down||up?1:0}};
                if(wheel){ev["deltaX"]=-across*160;ev["deltaY"]=-scroll*160;}
                if(down)await web.CallDevToolsProtocolMethodAsync("Emulation.setFocusEmulationEnabled","{\"enabled\":true}");
                if(lifetime!=null && lifetime.IsCompleted)return false;
                await web.CallDevToolsProtocolMethodAsync("Input.dispatchMouseEvent",json.Serialize(ev));
        return pressed;
    }
    internal static async Task Key(CoreWebView2 web,JavaScriptSerializer json,string key,string text,Task lifetime=null) {
                var keys=new Dictionary<string,int>{{"backspace",8},{"enter",13},{"left",37},{"right",39},{"delete",46},{"home",36},{"end",35}};
                if(keys.ContainsKey(key)) {
                    string label=key=="left"?"ArrowLeft":key=="right"?"ArrowRight":Char.ToUpperInvariant(key[0])+key.Substring(1);
                    foreach(string kind in new[]{"rawKeyDown","keyUp"}) {
                        if(lifetime!=null && lifetime.IsCompleted)return;
                        await web.CallDevToolsProtocolMethodAsync("Input.dispatchKeyEvent",json.Serialize(
                            new{type=kind,key=label,windowsVirtualKeyCode=keys[key]}));
                    }
                } else if(text.Length>0 && text.Length<8192)
                    await web.CallDevToolsProtocolMethodAsync("Input.insertText",json.Serialize(new{text=text}));
    }
}
