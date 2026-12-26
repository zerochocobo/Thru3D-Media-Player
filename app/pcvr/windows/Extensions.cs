using System;
using System.IO;
using System.Net;
using System.Linq;
using System.Drawing;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using Microsoft.Web.WebView2.Core;
using Map=System.Collections.Generic.Dictionary<string,object>;

// The extensions the player added to this browser, from the Edge store or from a folder. WebView2 only takes a
// folder and leaves the rest to its host: fetching and checking the package, the question before it is added, the
// list, the popup and the updates. Every extension runs from a copy of ours, <id>/<number>, beside the profile;
// list.json names them. All windows of the browser share both, so changes are made under a lock file.
sealed class Extensions {
    public const string Home="/addons/Microsoft-Edge-Extensions-Home";
    const string Scheme="chrome-extension://", Add="/addons/thru3d-add/";
    const string Everywhere="<all_urls>";
    const int PackageLimit=96*1024*1024, MostAsks=4;
    static readonly JavaScriptSerializer json=new JavaScriptSerializer{MaxJsonLength=64*1024*1024,RecursionLimit=200};
    static readonly DateTime Epoch=new DateTime(1970,1,1);

    readonly string root;
    readonly Func<CoreWebView2> page;
    readonly Func<string> version;
    readonly IWebProxy proxy;
    readonly bool ordinary; // extensions do not run in private pages, nor in any page while the history is off
    readonly string store="https://microsoftedge.microsoft.com", packages="https://edge.microsoft.com";
    // The address of an extension's page is no longer right: it has started again (true) or is gone.
    public event Action<string,bool> Moved=delegate{};
    // The store's pages show what is added and what is on its way.
    public event Action Told=delegate{};
    public Map Notice=new Map();
    public Map State=new Map();
    sealed class Question {
        public Map Text;
        public TaskCompletionSource<bool> Answer=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
    }
    readonly List<Question> asks=new List<Question>();
    readonly HashSet<string> busy=new HashSet<string>();
    List<Map> list=new List<Map>();
    DateTime stamp, lookAt;
    bool ready;
    int asked;

    public Extensions(string profile,Func<CoreWebView2> page,Func<string> version,string server,string bypass,bool privateSession) {
        root=Path.Combine(Path.GetDirectoryName(profile.TrimEnd('\\')),"WebExtensions");
        this.page=page;this.version=version;ordinary=!privateSession;
        // Tests stand in for the store. The signature is checked all the same.
        Uri local;
        if(Uri.TryCreate(Environment.GetEnvironmentVariable("THRU3D_PCVR_EXTENSION_STORE")??"",UriKind.Absolute,out local) && local.IsLoopback)
            store=packages=local.GetLeftPart(UriPartial.Authority);
        if(server!="")proxy=new WebProxy(server,false,bypass.Split(',').Where(r=>r!="" && r.IndexOfAny(new[]{'/','<','['})<0)
            .Select(r=>@"://([^/:]*\.)?"+Regex.Escape(r.TrimStart('*','.'))+"(:|/|$)").ToArray());
    }

    static string Text(Map m,string key) {return m!=null && m.ContainsKey(key)?Convert.ToString(m[key],CultureInfo.InvariantCulture):"";}
    static Map Part(Map m,string key) {return m!=null && m.ContainsKey(key)?m[key] as Map:null;}
    static bool Flag(Map m,string key) {return m.ContainsKey(key) && Convert.ToBoolean(m[key]);}
    static List<string> Texts(Map m,string key) {
        var values=m!=null && m.ContainsKey(key)?m[key] as IEnumerable:null;
        return values==null || values is string || values is Map?new List<string>():values.OfType<string>().ToList();
    }
    static bool Site(string permission) {return permission==Everywhere || permission.Contains("://");}
    // Names and descriptions come from the extension: one line, no control or direction characters.
    static string Line(string text,int limit) {
        var plain=new string((text??"").Select(c=>Char.IsWhiteSpace(c) || Char.IsControl(c)?' ':c)
            .Where(c=>!(c>='\u202A' && c<='\u202E') && !(c>='\u2066' && c<='\u2069') && c!='\u200E' && c!='\u200F').ToArray());
        plain=Regex.Replace(plain," {2,}"," ").Trim();
        return plain.Substring(0,Math.Min(limit,plain.Length));
    }

