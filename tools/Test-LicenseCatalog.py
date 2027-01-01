"""Check About notice reachability, reader limits, provenance and source export coverage."""
import hashlib
import json
import re
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]


def main():
    catalog = json.loads((ROOT / 'app/godot/i18n/licenses.json').read_text(encoding='utf-8'))
    import subprocess
    public_files = set(subprocess.check_output(['git', 'ls-files'], cwd=ROOT, text=True).splitlines())
    entries, assets = {}, set()
    for entry in catalog:
        assert entry['id'] not in entries, f'Duplicate license ID: {entry["id"]}'
        entries[entry['id']] = entry
        assert entry['name'] and entry['license']
        assert entry['assets'] or entry['id'] in ('godot', 'godot-third-party')
        for asset in entry['assets']:
            path = PurePosixPath(asset)
            assert not path.is_absolute() and '..' not in path.parts and ':' not in asset and '\\' not in asset, asset
            source = ROOT / 'third_party' / asset
            data = source.read_bytes()
            assert 0 < len(data) <= 256 * 1024, f'Outside Android reader limit: {asset}'
            assert data.decode('utf-8').strip(), f'Empty notice: {asset}'
            public_asset = {'tiff/README.ijg': 'tiff/LIBJPEG-TURBO-IJG.txt'}.get(asset, asset)
            assert f'third_party/{public_asset}' in public_files, f'Missing from source export policy: {asset}'
            if public_asset != asset:
                assert source.read_text(encoding='utf-8') == (ROOT / 'third_party' / public_asset).read_text(encoding='utf-8'), 'Public notice alias must preserve the exact license text'
            assets.add(asset)
    provenance = json.loads((ROOT / 'third_party/player-licenses/additional-sources.json').read_text(encoding='utf-8'))
    for record in provenance['files']:
        asset = record['path']
        assert asset in assets, f'Archived notice has no About entry: {asset}'
        # Git may check text out as CRLF on Windows; provenance hashes describe
        # the normalized UTF-8/LF text, not the checkout's newline convention.
        text = (ROOT / 'third_party' / asset).read_text(encoding='utf-8')
        assert hashlib.sha256(text.encode('utf-8')).hexdigest() == record['sha256'], asset
    # These are production model bundles, not experimental/research downloads.
    for manifest, license_id in {
        'narration/model.json': 'moss-tts',
        'narration/clone_model.json': 'moss-tts',
        'narration/vad_model.json': 'silero-vad',
        'comic-ocr/model.json': 'comic-ocr',
        'moonshine/model.json': 'moonshine',
        'tinyasr/model.json': 'tinyasr',
        'web-video/runtime.json': 'yt-dlp',
        'geckoview/runtime.json': 'geckoview',
    }.items():
        assert (ROOT / 'third_party' / manifest).is_file() and license_id in entries, manifest

    for license_id, required_assets in {
        'anime4k': {'player-licenses/anime4k.txt'},
        'frame-interpolation': {'thru3d/FRAME-INTERPOLATION.txt', 'thru3d/LICENSE'},
        'fidelityfx-fsr': {'fidelityfx-fsr/NOTICE.md', 'fidelityfx-fsr/LICENSE.txt'},
        'pinyin-simp': {'pinyin_simp/NOTICE.md', 'pinyin_simp/AUTHORS', 'pinyin_simp/LICENSE'},
        'assetstudio': {'unity-scene/NOTICE.txt', 'unity-scene/AssetStudio-LICENSE.txt'},
        'project': {'thru3d/LICENSE'},
    }.items():
        assert license_id in entries and required_assets.issubset(entries[license_id]['assets']), license_id

    project_license = (ROOT / 'LICENSE').read_text(encoding='utf-8')
    assert (ROOT / 'third_party/thru3d/LICENSE').read_text(encoding='utf-8') == project_license
    anime4k_license = (ROOT / 'third_party/anime4k/LICENSE').read_text(encoding='utf-8').strip()
    anime4k_notice = (ROOT / 'third_party/player-licenses/anime4k.txt').read_text(encoding='utf-8').strip()
    assert anime4k_notice.endswith(anime4k_license), 'About notice must include the complete Anime4K license'
    models = entries['moonshine-asr']
    assert models['license'] == 'MIT' and models['assets'] == ['player-licenses/moonshine-asr.txt']
    notice = (ROOT / 'third_party' / models['assets'][0]).read_text(encoding='utf-8')
    upstream = (ROOT / 'third_party/moonshine/LICENSE').read_text(encoding='utf-8')
    mit = upstream[upstream.index('MIT License\n'):upstream.index('SECTION 2 ---')].strip()
    assert notice.strip().endswith(mit), 'Moonshine model notice must preserve the complete upstream MIT text'
    packs = json.loads((ROOT / 'app/godot/i18n/listening_packs.json').read_text(encoding='utf-8'))
    # Headsets download every language, so the notice lists exactly those of the catalog.
    before, downloads = notice.split('Optional downloads on standalone headsets\n')
    assert 'tiny-streaming-' not in before, 'No Moonshine model ships in a headset package'
    assert sorted(re.findall(r'tiny-streaming-([a-z]+)', downloads)) == sorted(packs), 'Moonshine notice and download catalog differ'
    web_runtime = json.loads((ROOT / 'third_party/web-video/runtime.json').read_text(encoding='utf-8'))
    assert entries['yt-dlp']['name'].startswith(f"yt-dlp {web_runtime['version']} / "), 'Stale yt-dlp version in About'
    print(f'About catalog: {len(entries)} entries, {len(assets)} readable assets, {len(provenance["files"])} verified notice sources')


if __name__ == '__main__':
    main()
