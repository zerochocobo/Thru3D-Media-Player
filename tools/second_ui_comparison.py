"""Build an offline comparison of actual render_second_ui frames, without resampling."""
from base64 import b64encode
import json
from pathlib import Path

OUTPUT = Path(__file__).resolve().parents[1] / "build" / "second_ui"
PAIRS = {
    "home": "首页", "files": "本地文件", "folder": "目录与重试", "long-path": "长路径",
    "video": "视频播放", "video-output": "画质模式开启", "video-hover": "指向进度条", "video-off": "画质模式关闭", "video-chapter": "章节与视频输出", "photo": "照片",
    "photo-layout": "照片布局", "compact": "紧凑媒体库", "expanded": "展开媒体库",
    "puzzle": "拼图", "puzzle-delete": "删除确认",
}
PALETTES = {"defaults": "各自默认色", "ocean": "同色 · 海洋", "custom": "同色 · 自定义"}
DETAILS = {"more": "更多", "editor": "编辑播放栏", "all-actions": "全部动作", "recording": "录制中",
           "settings": "播放设置", "screen": "屏幕设置", "layout": "界面布局",
           "before-recent": "选择弹幕前", "danmaku": "弹幕设置", "music-danmaku": "收起弹幕后", "music-hover": "音乐快控"}


def png(key: str) -> str:
    data = (OUTPUT / (key + ".png")).read_bytes()
    return "data:image/png;base64," + b64encode(data).decode("ascii")


def build() -> None:
    pairs = {
        title: {
            label: [png(f"{palette}-{layout}-{key}") for layout in ("classic", "modern")]
            for palette, label in PALETTES.items()
            if palette == "defaults" or key in ("home", "files", "video")
        }
        for key, title in PAIRS.items()
    }
    details = {title: png("defaults-" + key) for key, title in DETAILS.items()}
    data = json.dumps([pairs, details], ensure_ascii=False)
    report = OUTPUT / "compare.html"
    report.write_text(TEMPLATE.replace("__FRAMES__", data), encoding="utf-8")
    print(report)
    # Optional snapshots from a previous run. Keep comparison labels distinct
    # from the regular Classic / Modern pairs and skip unavailable pages.
    revisions = {}
    for key in ("video", "home", "files", "photo", "compact", "expanded"):
        revisions[PAIRS[key]] = {
            label: [png("first-trial/" + frame), png(frame)]
            for palette, label in PALETTES.items()
            if (OUTPUT / "first-trial" / ((frame := f"{palette}-modern-{key}") + ".png")).is_file()
        }
    for key, title in DETAILS.items():
        if (OUTPUT / "first-trial" / ("defaults-" + key + ".png")).is_file():
            revisions[title] = {"珍珠白": [png("first-trial/defaults-" + key), png("defaults-" + key)]}
    revisions = {name: pair for name, pair in revisions.items() if pair}
    if revisions:
        extra = {text: frame for text, frame in details.items() if text not in revisions}
        data = json.dumps([revisions, extra], ensure_ascii=False)
        template = TEMPLATE.replace("经典版", "上一版").replace("现代版", "本次改版")
        report = OUTPUT / "changes.html"
        report.write_text(template.replace("__FRAMES__", data), encoding="utf-8")
        print(report)


TEMPLATE = """<!doctype html>
<html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Thru3D · 界面对比</title>
<style>
*{box-sizing:border-box}body{color:#e9ecf4;background:#11151c;font:15px/1.6 system-ui,sans-serif;margin:0 auto;padding:24px 3%;max-width:2300px}
header,nav{display:flex;align-items:center;gap:8px;flex-wrap:wrap}header{margin-bottom:18px}h1{font-size:23px;margin:0 auto 0 0}
button,select{font:inherit;border:1px solid #384150;color:#dbe5f6;background:#1a202a;border-radius:9px;padding:7px 15px;cursor:pointer}
button:hover,select:hover{background:#293444}button[aria-pressed=true]{background:#d8e8ff;color:#112845}
section{display:flex;gap:14px;justify-content:center;margin:18px 0}figure{min-width:0;margin:0;flex:1;text-align:center}
img{width:100%;height:auto;display:block;border-radius:12px}figcaption{margin-bottom:7px;color:#cad6e6}
section.single img{max-height:74vh;object-fit:contain}p{margin:18px 0 6px;color:#a0b2cc}
@media (max-width:780px){section{flex-direction:column}button,select{font-size:14px;padding:5px 10px}}
</style>
<header><h1>Thru3D · 界面对比</h1>
<select aria-label="配色" id="palette"></select>
<select aria-label="查看方式" id="mode"><option>并排对比</option><option>经典版</option><option>现代版</option></select>
</header>
<nav id="pages" aria-label="页面"></nav>
<section id="frames" aria-live="polite"></section>
<p>现代版 · 其他界面</p><nav id="detail" aria-label="现代版细节"></nav>
<p>Godot 桌面实绘 · 相同示例数据与拍摄位置</p>
<script>
const [pairs, details] = __FRAMES__;
const el = key => document.getElementById(key);
const palette = el("palette"), mode = el("mode"), frames = el("frames");
let current = Object.keys(pairs)[0];
function show(page){
  current = page;
  const options = Object.keys(pairs[page] || {});
  const previous = palette.value;
  palette.replaceChildren(...options.map(key => new Option(key,key)));
  if(options.includes(previous)) palette.value = previous;
  palette.hidden = options.length < 2;
  mode.hidden = !pairs[page];
  document.querySelectorAll("button").forEach(b => b.setAttribute("aria-pressed",b.textContent === page));
  render();
}
function render(){
  const list = pairs[current]?.[palette.value] || [details[current]];
  frames.replaceChildren();
  list.forEach((src,index) => {
    if(list.length > 1 && mode.selectedIndex && mode.selectedIndex !== index + 1) return;
    const figure = document.createElement("figure"), caption = document.createElement("figcaption"), img = new Image();
    caption.textContent = list.length === 1 ? current : ["经典版","现代版"][index];
    img.src = src; img.alt = current + " " + caption.textContent;
    figure.append(caption,img); frames.append(figure);
  });
  frames.classList.toggle("single", frames.childElementCount === 1);
}
for (const [id,group] of [["pages",pairs],["detail",details]]) {
  for(const page of Object.keys(group)) {
    const b = document.createElement("button"); b.textContent = page;
    b.onclick = () => show(page); el(id).append(b);
  }
}
palette.onchange = mode.onchange = render;
show(current);
</script></html>"""


if __name__ == "__main__":
    build()