    Map Find(string id) {return list.FirstOrDefault(r=>Text(r,"id")==id);}
    // The extension whose own page this is, or null.
    public Map Owner(string url) {
        if(!ordinary || url==null || url.Length>8192 || !url.StartsWith(Scheme,StringComparison.Ordinal) || url.Length<Scheme.Length+33 || url[Scheme.Length+32]!='/')return null;
        var found=Find(url.Substring(Scheme.Length,32));
        return found!=null && Flag(found,"enabled")?found:null;
    }
    public string Name(string url) {return Text(Owner(url),"name");}
    public bool Any {get {return ordinary && list.Any(r=>Flag(r,"enabled"));}}
    public string StoreHome {get {return store+Home;}}
    public bool InStore(string url) {return ordinary && url.StartsWith(store+"/addons",StringComparison.Ordinal);}
    // The extension a button on the store's page asks for, or null.
    public string Wanted(string url,string from) {
        if(!ordinary || !url.StartsWith(store+Add,StringComparison.Ordinal))return null;
        string id=url.Substring(store.Length+Add.Length);
        return InStore(from) && Crx.IsId(id)?id:"";
    }
    // What to open for the row of an extension, or for its settings.
    public string Address(string id,bool settings) {
        var row=Find(id);
        if(row==null || !Flag(row,"enabled"))return "";
        string path=settings?Text(row,"options"):Text(row,"popup")!=""?Text(row,"popup"):Text(row,"options");
        return path==""?"":Scheme+id+"/"+path.TrimStart('/');
    }
    // True when an extension's page called for the player (extension-page.js); [open] is then what to show, if anything.
    public bool Called(string url,out string open) {
        open="";
        var row=Owner(url);
        if(row==null)return false;
        string id=Text(row,"id"),call=url.Substring(Scheme.Length+33);
        if(call=="thru3d-options"){open=Address(id,true);return true;}
        if(!call.StartsWith("thru3d-grant?",StringComparison.Ordinal))return false;
        try {Grant(id,json.Deserialize<Map>(Uri.UnescapeDataString(call.Substring(13))));}
        catch(ArgumentException) {}
        catch(InvalidOperationException) {}
        return true;
    }
    public string Script() {return VRBrowser.Adapter("extension-page.js")+"\n"+VRBrowser.Adapter("extension-store.js").Replace("(store)",store);}
    public string Tell() {
        return "dispatchEvent(new CustomEvent('thru3d',{detail:"+json.Serialize(new{added=list.Select(r=>Text(r,"id")).ToArray(),busy=busy.ToArray()})+"}))";
    }

    void Say(string kind) {Notice=new Map{{"serial",Environment.TickCount&int.MaxValue},{"kind",kind},{"count",0}};}
    void Describe() {
        if(!ordinary){State=new Map{{"ready",true},{"off",true},{"items",new object[0]},{"ask",new Map()}};return;}
        State=!ready?new Map():new Map{{"ready",true},{"ask",asks.Count>0?asks[0].Text:new Map()},{"items",list.OrderBy(r=>Text(r,"name"),StringComparer.CurrentCultureIgnoreCase).Select(r=>new Map{
            {"id",Text(r,"id")},{"name",Text(r,"name")},{"version",Text(r,"version")},{"description",Text(r,"description")},{"enabled",Flag(r,"enabled")},
            {"blocked",""},{"options",Text(r,"options")!=""},{"action",Text(r,"popup")!=""},{"icon",Text(r,"icon")==""?"":Path.Combine(root,Text(r,"icon"))}}).ToArray()}};
    }
    // What another window of the browser changed shows here too.
    public void Look() {
        if(!ready || !ordinary || DateTime.UtcNow<lookAt)return;
        lookAt=DateTime.UtcNow.AddMilliseconds(500);
        if(File.GetLastWriteTimeUtc(ListFile)==stamp)return;
        Load();Describe();Told();
    }
    string ListFile {get {return Path.Combine(root,"list.json");}}
    void Load() {
        try {
            stamp=File.GetLastWriteTimeUtc(ListFile);
            list=File.Exists(ListFile)?((IEnumerable)json.Deserialize<Map>(File.ReadAllText(ListFile))["list"]).OfType<Map>().Where(r=>Crx.IsId(Text(r,"id"))).ToList():new List<Map>();
        }
        catch(IOException) {}
        catch(ArgumentException) {}
        catch(InvalidOperationException) {}
        catch(KeyNotFoundException) {}
    }
    void Save() {
        string fresh=ListFile+".new";
        File.WriteAllText(fresh,json.Serialize(new Map{{"list",list}}));
        if(File.Exists(ListFile))File.Replace(fresh,ListFile,null);
        else File.Move(fresh,ListFile);
        stamp=File.GetLastWriteTimeUtc(ListFile);
        Describe();Told();
    }
    async Task<FileStream> Lock() {
        for(int turn=0;;turn++) {
            try {return new FileStream(Path.Combine(root,"lock"),FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);}
            catch(IOException){if(turn>=150)throw;}
            await Task.Delay(100);
        }
    }
    // A failure of the disk, the page or the package. Anything else is a mistake of ours.
    static bool Expected(Exception e) {
        return e is IOException || e is UnauthorizedAccessException || e is COMException || e is InvalidOperationException || e is ArgumentException ||
            e is InvalidDataException || e is NotSupportedException || e is KeyNotFoundException || e is FormatException || e is System.Security.Cryptography.CryptographicException;
    }

