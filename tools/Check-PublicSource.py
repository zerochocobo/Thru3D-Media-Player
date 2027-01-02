"""Check tracked public files for excluded assets, private paths and credentials."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import subprocess

FORBIDDEN_PARTS = {'.git', '.cache', '.venv', '.godot', '.gradle', '.cxx', '__pycache__', 'prompt', 'artifacts', 'build', 'tmp', 'backups', 'keystore', 'releases', 'credentials', 'research'}
FORBIDDEN_SUFFIXES = {'.glb', '.data', '.model', '.npz', '.npy', '.gguf', '.tflite', '.ort', '.onnx', '.mnn', '.pt', '.pth', '.ckpt', '.safetensors', '.bin', '.param', '.apk', '.aar', '.so', '.keystore', '.jks', '.p12', '.pfx', '.hdr', '.log', '.zip', '.tgz', '.tar', '.gz', '.bz2', '.xz', '.7z', '.rar', '.key', '.pem'}
# MIT-licensed glTF mesh buffers, not inference weights. Only these exact bytes qualify.
HAND_BUFFER_PINS = {
    'app/godot/models/hands/LeftHandHumanoid.bin': '6f2886f24ec387c03a665d6a320cbe22b702050224ca745cb5eacdae89b8a2ac',
    'app/godot/models/hands/RightHandHumanoid.bin': '8f884f1cbc940bcb792d663b6b9101ee7bf36e5f1f28fcd0528d631500ae6eb1',
}
FONT_PINS = {
    'app/godot/assets/fonts/cjk-brackets.otf': 'e63dc18bc1615fcdf509de72a18799271d5f66959296cd6bf9caa20d5d6dd7fa',
}
# Deterministically generated Apache-2.0 dictionary index, never a learned model.
PINYIN_OFFSET_PIN = 'b08b450e20a90b1b548494b6329b3fef8765c4da75f293318ab87c4910d7cffc'
# Reviewed upstream source bundles required by native/usb, never signing/data backups.
USB_SOURCE_PINS = {
    'third_party/usb/fatfs-r016.zip': '99f7dc1f7e095356e4a9e3dbe29959090d8b948afe2bbc5441e52fdf4b85449e',
    'third_party/usb/ntfs-3g-2026.9.28.tgz': '350d9415c59f7c3fa74e23985ad2d56423c6a168337368f672e2e362d8f295c8',
}
# Reviewed image-decoder source archives, bounded to these exact paths and bytes.
IMAGE_SOURCE_PINS = {'third_party/tiff/libjpeg-turbo-3.1.2.tar.gz': '560f6338b547544c4f9721b18d8b87685d433ec78b3c644c70d77adad22c55e6', 'third_party/tiff/tiff-4.7.2.tar.xz': '4996f0c4f93094719b1ca5c6279b20e588773ba8a247533e486416fb662ddb88', 'third_party/openexr/imath-3.1.12.tar.gz': '8a1bc258f3149b5729c2f4f8ffd337c0e57f09096e4ba9784329f40c4a9035da', 'third_party/openexr/libdeflate-1.24.tar.gz': 'ad8d3723d0065c4723ab738be9723f2ff1cb0f1571e8bfcf0301ff9661f475e8', 'third_party/openexr/openexr-3.3.14.tar.gz': '54d931aaf50402c21ab7a0de9b390f91586d729a603455e1fe402dd3783426e0'}
IMAGE_SOURCE_PINS.update({'third_party/image/libavif-1.4.2.tar.gz': '2b645287340ba5a631d268b551dc2d72bd73ac33335962dd36dcdb6d8366921d', 'third_party/image/libraw-0.22.3.tar.gz': '7edf96c5b70cff88980a02ab0fc8af125cb6a4a377985573c654439d9d02355c', 'third_party/image/libwebp-1.6.0.tar.gz': '93a852c2b3efafee3723efd4636de855b46f9fe1efddd607e1f42f60fc8f2136', 'third_party/image/dav1d-362bc113.tar.gz': '0ac7c8f7a5cd1d5dbcb24ebaf8f204a44686a80f837c5dfaa5a9775d1841ed8b', 'third_party/image/meson-1.9.1.tar.gz': '4e076606f2afff7881d195574bddcd8d89286f35a17b4977a216f535dc0c74ac', 'third_party/image/lcms-2.19.1.tar.gz': '267705e278e2f7c2fb886c259dadcbaeb2be52748bcbc71c79f08aacacb7a709', 'third_party/image/zlib-1.3.2.tar.gz': 'b99a0b86c0ba9360ec7e78c4f1e43b1cbdf1e6936c8fa0f6835c0cd694a495a1'})
IMAGE_SOURCE_NOTICES = ['third_party/tiff/LIBJPEG-TURBO-IJG.txt', 'third_party/tiff/LICENSE.md', 'third_party/tiff/LIBJPEG-TURBO-LICENSE.md', 'third_party/openexr/LICENSE.md', 'third_party/openexr/IMATH-LICENSE.md', 'third_party/openexr/LIBDEFLATE-LICENSE.txt']
IMAGE_SOURCE_NOTICES += ['third_party/image/dav1d-COPYING.txt', 'third_party/image/lcms-LICENSE.txt', 'third_party/image/libavif-LICENSE.txt', 'third_party/image/libraw-COPYRIGHT.txt', 'third_party/image/libraw-LICENSE.CDDL.txt', 'third_party/image/libraw-LICENSE.LGPL.txt', 'third_party/image/libwebp-COPYING.txt', 'third_party/image/libwebp-PATENTS.txt', 'third_party/image/meson-COPYING.txt', 'third_party/image/zlib-LICENSE.txt']
# Exact project-generated effects; arbitrary audio and recordings remain excluded.
PUZZLE_AUDIO_PINS = {'app/godot/audio/puzzle/rotate.wav': '2dab090f79861e99cae55434cda831922a7d0c0ac5cf94de8fc9c2c0249b5f06', 'app/godot/audio/puzzle/snap.wav': 'afe5db969224020aba863a236c86de92ecbfa0e1ec5a16d70a3caf0925191ed4', 'app/godot/audio/puzzle/success.wav': '65d1e4934a74344671febe19660979092eae2824ecda672eccf6711628d57b49', 'app/godot/audio/puzzle/launch.wav': '9672c6b35d2222fa66fcbea5598d4e68661488e63503d348a18c42ff2df530e9', 'app/godot/audio/puzzle/burst.wav': '0c1517ce01ebbca7b3ec5db7e4deaf408169bf61ee9ee79b7a698cfa3010fab4'}
PATTERNS = {
    'translation provider credential': re.compile(r'\b(?:sk-[A-Za-z0-9_-]{28,}|AIza[A-Za-z0-9_-]{35})\b'),
    'private machine path': re.compile(r'(?i)(?:[CG]:[/\\]+(?:Users[/\\]+dennis|devtools|GIT|code[/\\]+VRPassthroughPlayer)|/mnt/' + r'g/|/opt/' + r'quest-mpv)'),
    'GitHub credential': re.compile(r'\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{50,})\b'),
    'AWS access key': re.compile(r'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b'),
    'hardcoded signing password': re.compile(r'''(?im)(?:THRU3D_SIGNING_PASSWORD|GODOT_ANDROID_KEYSTORE_(?:DEBUG|RELEASE)_PASSWORD)\s*(?:=|:)\s*['"][^'"\r\n]+['"]|-(?:storepass|keypass)\s+['"][^'"$\r\n]+['"]'''),
    'private signing key': re.compile(r'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----'),
    'private handover link': re.compile(r'(?i)(?:HANDOVER_\d{8}|docs/(?:store|archive|branding)/)'),
}


def check_files(files):
    errors = []
    for name, data in files.items():
        path = PurePosixPath(name)
        if path.is_absolute() or '..' in path.parts or '\\' in name or ':' in name:
            errors.append(f'{name}: unsafe path')
        if name in {'app/godot/assets/wands/wands.res', 'app/godot/assets/wands/wands.png', 'app/godot/assets/wands/wands.png.import'}:
            errors.append(f'{name}: excluded wand model or material payload')
        if (path.name.lower().startswith('paired-pc.bin') or name.startswith('android/web-browser/src/netflixDebug/')
                or name in {'cloud/openlist/search/115/player_live_test.go', 'android/web-browser/src/test/js/netflix-debug.test.cjs',
                            'tools/research/Client115Probe.java', 'tools/research/Measure-115Client.ps1'}):
            errors.append(f'{name}: excluded private pairing data or diagnostic tooling')
        if name.startswith(('tools/pikpak_probe/', 'tools/kodi-samples/')) or name in {'tools/Test-PikPakLive.ps1', 'tools/Test-PikPakCore.ps1'}:
            errors.append(f'{name}: excluded private account/media probe tooling')
        if name in {'app/godot/scripts/library_menu.gd', 'app/godot/tests/test_version_history.gd'}:
            if re.search(rb'"update_url":\s*"https?://|I18n\.t\("Access code %s"\) % "|https?://(?:drive\.google\.com|pan\.(?:baidu|quark)\.(?:com|cn)|yun\.139\.com)/', data):
                errors.append(f'{name}: embedded development share or access code')
        if name in {'app/godot/scripts/portrait_model.gd', 'app/godot/tests/test_photo_portrait.gd'}:
            for host in re.findall(rb'\[\s*"([^"]+)"\s*,\s*(?:80|443)\s*,\s*(?:true|false)', data):
                if not host.endswith(b'.invalid'):
                    errors.append(f'{name}: non-fixture model host')
        if name.startswith(('cloud/subtitles/', 'tools/moonshine/publish_')) or name == 'tools/Test-SenseVoicePlayer.py':
            errors.append(f'{name}: private service or publication tooling')
        if name == 'app/godot/scripts/scene_import/scene_gallery.gd':
            for region in (b'WORLD', b'MAINLAND', b'HUB', b'HUB_MAINLAND'):
                if not re.search(rb'(?m)^const ' + region + rb': Array = \[\]\s*$', data):
                    errors.append(f'{name}: scene download list must be empty')
        if name == 'app/pcvr/godot/log_upload.gd':
            declarations = re.findall(rb'(?m)^\s*static var endpoint\s*:=\s*([^\r\n]*)', data)
            if declarations != [b'""'] or b'if endpoint.is_empty(): return' not in data:
                errors.append(f'{name}: Windows diagnostic upload must be disabled')
        if name == 'app/pcvr/tests/test_log_upload.gd':
            if b'Upload.endpoint.is_empty()' not in data or any(
                    not line.strip().startswith(b'Upload.endpoint = "http://127.0.0.1:')
                    for line in data.splitlines() if re.search(rb'Upload\.endpoint\s*=', line)):
                errors.append(f'{name}: Windows upload test must use a local server')
        if name.startswith(('app/pcvr/', 'tools/pcvr/', 'tests/pcvr/')) and (
                'user_data' in path.parts or path.suffix.lower() in {'.dll', '.exe', '.pck', '.pdb', '.dmp', '.msix'}):
            errors.append(f'{name}: local PCVR settings or executable payload')
        if name.endswith('/plugin/DiagnosticLogs.kt') and b'private const val UPLOAD_URL = ""' not in data:
            errors.append(f'{name}: diagnostic upload must be disabled')
        if name.endswith('/plugin/SubtitleSearchClient.kt') and b'https://subtitles.example.invalid/v1/subtitles/' not in data:
            errors.append(f'{name}: supply a separate subtitle relay')
        if name.startswith('tools/media/fnos-lan/'):
            errors.append(f'{name}: excluded private FNOS LAN relay configuration')
        if name.startswith(('app/godot/backgrounds/previews/halls/', 'app/godot/environments/cinema_materials/',
                            'app/godot/environments/scope_cinema/', 'app/godot/environments/studio_cinema/',
                            'app/godot/environments/vhs_cinema/')):
            errors.append(f'{name}: excluded generated cinema assets')
        if (name.startswith(('media-source/', 'tools/galaxy_concert/')) or name == 'app/godot/data/experience.dat'
                or (name.startswith(('app/godot/environments/magic_cottage/', 'app/godot/environments/beach_v3/',
                                     'app/godot/environments/layered_beach/', 'app/godot/environments/galaxy_concert/'))
                    and path.suffix not in {'.gd', '.gdshader', '.gdshaderinc', '.uid'})):
            errors.append(f'{name}: excluded scene or experience payload')
        if name.startswith('app/godot/environments/christmas_cabin/') and path.name != 'room.tscn' and path.suffix not in {'.gd', '.gdshader', '.uid'}:
            errors.append(f'{name}: excluded Christmas Cabin payload')
        if name == 'models/manifest/matte_lite.json':
            fields = {'file', 'sha256', 'mnn', 'mnn_sha256', 'mnn_bytes', 'asset'}
            lite = json.loads(data)
            if set(lite) != fields | {'license','width256'} or set(lite['width256']) != fields:
                errors.append(f'{name}: expected only the lightweight matting deployment contract')
        if path.name.lower() in {'voice.json', 'voice.new', 'reference.wav'} or ('narration' in path.parts and 'voices' in path.parts) or data.startswith(b'T3VOICE1'):
            errors.append(f'{name}: excluded personal voice data')
        if name.startswith(('app/godot/environments/grand_cinema/', 'app/godot/environments/private_beach/', 'tools/beach/', 'app/godot/tests/render_private_beach', 'app/godot/tests/test_private_beach', 'app/godot/tests/beach_reference/', 'app/godot/tests/render_layered_beach')):
            errors.append(f'{name}: excluded generated scene model')
        approved_mesh = name in HAND_BUFFER_PINS
        approved_font = name in FONT_PINS
        approved_audio = name in PUZZLE_AUDIO_PINS
        approved_pinyin = name == 'app/godot/input/pinyin.offsets'
        if approved_pinyin:
            if len(data) != 156012 or hashlib.sha256(data).hexdigest() != PINYIN_OFFSET_PIN:
                errors.append(f'{name}: dictionary index differs from reviewed generated bytes')
            required = ('tools/Build-ChineseLexicon.py', 'third_party/pinyin_simp/LICENSE',
                        'third_party/pinyin_simp/AUTHORS', 'third_party/pinyin_simp/NOTICE.md',
                        'third_party/pinyin_simp/pinyin_simp.dict.yaml', 'app/godot/input/pinyin.keys',
                        'app/godot/input/pinyin.words', 'app/godot/input/pinyin_manifest.json',
                        'app/godot/input/pinyin_overrides.json', 'app/godot/input/LICENSE.txt',
                        'app/godot/input/AUTHORS.txt', 'app/godot/input/NOTICE.txt')
            for dependency in required:
                if dependency not in files:
                    errors.append(f'{name}: dictionary source/notice dependency missing: {dependency}')
        if approved_audio and hashlib.sha256(data).hexdigest() != PUZZLE_AUDIO_PINS[name]:
            errors.append(f'{name}: puzzle sound differs from reviewed procedural bytes')
        if path.suffix.lower() in {'.wav', '.ogg', '.mp3', '.flac', '.dts'} and not approved_audio:
            errors.append(f'{name}: unreviewed sound recording')
        source_pins = {**USB_SOURCE_PINS, **IMAGE_SOURCE_PINS}
        approved_source = name in source_pins
        if approved_source and hashlib.sha256(data).hexdigest() != source_pins[name]:
            errors.append(f'{name}: source archive differs from reviewed upstream bytes')
        if approved_font and (len(data) != 6844 or hashlib.sha256(data).hexdigest() != FONT_PINS[name]):
            errors.append(f'{name}: font differs from reviewed OFL subset')
        if approved_mesh and (len(data) != 167320 or hashlib.sha256(data).hexdigest() != HAND_BUFFER_PINS[name]):
            errors.append(f'{name}: hand mesh differs from reviewed MIT asset')
        if FORBIDDEN_PARTS.intersection(part.lower() for part in path.parts) or (path.suffix.lower() in FORBIDDEN_SUFFIXES and not approved_mesh and not approved_source):
            errors.append(f'{name}: excluded directory or binary asset')
        if name.startswith(('models/narration/', 'android/player-plugin/src/main/assets/narration/')):
            errors.append(f'{name}: excluded narration payload cache')
        if name.startswith(tuple('docs/' + item + '/' for item in ('store', 'branding', 'archive'))) or name.startswith('tools/record_'):
            errors.append(f'{name}: private development or promotion content')
        if name.startswith('docs/') and re.search(r'(?:^|_)20\d{6}(?:_|\.|$)', path.name):
            errors.append(f'{name}: dated development record excluded')
        if name.endswith('store_capture_debug.gd') or 'local.properties' == path.name:
            errors.append(f'{name}: local-only configuration/tool')
        if path.name.lower() in {'signing-identities.json', 'thru3d-signing.json', '.env',
                                 'thru3d-translation.json', 'translation-key.bin', 'translation-key.bin.bak'}:
            errors.append(f'{name}: excluded signing identity or local credential configuration')
        if path.name.lower().startswith(('readme', 'changelog')) and name not in {'README.md', 'README.zh-CN.md', 'CHANGELOG.md', 'CHANGELOG.zh-CN.md', 'third_party/README.md'}:
            errors.append(f'{name}: internal documentation excluded')
        if len(data) > 25 * 1024 * 1024:
            errors.append(f'{name}: unexpected file over 25 MiB')
        try:
            value = data.decode('utf-8')
        except UnicodeDecodeError:
            if path.suffix.lower() not in {'.png', '.jpg', '.jpeg', '.webp', '.mp4', '.jar'} and not approved_mesh and not approved_font and not approved_source and not approved_audio and not approved_pinyin:
                errors.append(f'{name}: unreviewed binary type')
            continue
        for label, pattern in PATTERNS.items():
            if pattern.search(value):
                errors.append(f'{name}: {label}')  # Never print the matched credential.
    if PUZZLE_AUDIO_PINS.keys() & files.keys() and 'tools/Generate-PuzzleSounds.py' not in files:
        errors.append('tools/Generate-PuzzleSounds.py: puzzle sound generator missing')
    if USB_SOURCE_PINS.keys() & files.keys():
        for name in ('LICENSE.fatfs', 'LICENSE.ntfs-3g', 'LICENSE.libaums', 'source-lock.json'):
            asset = 'third_party/usb/' + name
            if asset not in files:
                errors.append(f'{asset}: USB source license/lock missing')
        try:
            lock = json.loads(files.get('third_party/usb/source-lock.json', b'{}'))
            for name, component in [('third_party/usb/fatfs-r016.zip', 'fatfs'), ('third_party/usb/ntfs-3g-2026.9.28.tgz', 'ntfs-3g')]:
                if name in files and lock[component]['sha256'] != USB_SOURCE_PINS[name]:
                    errors.append(f'{name}: USB source lock differs from reviewed pin')
        except (ValueError, KeyError, TypeError):
            errors.append('third_party/usb/source-lock.json: invalid USB source lock')
    if IMAGE_SOURCE_PINS.keys() & files.keys():
        for name in IMAGE_SOURCE_NOTICES:
            if name not in files:
                errors.append(f'{name}: image source license missing')
        for name, pin in IMAGE_SOURCE_PINS.items():
            if name not in files:
                continue
            cmake = ('native/tiff/CMakeLists.txt' if '/tiff/' in name else
                     'tools/Test-ImageFormatsHost.sh' if name == 'third_party/image/zlib-1.3.2.tar.gz' else
                     'native/image/CMakeLists.txt' if name.startswith('third_party/image/') else 'native/hdr/CMakeLists.txt')
            source = files.get(cmake, b'').decode('utf-8', errors='replace')
            if pin not in source or PurePosixPath(name).name not in source:
                errors.append(f'{name}: image source CMake pin missing or mismatched')
        if any(name.startswith('third_party/image/') for name in files):
            try:
                entries = json.loads(files['third_party/image/sources.json'])
                declared = {'third_party/image/' + item['archive']: item for item in entries}
                expected = {name: pin for name, pin in IMAGE_SOURCE_PINS.items() if name.startswith('third_party/image/')}
                if declared.keys() != expected.keys() or any(declared[name]['sha256'] != pin or declared[name]['bytes'] != len(files[name]) for name, pin in expected.items()):
                    errors.append('third_party/image/sources.json: image source lock differs from reviewed pins')
            except (KeyError, ValueError, TypeError):
                errors.append('third_party/image/sources.json: missing or invalid image source lock')
    if FONT_PINS.keys() & files.keys():
        for name in ('LICENSE.txt', 'NOTICE.txt'):
            asset = 'app/godot/assets/fonts/' + name
            if asset not in files:
                errors.append(f'{asset}: font license/source notice missing')
    if HAND_BUFFER_PINS.keys() & files.keys():
        for name in ('LICENSE.txt', 'NOTICE.txt', 'hand.png', 'LeftHandHumanoid.gltf', 'RightHandHumanoid.gltf'):
            asset = 'app/godot/models/hands/' + name
            if asset not in files:
                errors.append(f'{asset}: hand mesh dependency/notice missing')
        for buffer in HAND_BUFFER_PINS:
            gltf = str(PurePosixPath(buffer).with_suffix('.gltf'))
            if gltf in files:
                try:
                    declared = json.loads(files[gltf])['buffers']
                    if declared != [{'byteLength': 167320, 'uri': PurePosixPath(buffer).name}]:
                        errors.append(f'{gltf}: unexpected hand buffer reference')
                except (ValueError, KeyError, TypeError):
                    errors.append(f'{gltf}: invalid hand buffer contract')
    required = {'LICENSE', 'README.md', 'CHANGELOG.md', 'CHANGELOG.zh-CN.md', 'docs/BUILD.md', 'docs/MODELS.md', 'docs/LICENSING.md',
                'app/godot/project.godot', 'android/player-plugin/build.gradle', 'native/mpv/CMakeLists.txt'}
    errors.extend(f'{name}: required public file missing' for name in sorted(required - files.keys()))
    if 'LICENSE' in files and b'Version 3, 29 June 2007' not in files['LICENSE']:
        errors.append('LICENSE: expected complete GPL v3 text')
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    root = args.root.resolve()
    names = subprocess.check_output(['git', '-c', f'safe.directory={root.as_posix()}', '-C', str(root),
                                     'ls-files', '-z'], text=True).split('\0')
    files = {}
    for name in filter(None, names):
        path = root / name
        if path.is_symlink() or not path.is_file():
            raise SystemExit(f'{name}: tracked file is missing or redirected')
        files[name] = path.read_bytes()
    errors = check_files(files)
    if errors:
        raise SystemExit('\n'.join(errors))
    print(f'Public source boundary checks passed: {len(files)} tracked files')


if __name__ == '__main__':
    main()
