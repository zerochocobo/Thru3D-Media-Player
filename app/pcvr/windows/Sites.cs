using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Map=System.Collections.Generic.Dictionary<string,object>;

// Carries DevTools events from the page to the shared site adapters and their
// reports to the player. All extension semantics live in app/pcvr/web.
sealed class SiteBridge {
    static readonly string[] Events={"Page.frameAttached","Page.frameNavigated","Page.navigatedWithinDocument","Page.frameDetached",
        "Runtime.bindingCalled","Target.detachedFromTarget",
        "Network.requestWillBeSent","Network.requestWillBeSentExtraInfo","Network.responseReceivedExtraInfo","Network.responseReceived",
        "Network.loadingFinished","Network.loadingFailed"};
    // A tab that never opens one of these keeps the plain browser: no DevTools domains, no scripts.
    static readonly string[] Hosts={"bilibili.com","b23.tv","weibo.com","weibo.cn","v.qq.com","sports.qq.com","mgtv.com","youku.com","iqiyi.com",
        "douyin.com","iesdouyin.com","cctv.com","cctv.cn","miguvideo.com","nicovideo.jp","nico.ms","twitch.tv","tiktok.com","instagram.com","ted.com",
        "redbull.com","redbull.tv","streamable.com","reddit.com","naver.com","archive.org","odysee.com","dailymotion.com","dai.ly"};
    public static bool Supported(string address) {
        Uri uri;
        return Uri.TryCreate(address,UriKind.Absolute,out uri) && uri.Scheme=="https" && Hosts.Any(h=>uri.Host==h || uri.Host.EndsWith("."+h));
    }
    static readonly HashSet<string> Methods=new HashSet<string>{"Runtime.evaluate","Runtime.releaseObject","DOM.describeNode","Network.getResponseBody"};
    // Holding new frames at their start would let the scripts in first, but it also holds the
    // page's workers, and players that decode in one then fail.
    const string Children="{\"autoAttach\":true,\"waitForDebuggerOnStart\":false,\"flatten\":true,\"filter\":[{\"type\":\"iframe\"}]}";
    readonly JavaScriptSerializer json=new JavaScriptSerializer{MaxJsonLength=64000000,RecursionLimit=200};
    readonly Dictionary<int,CoreWebView2> pages=new Dictionary<int,CoreWebView2>();
    readonly List<object> outbox=new List<object>();
    readonly string token="t"+Guid.NewGuid().ToString("N");
    readonly string content;
    readonly bool incognito;
    readonly string profile; // that of a private window, or empty
    readonly HashSet<int> ready=new HashSet<int>();
    readonly Dictionary<int,CoreWebView2> preparing=new Dictionary<int,CoreWebView2>();
    readonly Dictionary<int,string> held=new Dictionary<int,string>();
    readonly Queue<string> early=new Queue<string>();
    CoreWebView2 host;
    WebView2 view;
    CoreWebView2Environment environment;
    Form owner;
    int failures;
    public Action<string> Log=s=>{};
    readonly string background;
    public SiteBridge(string adapters,string script,bool privately,string own) {
        background=adapters;incognito=privately;profile=own;
        content=script.Replace("THRU3D_TOKEN","\""+token+"\"").Replace("THRU3D_SITES",json.Serialize(Hosts));
    }