    public async void Start(bool updates) {
        if(!ordinary){Describe();return;}
        try {
            await page().Profile.GetBrowserExtensionsAsync();
            Directory.CreateDirectory(root);
            using(await Lock()) {
                Load();
                await Settle();
                Sweep();
            }
            ready=true;Describe();Told();
            bool quick=store.StartsWith("http:"); // a test's store
            while(updates) {
                await Task.Delay(quick?1000:60000);
                foreach(var row in list.Where(r=>Text(r,"source")=="store" && Due(r)).Select(r=>Text(r,"id")).ToArray())await Update(row);
                await Task.Delay(quick?1000:3600000);
            }
        }
        catch(NotImplementedException) {} // a WebView2 Runtime from before extensions
        catch(Exception e){if(!Expected(e))throw;}
    }
    // The browser forgets an extension when the folder it runs from is not where it was, as after moving the player.
    async Task Settle() {
        var live=(await page().Profile.GetBrowserExtensionsAsync()).ToDictionary(x=>x.Id);
        bool changed=false;
        foreach(var row in list.ToArray()) {
            string id=Text(row,"id"),folder=Path.Combine(root,Text(row,"folder"));
            CoreWebView2BrowserExtension own;
            if(!live.TryGetValue(id,out own)) {
                if(!File.Exists(Path.Combine(folder,"manifest.json"))){list.Remove(row);changed=true;continue;}
                await page().Profile.AddBrowserExtensionAsync(folder);
            }
            await Switch(id,Flag(row,"enabled"));
        }
        foreach(var stray in live.Values.Where(x=>Find(x.Id)==null && Directory.Exists(Path.Combine(root,x.Id))))await stray.RemoveAsync();
        if(changed)Save();
    }
    async Task Switch(string id,bool on) {
        var own=(await page().Profile.GetBrowserExtensionsAsync()).FirstOrDefault(x=>x.Id==id);
        if(own!=null && own.IsEnabled!=on)await own.EnableAsync(on);
    }
    void Sweep() {
        foreach(var folder in Directory.GetDirectories(root)) {
            string name=Path.GetFileName(folder);
            var row=Find(name);
            if(name.StartsWith("new-")?Directory.GetCreationTimeUtc(folder)<DateTime.UtcNow.AddDays(-1):Crx.IsId(name) && row==null)Delete(folder);
            else if(row!=null)Trim(row);
        }
    }
    // Only the copy in use stays, with its picture.
    void Trim(Map row) {
        string own=Path.Combine(root,Text(row,"id"));
        foreach(var old in Directory.GetDirectories(own).Where(f=>Path.GetFileName(f)!=Path.GetFileName(Text(row,"folder"))))Delete(old);
        foreach(var old in Directory.GetFiles(own).Where(f=>Path.GetFileName(f)!=Path.GetFileName(Text(row,"icon"))))
            try {File.Delete(old);}catch(IOException) {}catch(UnauthorizedAccessException) {}
    }
    static void Delete(string folder) {
        try {if(Directory.Exists(folder))Directory.Delete(folder,true);}
        catch(IOException) {} // still in use: the next start tries again
        catch(UnauthorizedAccessException) {}
    }

