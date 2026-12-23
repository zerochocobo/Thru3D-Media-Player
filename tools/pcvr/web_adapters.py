"""Bundle the shared site adapters for WebView2. Originals are read, never edited."""
from pathlib import Path
import json
import re

from isolation import ROOT, safe

SHARED = ROOT / "android/web-browser/src/main/assets/web-browser"
SOURCE = ROOT / "app/pcvr/web"
SCOPE = ROOT / "android/web-browser/src/main/java/org/vrpassthroughplayer/plugin/WebVideoSessionScope.kt"
# WebView2 already is a desktop browser with a fast text raster, and nothing here exports its cookie jar.
SKIP = {"desktop-video.js", "background.js", "danmaku.js"}


# A vertical page also loads its neighbours: four playlists are not enough to keep the one on screen.
# TikTok makes the playing element itself transparent in Chromium and shows its picture another way.
# Niconico offers one picture with two sounds. Once the page has loaded both, take the better one, listed first.
CHANGES = {"niconico.js": [("if(unique.length!==1)return null;", "if(!unique.length||unique.some(t=>t.video!==unique[0].video))return null;")],
           "tiktok.js": [("s.visibility==='hidden'||s.opacity==='0'))return false;",
                          "s.visibility==='hidden'||s.opacity==='0'&&(n!==video||location.hostname!=='www.tiktok.com')))return false;")],
           "migu-response.js": [("started:entry.started},8);", "started:entry.started},24);"),
                                ("digest,observed},4);", "digest,observed},24);")]}


def adapt(name, text):
    for before, after in CHANGES.get(name, ()):
        if text.count(before) != 1:
            raise ValueError("Review the change to " + name)
        text = text.replace(before, after)
    # Page objects are not wrapped in the page's own world.
    text = re.sub(r"\?\.wrappedJSObject(?=\?\.)|\??\.wrappedJSObject\b", "", text)
    for gecko in ("wrappedJSObject", "cloneInto", "moz-extension"):
        if gecko in text:
            raise ValueError("Review Gecko-only code in " + name + ": " + gecko)
    return "\n// " + name + "\n" + text + "\n;"


def bundle(kind):
    manifest = json.loads(safe(SHARED / "manifest.json").read_text(encoding="utf8"))
    names = manifest["background"]["scripts"] if kind == "background" else manifest["content_scripts"][0]["js"]
    if len(set(names)) != len(names) or not SKIP & set(names):
        raise ValueError("Review the shared extension manifest")
    return "".join(adapt(n, safe(SHARED / n).read_text(encoding="utf8")) for n in names if n not in SKIP)


def background():
    host = safe(SOURCE / "background.js").read_text(encoding="utf8")
    return ("(() => {\n" + host + """
const link = Thru3DHost(m => chrome.webview.postMessage(m));
const browser = link.browser;
""" + bundle("background") + """
chrome.webview.addEventListener('message', e => link.receive(e.data));
chrome.webview.postMessage({ready:true});
})();""")


def content():
    link = safe(SOURCE / "content.js").read_text(encoding="utf8")
    return "(() => {\n" + link + """
if (!Thru3DLink) return;
const browser = Thru3DLink, exportFunction = f => f, XPCNativeWrapper = v => v;
const start = () => {
""" + bundle("content") + """
};
// Gecko's document_start: the root element is there and none of the page's scripts has run.
if (document.documentElement) start();
else new MutationObserver((_, seen) => {
  if (document.documentElement) { seen.disconnect(); start(); }
}).observe(document, {childList:true});
})();"""


def scope():
    """The sign-in domains the headset pairs per site, for the browser host."""
    text = safe(SCOPE).read_text(encoding="utf8")
    block = text[text.index("val groups"):text.index("fun domains(")]
    groups = [re.findall(r'"([a-z0-9.-]+)"', g) for g in re.findall(r"listOf\(([^()]*)\)", block)]
    if len(groups) < 20 or not all(groups) or sum(map(len, groups)) != block.count('"') // 2:
        raise ValueError("Review the shared session scope")
    return json.dumps(groups)


def inputs():
    return [Path(__file__), SCOPE, *sorted(SOURCE.glob("*.js")), *sorted(SHARED.glob("*.js")), SHARED / "manifest.json"]


def write(folder):
    paths = []
    for name, text in (("web-background.js", background()), ("web-content.js", content()), ("web-scope.json", scope())):
        paths.append(folder / name)
        paths[-1].write_text(text, encoding="utf8", newline="\n")
    return paths
