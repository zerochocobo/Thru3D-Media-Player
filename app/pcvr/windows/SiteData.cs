using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using Microsoft.Web.WebView2.Core;
using Map=System.Collections.Generic.Dictionary<string,object>;

// The websites that keep cookies or files in this browser, for the panel's website data page:
// names and counts only. Clearing one signs out of it; the player's own bookmarks, saved
// passwords and drives are kept elsewhere and stay.
sealed class SiteData {
    const int Listed=300, Asked=400;
    // Cookies go one by one: they belong to a domain, not to an origin.
    const string Kinds="file_systems,indexeddb,local_storage,websql,service_workers,cache_storage,shared_storage,storage_buckets";
    static readonly Regex Stored=new Regex(@"^(https?)_([^_]+)_(\d{1,5})\.indexeddb\.(leveldb|blob)$");
    readonly Func<Task<CoreWebView2>> page;
    readonly bool ordinary;
    int serial;
    Map state;
    // For the panel: shown once for each number.
    public Map Notice=new Map();
    public SiteData(Func<Task<CoreWebView2>> page,bool privateSession) {this.page=page;ordinary=!privateSession;}
    public Map State {get {return state??new Map();}}

    [ComImport,Guid("A39EE748-6A27-4817-A6F2-13914BEF5890"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IUriText {[PreserveSig]int GetPropertyBSTR(int id,[MarshalAs(UnmanagedType.BStr)]out string value,uint flags);}
    [DllImport("urlmon.dll",CharSet=CharSet.Unicode)]
    static extern int CreateUri(string uri,uint flags,IntPtr reserved,out IUriText made);

    // The site a host belongs to by Windows' own list of public suffixes. An address or a bare name is its own site.
    public static string Site(string host) {
        host=host.Trim('.').ToLowerInvariant();
        IUriText uri;string name;
        const int Domain=3;
        if(CreateUri("https://"+host+"/",0,IntPtr.Zero,out uri)!=0)return host;
        try {if(uri.GetPropertyBSTR(Domain,out name,0)!=0 || string.IsNullOrEmpty(name))return host;}
        finally {Marshal.ReleaseComObject(uri);}
        var parts=host.Split('.');
        return string.Join(".",parts.Skip(Math.Max(0,parts.Length-name.Split('.').Length)));
    }
    static string Host(string origin) {
        Uri uri;
        return Uri.TryCreate(origin,UriKind.Absolute,out uri)?uri.Host.ToLowerInvariant():"";
    }

    void Set(string name,List<Map> sites=null) {
        var kept=sites??(state==null?new List<Map>():(List<Map>)state["sites"]);
        state=new Map{{"state",name},{"sites",kept.Take(Listed).ToList()},{"total",sites!=null?sites.Count:state==null?0:state["total"]}};
    }
    // The origins that may hold something: pages of the history, hosts of cookies, folders of the profile.
    async Task<List<string>> Origins(CoreWebView2 web,IEnumerable<string> visited,IEnumerable<string> hosts) {
        var found=visited.ToList();
        foreach(var host in hosts){found.Add("https://"+host);found.Add("http://"+host);}
        if(ordinary) {
            string folder=Path.Combine(web.Profile.ProfilePath,"IndexedDB");
            var names=await Task.Run(()=>{
                try {return Directory.GetDirectories(folder).Select(Path.GetFileName).ToArray();}
                catch(IOException){return new string[0];}
                catch(UnauthorizedAccessException){return new string[0];}
            });
            foreach(var name in names) {
                var match=Stored.Match(name);
                if(match.Success)found.Insert(0,match.Groups[1].Value+"://"+match.Groups[2].Value+(match.Groups[3].Value=="0"?"":":"+match.Groups[3].Value));
            }
        }
        return found.Where(o=>Host(o)!="").Distinct().ToList();
    }
    static async Task<List<CoreWebView2Cookie>> Cookies(CoreWebView2 web) {return await web.CookieManager.GetCookiesAsync("");}

    public async Task Show(bool open,IEnumerable<string> visited) {
        int turn=++serial;
        if(!open){state=null;return;}
        Set("loading");
        try {
            var web=await page();
            var json=new JavaScriptSerializer();
            var cookies=new Dictionary<string,int>();
            var hosts=new HashSet<string>();
            foreach(var cookie in await Cookies(web)) {
                string host=cookie.Domain.TrimStart('.').ToLowerInvariant();
                if(host=="")continue;
                int known;hosts.Add(host);
                string site=Site(host);
                cookies.TryGetValue(site,out known);cookies[site]=known+1;
            }
            var bytes=new Dictionary<string,double>();
            var recent=visited.Select(Host).Where(h=>h!="").Select(Site).Distinct().ToList();
            foreach(var origin in (await Origins(web,visited,hosts)).Take(Asked)) {
                if(turn!=serial)return;
                double used=0,known;
                try {
                    var said=json.Deserialize<Map>(await web.CallDevToolsProtocolMethodAsync("Storage.getUsageAndQuota",json.Serialize(new{origin=origin})));
                    if(said.ContainsKey("usage"))used=Convert.ToDouble(said["usage"]);
                }catch(Exception e){if(!Page(e))throw;}
                if(used<=0)continue;
                string site=Site(Host(origin));
                bytes.TryGetValue(site,out known);bytes[site]=known+used;
            }
            if(turn!=serial)return;
            Set("ready",cookies.Keys.Union(bytes.Keys).OrderBy(s=>{int at=recent.IndexOf(s);return at<0?int.MaxValue:at;}).ThenBy(s=>s,StringComparer.Ordinal)
                .Select(s=>new Map{{"site",s},{"cookies",cookies.ContainsKey(s)?cookies[s]:0},{"bytes",bytes.ContainsKey(s)?bytes[s]:0}}).ToList());
        }catch(Exception e) {
            if(!Page(e))throw;
            if(turn==serial)Set("failed");
        }
    }
    // What a page that is closing or has crashed answers with. Anything else is a mistake of ours.
    static bool Page(Exception e) {return e is COMException || e is InvalidOperationException || e is ArgumentException;}

    // Every site when none is named. True when it is gone.
    public async Task<bool> Clear(string site,IEnumerable<string> visited) {
        int turn=++serial;
        bool shown=state!=null,done=false;
        if(shown)Set("clearing");
        try {
            var web=await page();
            if(site==null)await web.Profile.ClearBrowsingDataAsync(CoreWebView2BrowsingDataKinds.AllSite|CoreWebView2BrowsingDataKinds.DiskCache);
            else {
                var json=new JavaScriptSerializer();
                var own=(await Cookies(web)).Where(c=>Site(c.Domain)==site).ToList();
                var origins=await Origins(web,visited,own.Select(c=>c.Domain.TrimStart('.').ToLowerInvariant()).Concat(new[]{site,"www."+site}).Distinct());
                foreach(var cookie in own)web.CookieManager.DeleteCookie(cookie);
                await Task.WhenAll(origins.Where(o=>Site(Host(o))==site).Select(o=>
                    web.CallDevToolsProtocolMethodAsync("Storage.clearDataForOrigin",json.Serialize(new{origin=o,storageTypes=Kinds}))).ToArray());
            }
            done=true;
        }catch(Exception e) {
            if(!Page(e))throw;
            Notice=new Map{{"serial",Environment.TickCount&int.MaxValue},{"kind","site_data_failed"},{"count",0}};
        }
        if(shown && turn==serial)await Show(true,visited);
        return done;
    }
}