    public async void Do(string action,Map item) {
        if(!ready || !ordinary)return;
        string id=Text(item,"id");
        try {
            switch(action) {
                case "extension_answer":
                    if(asks.Count==0 || Convert.ToInt32(asks[0].Text["id"])!=Convert.ToInt32(item["ask"]))return;
                    var ask=asks[0];
                    asks.RemoveAt(0);Describe();
                    ask.Answer.TrySetResult(Convert.ToBoolean(item["allow"]));
                    break;
                case "extension_folder":await FromFolder(Text(item,"path"));break;
                case "extension_enable":case "extension_remove":
                    using(await Lock()) {
                        Load();
                        var row=Find(id);
                        if(row==null)return;
                        if(action=="extension_enable") {
                            row["enabled"]=Convert.ToBoolean(item["on"]);
                            await Switch(id,Flag(row,"enabled"));
                        } else {
                            list.Remove(row);
                            foreach(var own in (await page().Profile.GetBrowserExtensionsAsync()).Where(x=>x.Id==id))await own.RemoveAsync();
                            Delete(Path.Combine(root,id));
                        }
                        Save();
                        if(!Flag(row,"enabled") || action=="extension_remove")Moved(id,false);
                    }
                    break;
            }
        } catch(Exception e){if(!Expected(e))throw;Say("extension_failed");}
    }

    Task<bool> Ask(string kind,string name,IEnumerable<string> permissions,IEnumerable<string> sites) {
        if(asks.Count>=MostAsks)return Task.FromResult(false);
        var ask=new Question{Text=new Map{{"id",++asked},{"kind",kind},{"name",name},{"permissions",permissions.Select(p=>Line(p,120)).Distinct().Take(64).ToArray()},
            {"origins",sites.Select(p=>Line(p,120)).Distinct().Take(64).ToArray()},{"data",new object[0]}}};
        asks.Add(ask);Describe();
        return ask.Answer.Task;
    }

    async Task<byte[]> Fetch(string url,int limit) {
        ServicePointManager.SecurityProtocol|=(SecurityProtocolType)3072; // TLS 1.2, which .NET 4 leaves off
        var request=(HttpWebRequest)WebRequest.Create(url);
        if(proxy!=null)request.Proxy=proxy;
        request.AutomaticDecompression=DecompressionMethods.GZip|DecompressionMethods.Deflate;
        try {
            using(var response=await Within(request.GetResponseAsync(),30000))
            using(var from=response.GetResponseStream()) {
                var whole=new MemoryStream();
                var block=new byte[81920];
                for(int got;(got=await Within(from.ReadAsync(block,0,block.Length),30000))>0;) {
                    if(whole.Length+got>limit)throw new InvalidDataException("Too large");
                    whole.Write(block,0,got);
                }
                if(response.ContentLength>=0 && string.IsNullOrEmpty(response.Headers["Content-Encoding"]) && whole.Length!=response.ContentLength || whole.Length==0)throw new WebException("Incomplete");
                return whole.ToArray();
            }
        } finally {request.Abort();}
    }
    static async Task<T> Within<T>(Task<T> work,int limit) {
        if(await Task.WhenAny(work,Task.Delay(limit))==work)return await work;
        var late=work.ContinueWith(t=>t.Exception,TaskContinuationOptions.OnlyOnFaulted);
        throw new WebException("Timeout");
    }
    // Fetches and checks the store's package, unpacked in a folder of its own.
    async Task<string> Package(string id) {
        var file=await Fetch(packages+"/extensionwebstorebase/v1/crx?response=redirect&prod=chromiumcrx&prodchannel=&x=id%3D"+id+"%26installsource%3Dondemand%26uc",PackageLimit);
        string folder=Fresh();
        return await Task.Run(()=>{
            try {
                int archive;
                var key=Crx.Verify(file,id,out archive);
                Crx.Unpack(file,archive,folder);
                Adapt(folder,Convert.ToBase64String(key));
                return folder;
            } catch {Delete(folder);throw;}
        });
    }
    string Fresh() {
        string folder=Path.Combine(root,"new-"+Guid.NewGuid().ToString("N").Substring(0,12));
        Directory.CreateDirectory(folder);
        return folder;
    }
    static bool Damaged(Exception e) {return e is InvalidDataException || e is ArgumentException || e is NotSupportedException || e is System.Security.Cryptography.CryptographicException;}