    bool started;
    // The first supported address starts it. Events until then wait in order.
    async void Start() {
        started=true;
        try {await Open();}
        catch(Exception e) {Log("start "+e.GetType().Name);Revive();}
    }
    // The pages keep playing. Each offers its button again when it is next loaded.
    void Revive() {
        if(!started)return;
        host=null;early.Clear();outbox.Clear();Restarted();
        Release();
        if(++failures>3)return;
        foreach(int id in pages.Keys)Announce(id);
        Start();
    }
    async Task Open() {
        var view=this.view=new WebView2{Visible=false,Size=new System.Drawing.Size(8,8)};
        owner.Controls.Add(view);
        var options=environment.CreateCoreWebView2ControllerOptions();
        if(profile!="")options.ProfileName=profile;
        options.IsInPrivateModeEnabled=true;
        await view.EnsureCoreWebView2Async(environment,options);
        var web=view.CoreWebView2;
        web.Settings.AreHostObjectsAllowed=false;
        web.Settings.IsWebMessageEnabled=true;
        var loaded=new TaskCompletionSource<bool>();
        var ready=new TaskCompletionSource<bool>();
        EventHandler<CoreWebView2NavigationCompletedEventArgs> done=(s,e)=>loaded.TrySetResult(true);
        web.NavigationCompleted+=done;
        // An empty page of its own over https: some adapters need crypto.subtle, which a blank page lacks.
        web.AddWebResourceRequestedFilter("https://adapters.invalid/*",CoreWebView2WebResourceContext.All);
        web.WebResourceRequested+=(s,e)=>{
            e.Response=environment.CreateWebResourceResponse(new System.IO.MemoryStream(System.Text.Encoding.ASCII.GetBytes("<!doctype html>")),200,"OK","Content-Type: text/html");
        };
        web.Navigate("https://adapters.invalid/");
        await loaded.Task;
        web.NavigationCompleted-=done;
        web.NavigationStarting+=(s,e)=>e.Cancel=true;
        // The loss of the whole browser is answered by the browser window, for every tab at once.
        web.ProcessFailed+=(s,e)=>{if(view==this.view && e.ProcessFailedKind==CoreWebView2ProcessFailedKind.RenderProcessExited)Revive();};
        web.WebMessageReceived+=async (s,e)=>{
            var m=json.Deserialize<Map>(e.WebMessageAsJson);
            if(m.ContainsKey("ready"))ready.TrySetResult(true); else await Receive(m);
        };
        await web.ExecuteScriptAsync(background);
        if(await Task.WhenAny(ready.Task,Task.Delay(5000))!=ready.Task)throw new InvalidOperationException("Site adapters did not start");
        if(view!=this.view)return;
        host=web;
        while(early.Count>0)host.PostWebMessageAsJson(early.Dequeue());
    }
    void Post(object value) {Raw(json.Serialize(value));}
    void Raw(string message) {
        if(host!=null)try{host.PostWebMessageAsJson(message);}catch(InvalidOperationException){}catch(System.Runtime.InteropServices.COMException){}
        else if(failures<=3 && early.Count<8192)early.Enqueue(message);
    }
    static string Text(Map m,string key) {object v;return m.TryGetValue(key,out v) && v!=null?Convert.ToString(v):"";}
    async Task Receive(Map m) {
        if(m.ContainsKey("log")){Log(Text(m,"log"));return;}
        if(m.ContainsKey("native")) {
            m["private"]=profile!="";
            // A hidden player polls rarely. Only the newest report of a page matters.
            if(Text(m,"kind")=="media")outbox.RemoveAll(o=>Text((Map)o,"kind")=="media" && Text((Map)o,"port")==Text(m,"port"));
            outbox.Add(m);
            return;
        }
        if(m.ContainsKey("cookies")) {
            var id=m["cookies"];
            try {
                var page=pages.Values.FirstOrDefault();
                var list=await page.CookieManager.GetCookiesAsync(Text(m,"url"));
                Post(new{id=id,result=list.Select(c=>new{name=c.Name,value=c.Value,domain=c.Domain,path=c.Path,secure=c.IsSecure,
                    httpOnly=c.IsHttpOnly,hostOnly=!c.Domain.StartsWith("."),expirationDate=c.IsSession?0:(c.Expires.ToUniversalTime()-new DateTime(1970,1,1)).TotalSeconds}).ToArray()});
            } catch(Exception e){Post(new{id=id,failed=e.GetType().Name});}
            return;
        }
        if(m.ContainsKey("call")) {
            var id=m["call"];
            CoreWebView2 page;
            string method=Text(m,"method"),session=Text(m,"session");
            if(!Methods.Contains(method) || !pages.TryGetValue(Convert.ToInt32(m["tab"]),out page)){Post(new{id=id,failed="Closed"});return;}
            try {
                var reply=await Call(page,session,method,json.Serialize(m["params"]));
                // Bodies stay text, so a large response is not parsed and written again here.
                Raw("{\"id\":"+Convert.ToInt32(id)+",\"result\":"+reply+"}");
            } catch(Exception e){Post(new{id=id,failed=e.GetType().Name});}
        }
    }
    static Task<string> Call(CoreWebView2 page,string session,string method,string args) {
        return session.Length==0?page.CallDevToolsProtocolMethodAsync(method,args):page.CallDevToolsProtocolMethodForSessionAsync(session,method,args);
    }
    async Task Enter(CoreWebView2 page,string session) {
        await Task.WhenAll(
            Call(page,session,"Page.enable","{}"),
            Call(page,session,"Runtime.addBinding",json.Serialize(new{name=token})),
            Call(page,session,"Network.enable","{\"maxTotalBufferSize\":67108864,\"maxResourceBufferSize\":8388608,\"maxPostDataSize\":65536}"),
            Call(page,session,"Page.addScriptToEvaluateOnNewDocument",json.Serialize(new{source=content,runImmediately=session.Length>0})),
            Call(page,session,"Target.setAutoAttach",Children));
    }
    // From NavigationStarting. The first supported page of a tab waits until its
    // scripts are in place: the document can otherwise commit before them.
    public bool Hold(int id,CoreWebView2 page,string address,CoreWebView2Environment environment,Form owner) {
        bool wanted=Supported(address);
        held.Remove(id);
        if(wanted && !ready.Contains(id)) {
            held[id]=address;
            Prepare(id,page,environment,owner);
            return true;
        }
        if(wanted)Watch(id,page);
        return false;
    }
    void Watch(int id,CoreWebView2 page) {
        if(pages.ContainsKey(id))return;
        pages[id]=page;
        Announce(id);
    }
    void Announce(int id) {Post(new{tab_open=id,token=token,incognito=incognito});}
    async void Prepare(int id,CoreWebView2 page,CoreWebView2Environment environment,Form owner) {
        CoreWebView2 other;
        if(preparing.TryGetValue(id,out other) && other==page)return;
        preparing[id]=page;
        try {
            Listen(id,page);
            await Enter(page,"");
        } catch(Exception e) {Log("enter "+e.GetType().Name);}
        // The page still opens when the adapters cannot.
        if(!preparing.TryGetValue(id,out other) || other!=page)return;
        preparing.Remove(id);
        ready.Add(id);
        string address;
        if(!held.TryGetValue(id,out address))return;
        held.Remove(id);
        try {
            page.Navigate(address);
            if(!started){this.environment=environment;this.owner=owner;Start();}
        } catch(Exception e) {Log("start "+e.GetType().Name);}
    }
    void Listen(int id,CoreWebView2 page) {
        foreach(var name in Events) {
            string kind=name;
            page.GetDevToolsProtocolEventReceiver(name).DevToolsProtocolEventReceived+=(s,e)=>{
                if(kind=="Page.frameNavigated") {
                    // The page changes here; a download or an empty answer leaves the one before it in place.
                    var frame=(Map)json.Deserialize<Map>(e.ParameterObjectAsJson)["frame"];
                    if(!frame.ContainsKey("parentId")){if(Supported(Text(frame,"url")))Watch(id,page);else Forget(id);}
                    if(pages.ContainsKey(id))Renew(id,page,e.SessionId??"");
                }
                if(pages.ContainsKey(id))
                    Raw("{\"tab\":"+id+",\"event\":\""+kind+"\",\"session\":"+json.Serialize(e.SessionId??"")+",\"params\":"+e.ParameterObjectAsJson+"}");
            };
        }
        page.GetDevToolsProtocolEventReceiver("Page.domContentEventFired").DevToolsProtocolEventReceived+=(s,e)=>{
            if(pages.ContainsKey(id))Renew(id,page,e.SessionId??"");
        };
        page.GetDevToolsProtocolEventReceiver("Target.attachedToTarget").DevToolsProtocolEventReceived+=async (s,e)=>{
            if(!pages.ContainsKey(id))return;
            try {
                string session=Text(json.Deserialize<Map>(e.ParameterObjectAsJson),"sessionId");
                await Enter(page,session);
                Renew(id,page,session); // the frame's document may already be running
            } catch(Exception error){Log("frame "+error.GetType().Name);}
        };
    }
    // Runtime.enable would give every new document its binding, but pages can tell that it is
    // on, and some then blank themselves. Without it each new document has to be given one, and
    // one already added is not given again.
    async Task Bind(CoreWebView2 page,string session) {
        string name=json.Serialize(new{name=token});
        try {await Task.WhenAll(Call(page,session,"Runtime.removeBinding",name),Call(page,session,"Runtime.addBinding",name));}
        catch(Exception e){Log("bind "+e.GetType().Name);}
    }
    // Given again once the page has settled: a report made between the two calls above is lost, and
    // the page then says it again. What was heard is not heard twice.
    readonly Dictionary<string,int> renewals=new Dictionary<string,int>();
    async void Renew(int id,CoreWebView2 page,string session) {
        string key=id+"/"+session;
        int turn,now;
        renewals.TryGetValue(key,out turn);
        renewals[key]=++turn;
        await Bind(page,session);
        await Task.Delay(1500);
        if(!renewals.TryGetValue(key,out now) || now!=turn)return;
        renewals.Remove(key);
        if(pages.ContainsKey(id))await Bind(page,session);
    }
    void Forget(int id) {if(pages.Remove(id))Post(new{tab_close=id});}
    public void Closed(int id) {Forget(id);ready.Remove(id);held.Remove(id);preparing.Remove(id);}
    public void Restarted() {outbox.Insert(0,new Map{{"native","reset"}});}
    public void Disconnect() {outbox.Clear();Post(new{restart=true});}
    public void Send(string port,string data) {Post(new{post=port,data=data});}
    public object[] Take() {var result=outbox.ToArray();outbox.Clear();return result;}
    public void Dispose() {
        host=null;started=false;pages.Clear();
        Release();
    }
    void Release() {
        var old=view;view=null;
        if(old!=null)try {old.Dispose();}
        catch(InvalidOperationException) {}
        catch(System.Runtime.InteropServices.COMException) {}
    }
}