    // The store's button. The package comes first: what it may do is written in it.
    public async void FromStore(string id) {
        if(!ready || Find(id)!=null || !busy.Add(id))return;
        Told();
        string fresh=null;
        try {
            fresh=await Package(id);
            await Install(fresh,id,"store","");
        }
        catch(WebException){Say("extension_network");}
        catch(Exception e){if(!Expected(e))throw;Say(Damaged(e)?"extension_damaged":"extension_failed");}
        finally {
            if(fresh!=null)Delete(fresh);
            busy.Remove(id);Told();
        }
    }
    // An unpacked extension of the user's, which stays as it is: the browser runs a copy.
    async Task FromFolder(string from) {
        string fresh=null;
        try {
            if(!Path.IsPathRooted(from) || !File.Exists(Path.Combine(from,"manifest.json")))throw new FileNotFoundException();
            fresh=Fresh();
            string id=await Task.Run(()=>{
                Copy(from,fresh);
                // Without a key of its own it is known by where it came from, so adding it again replaces it.
                string key=Regex.Replace(Regex.Replace(Text(Manifest(fresh),"key"),"-----[^-]+-----",""),@"\s","");
                if(key=="")key=Convert.ToBase64String(Encoding.UTF8.GetBytes("thru3d-folder:"+Path.GetFullPath(from).TrimEnd('\\').ToLowerInvariant()));
                Adapt(fresh,key);
                return Crx.Id(Convert.FromBase64String(key));
            });
            await Install(fresh,id,"folder",from);
        }
        catch(Exception e){if(!Expected(e))throw;Say(Damaged(e) || e is InvalidOperationException && !(e is ObjectDisposedException)?"extension_damaged":"extension_failed");}
        finally {if(fresh!=null)Delete(fresh);}
    }
    static void Copy(string from,string to) {
        long left=Crx.MostBytes;int files=0;
        var next=new Queue<string>();
        next.Enqueue("");
        while(next.Count>0) {
            string part=next.Dequeue();
            Directory.CreateDirectory(Path.Combine(to,part));
            foreach(var entry in new DirectoryInfo(Path.Combine(from,part)).GetFileSystemInfos()) {
                string name=Path.Combine(part,entry.Name);
                if((entry.Attributes&FileAttributes.ReparsePoint)!=0 || entry.Name==".git" || !Crx.Kept(name.Replace('\\','/')))continue;
                var file=entry as FileInfo;
                if(file==null){next.Enqueue(name);continue;}
                if(++files>Crx.MostFiles || (left-=file.Length)<0)throw new InvalidDataException("Too large");
                file.CopyTo(Path.Combine(to,name));
                File.SetAttributes(Path.Combine(to,name),FileAttributes.Normal);
            }
        }
    }

    // A manifest may hold comments, which this reader does not know.
    static Map Manifest(string folder) {
        string text=File.ReadAllText(Path.Combine(folder,"manifest.json"));
        text=Regex.Replace(text,@"(""(?:\\.|[^""\\])*"")|//[^\r\n]*|/\*[\s\S]*?\*/",m=>m.Groups[1].Value);
        var made=json.Deserialize<Map>(text);
        if(made==null)throw new InvalidDataException("Manifest");
        return made;
    }
    static void Write(string folder,Map manifest) {File.WriteAllText(Path.Combine(folder,"manifest.json"),json.Serialize(manifest));}
    // Makes a package fit this browser: its number stays its own, its background knows the page in view
    // (extension-page.js), and its settings open in the player, never in a window on the desk.
    static void Adapt(string folder,string key) {
        var manifest=Manifest(folder);
        manifest["key"]=key;
        manifest.Remove("update_url");
        string options=Text(Part(manifest,"options_ui"),"page");
        if(options=="")options=Text(manifest,"options_page");
        manifest.Remove("options_ui");manifest.Remove("options_page");
        if(options!="")manifest["thru3d_options"]=options;
        var background=Part(manifest,"background");
        string script=VRBrowser.Adapter("extension-page.js"),worker=Text(background,"service_worker").TrimStart('/','.').Replace('\\','/'),host=Text(background,"page").TrimStart('/');
        if(worker!="") {
            // Beside the original, so that what it loads by relative names is still found.
            int cut=worker.LastIndexOf('/')+1;
            string near=worker.Substring(0,cut),name=json.Serialize("./"+worker.Substring(cut));
            File.WriteAllText(Inside(folder,near+"thru3d-page.js"),script);
            File.WriteAllText(Inside(folder,near+"thru3d-worker.js"),Text(background,"type")=="module"?"import './thru3d-page.js';\nimport "+name+";\n":"importScripts('./thru3d-page.js');\nimportScripts("+name+");\n");
            background["service_worker"]=near+"thru3d-worker.js";
        } else if(host!="") {
            string file=Inside(folder,host.Split('?','#')[0]),html=File.ReadAllText(file);
            int at=html.IndexOf("<script",StringComparison.OrdinalIgnoreCase);
            File.WriteAllText(Path.Combine(folder,"thru3d-page.js"),script);
            File.WriteAllText(file,html.Insert(at<0?html.Length:at,"<script src=\"/thru3d-page.js\"></script>"));
        } else if(Texts(background,"scripts").Count>0) {
            File.WriteAllText(Path.Combine(folder,"thru3d-page.js"),script);
            background["scripts"]=new[]{"thru3d-page.js"}.Concat(Texts(background,"scripts")).ToArray();
        }
        Write(folder,manifest);
    }
    static string Inside(string folder,string name) {
        string whole=Path.GetFullPath(folder)+"\\",path=Path.GetFullPath(whole+name.Replace('/','\\'));
        if(!path.StartsWith(whole,StringComparison.OrdinalIgnoreCase) || !Directory.Exists(Path.GetDirectoryName(path)))throw new InvalidDataException("File name");
        return path;
    }
    bool Usable(Map manifest) {
        string form=Text(manifest,"manifest_version");
        return (form=="2" || form=="3") && !manifest.ContainsKey("theme") && !manifest.ContainsKey("app") && Newer(Text(manifest,"minimum_chrome_version"),version())<=0;
    }
    static int Newer(string a,string b) {
        Func<string,int[]> parts=text=>text.Split('.').Select(p=>{int n;Int32.TryParse(p,out n);return n;}).Concat(new int[4]).Take(4).ToArray();
        int[] x=parts(a),y=parts(b);
        for(int i=0;i<4;i++)if(x[i]!=y[i])return x[i].CompareTo(y[i]);
        return 0;
    }
    static List<string> Permissions(Map m) {return Texts(m,"permissions").Where(p=>!Site(p)).Distinct().ToList();}
    static List<string> Sites(Map m) {
        var scripts=m.ContainsKey("content_scripts")?m["content_scripts"] as IEnumerable:null;
        return Texts(m,"permissions").Where(Site).Concat(Texts(m,"host_permissions"))
            .Concat(scripts==null?new string[0]:scripts.OfType<Map>().SelectMany(s=>Texts(s,"matches"))).Distinct().ToList();
    }
    static bool AllSites(IEnumerable<string> sites) {return sites.Any(s=>s==Everywhere || s.StartsWith("*://*/") || s.StartsWith("https://*/"));}
    // __MSG_name__ in the language of Windows, which the browser speaks too.
    static string Localized(string folder,Map manifest,string field) {
        string text=Text(manifest,field);
        var match=Regex.Match(text,"^__MSG_(\\w+)__$");
        if(!match.Success)return text;
        var spoken=CultureInfo.CurrentUICulture.Name;
        if(spoken.StartsWith("zh"))spoken=Regex.IsMatch(spoken,"TW|HK|MO|Hant")?"zh_TW":"zh_CN";
        foreach(var language in new[]{spoken.Replace('-','_'),CultureInfo.CurrentUICulture.TwoLetterISOLanguageName,Text(manifest,"default_locale"),"en"}) {
            string file=Path.Combine(folder,"_locales",language,"messages.json");
            if(language=="" || language.IndexOfAny(Path.GetInvalidFileNameChars())>=0 || !File.Exists(file))continue;
            try {
                var said=json.Deserialize<Map>(File.ReadAllText(file)).FirstOrDefault(p=>p.Key.Equals(match.Groups[1].Value,StringComparison.OrdinalIgnoreCase)).Value as Map;
                if(Text(said,"message")!="")return Text(said,"message");
            }
            catch(ArgumentException) {}
            catch(InvalidOperationException) {}
        }
        return "";
    }

    // [fresh] is ready to run; it is asked about, moved into place and started.
    async Task Install(string fresh,string id,string source,string from) {
        var manifest=Manifest(fresh);
        if(!Usable(manifest)){Say("extension_incompatible");return;}
        var row=new Map{{"id",id},{"source",source},{"from",from},{"enabled",true},{"checked",Now()}};
        Fill(row,fresh,manifest);
        if(!await Ask("install",Text(row,"name"),Permissions(manifest),Sites(manifest)))return;
        await Place(row,fresh);
        Say("extension_added");
    }
    static void Fill(Map row,string folder,Map manifest) {
        string name=Line(Localized(folder,manifest,"name"),80);
        row["name"]=name==""?Text(row,"id"):name;
        row["description"]=Line(Localized(folder,manifest,"description"),160);
        row["version"]=Line(Text(manifest,"version"),40);
        row["options"]=Text(manifest,"thru3d_options");
        row["popup"]=Text(Part(manifest,"action")??Part(manifest,"browser_action")??Part(manifest,"page_action"),"default_popup");
        row["permissions"]=Permissions(manifest);
        row["sites"]=Sites(manifest);
    }
    async Task Place(Map row,string fresh) {
        string id=Text(row,"id"),own=Path.Combine(root,id);
        using(await Lock()) {
            Load();
            var before=Find(id);
            Directory.CreateDirectory(own);
            int number=1;
            while(Directory.Exists(Path.Combine(own,number.ToString())) || File.Exists(Path.Combine(own,number+".t3di")))number++;
            string folder=Path.Combine(own,number.ToString());
            row["icon"]=Icon(fresh,Path.Combine(own,number+".t3di"))?id+"\\"+number+".t3di":"";
            // A virus scanner may still be reading the new files.
            for(int turn=0;;turn++) {
                try {Directory.Move(fresh,folder);break;}
                catch(IOException){if(turn>=25)throw;}
                catch(UnauthorizedAccessException){if(turn>=25)throw;}
                await Task.Delay(200);
            }
            row["folder"]=id+"\\"+number;
            try {
                var added=await page().Profile.AddBrowserExtensionAsync(folder);
                if(added.Id!=id){await added.RemoveAsync();throw new InvalidDataException("Another extension");}
                await Switch(id,Flag(row,"enabled"));
            } catch {
                Delete(folder);
                if(before==null)Delete(own);
                throw;
            }
            if(before!=null)list.Remove(before);
            list.Add(row);
            Save();Trim(row);
            if(before!=null)Moved(id,Flag(row,"enabled"));
        }
    }
    // The player's own picture format (raw_image.gd): a 16-byte header, then rows of RGBA.
    static bool Icon(string folder,string to) {
        const int Side=96;
        var icons=Part(Manifest(folder),"icons");
        if(icons==null)return false;
        Func<string,int> size=text=>{int n;return Int32.TryParse(text,out n)?n:0;};
        foreach(var name in icons.OrderBy(p=>size(p.Key)>=Side?0:1).ThenBy(p=>Math.Abs(size(p.Key)-Side)).Select(p=>Convert.ToString(p.Value))) {
            try {
                using(var from=new Bitmap(Inside(folder,name.TrimStart('/'))))
                using(var made=new Bitmap(Math.Min(Side,from.Width),Math.Min(Side,from.Height),System.Drawing.Imaging.PixelFormat.Format32bppArgb)) {
                    using(var brush=Graphics.FromImage(made)) {
                        brush.InterpolationMode=System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                        brush.PixelOffsetMode=System.Drawing.Drawing2D.PixelOffsetMode.HighQuality;
                        brush.DrawImage(from,0,0,made.Width,made.Height);
                    }
                    using(var writer=new BinaryWriter(new FileStream(to,FileMode.Create,FileAccess.Write))) {
                        writer.Write(Encoding.ASCII.GetBytes("T3DI"));writer.Write(made.Width);writer.Write(made.Height);writer.Write(2);
                        for(int y=0;y<made.Height;y++)for(int x=0;x<made.Width;x++) {
                            var dot=made.GetPixel(x,y);
                            writer.Write(new[]{dot.R,dot.G,dot.B,dot.A});
                        }
                    }
                }
                return true;
            }
            catch(ArgumentException) {} // no picture that Windows knows, such as SVG or WebP
            catch(IOException) {}
            catch(InvalidDataException) {}
            catch(ExternalException) {}
        }
        return false;
    }

    // An extension asks for one of its optional permissions. The browser would ask in a window of its own on the desk.
    async void Grant(string id,Map want) {
        string fresh=null;
        try {
            var row=Find(id);
            if(row==null || want==null || !busy.Add(id))return;
            try {
                string folder=Path.Combine(root,Text(row,"folder"));
                var manifest=Manifest(folder);
                var optional=Texts(manifest,"optional_permissions");
                bool sites=Texts(manifest,"optional_host_permissions").Concat(optional).Any(Site);
                var permissions=Texts(want,"permissions").Where(p=>optional.Contains(p) && !Permissions(manifest).Contains(p)).ToList();
                var origins=sites?Texts(want,"origins").Where(o=>Site(o) && !Sites(manifest).Contains(o)).ToList():new List<string>();
                if(permissions.Count+origins.Count==0 || !await Ask("optional",Text(row,"name"),permissions,origins))return;
                row=Find(id);
                if(row==null || Path.Combine(root,Text(row,"folder"))!=folder)return;
                fresh=Fresh();
                await Task.Run(()=>Copy(folder,fresh));
                row=new Map(row);
                row["granted"]=Texts(row,"granted").Concat(permissions).Concat(origins).Distinct().ToList();
                Permit(row,fresh);
                await Place(row,fresh);
            } finally {busy.Remove(id);}
        }
        catch(Exception e){if(!Expected(e))throw;Say("extension_failed");}
        finally {if(fresh!=null)Delete(fresh);}
    }
    // What the user allowed later is allowed from the start in this copy, as far as this version still asks for it.
    static void Permit(Map row,string folder) {
        var manifest=Manifest(folder);
        var optional=Texts(manifest,"optional_permissions");
        bool sites=Texts(manifest,"optional_host_permissions").Concat(optional).Any(Site);
        var granted=Texts(row,"granted").Where(g=>Site(g)?sites:optional.Contains(g)).ToList();
        string hosts=Text(manifest,"manifest_version")=="3"?"host_permissions":"permissions";
        manifest["permissions"]=Texts(manifest,"permissions").Concat(granted.Where(g=>!Site(g))).Distinct().ToArray();
        manifest[hosts]=Texts(manifest,hosts).Concat(granted.Where(Site)).Distinct().ToArray();
        manifest["optional_permissions"]=optional.Except(granted).ToArray();
        Write(folder,manifest);
        Fill(row,folder,manifest);
    }

    static double Now() {return Math.Floor((DateTime.UtcNow-Epoch).TotalSeconds);}
    // A clock set back must not postpone updates for good.
    static bool Due(Map row) {
        double last;Double.TryParse(Text(row,"checked"),NumberStyles.Float,CultureInfo.InvariantCulture,out last);
        return last<=0 || Now()<last || Now()-last>=86400;
    }
    async Task Update(string id) {
        string fresh=null;
        if(!busy.Add(id))return;
        try {
            var said=json.Deserialize<Map>(Encoding.UTF8.GetString(await Fetch(store+"/addons/getproductdetailsbycrxid/"+id,8*1024*1024)));
            var row=Find(id);
            if(row==null)return;
            if(Newer(Text(said,"version"),Text(row,"version"))>0) {
                fresh=await Package(id);
                var manifest=Manifest(fresh);
                if(Usable(manifest) && Newer(Text(manifest,"version"),Text(row,"version"))>0) {
                    var permissions=Permissions(manifest).Except(Texts(row,"permissions")).ToList();
                    var sites=AllSites(Texts(row,"sites"))?new List<string>():Sites(manifest).Except(Texts(row,"sites")).ToList();
                    bool wanted=permissions.Count+sites.Count==0 || await Ask("update",Text(row,"name"),permissions,sites);
                    row=Find(id);
                    if(row==null)return;
                    if(wanted) {
                        row=new Map(row);
                        Permit(row,fresh);
                        row["checked"]=Now();
                        await Place(row,fresh);
                        return;
                    }
                }
            }
            using(await Lock()) {
                Load();row=Find(id);
                if(row!=null){row["checked"]=Now();Save();}
            }
        }
        catch(WebException) {} // asked again in an hour
        catch(Exception e){if(!Expected(e))throw;}
        finally {
            if(fresh!=null)Delete(fresh);
            busy.Remove(id);
        }
    }
}
