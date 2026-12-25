"""Check the Player's committed release notes and the actual Android export."""
import argparse
from copy import deepcopy
from datetime import date
import json
from pathlib import Path
import re
import sys
import zipfile


def player_locales():
    manifest = Path(__file__).resolve().parents[1] / 'app/godot/i18n/languages.json'
    return tuple(item['id'] for item in json.loads(manifest.read_bytes())['languages'])


def version_key(version):
    if not re.fullmatch(r'[0-9]+(?:\.[0-9]+)+', version):
        raise ValueError(f'Invalid version {version!r}')
    parts = list(map(int, version.split('.')))
    while len(parts) > 1 and not parts[-1]:
        parts.pop()
    return tuple(parts)


def has_text(value):
    return isinstance(value, str) and bool(value.strip())


def check_copy(row, language):
    if not has_text(row['title'].get(language)):
        raise ValueError(f'{row["version"]} missing {language} title')
    if 'filteredTitle' in row and not has_text(row['filteredTitle'].get(language)):
        raise ValueError(f'{row["version"]} missing {language} filtered title')
    if 'items' in row:
        if not isinstance(row['items'], list):
            raise ValueError(f'{row["version"]} invalid items')
        notes = [item['text'].get(language) for item in row['items']]
    else:
        if not isinstance(row['notes'].get(language), list):
            raise ValueError(f'{row["version"]} missing {language} notes')
        notes = [item.get('text') if isinstance(item, dict) else item
                 for item in row['notes'].get(language, [])]
    if not notes or not all(map(has_text, notes)):
        raise ValueError(f'{row["version"]} missing {language} notes')


def china_store_note(item):
    return 'youtube' not in json.dumps(item, ensure_ascii=False).lower()


def channel_entries(entries, channel):
    if channel != 'pico_cn_store':
        return entries
    result = []
    for row in entries:
        if china_store_note(row):
            result.append(row)
            continue
        copy = deepcopy(row)
        if 'items' in copy:
            copy['items'] = [item for item in copy['items'] if china_store_note(item)]
            if not copy['items']:
                continue
        else:
            copy['notes'] = {lang: [note for note in notes if china_store_note(note)]
                             for lang, notes in copy['notes'].items()}
            if not all(copy['notes'].values()):
                continue
        if china_store_note(copy):
            result.append(copy)
    return result


def check(snapshot, version, debug=False, archive=None, channel='standard'):
    data = json.loads(snapshot.read_text(encoding='utf-8'))
    if data['schema'] != 1 or not isinstance(data['entries'], list):
        raise ValueError('Invalid release notes catalog')
    cap = version_key(version)
    entries = data['entries']
    keys = [version_key(row['version']) for row in entries]
    if keys != sorted(set(keys), reverse=True):
        raise ValueError('Release notes must contain unique versions in descending order')
    included = [row for row in entries if version_key(row['version']) <= cap]
    packaged = channel_entries(included, channel)
    if archive:
        with zipfile.ZipFile(archive) as apk:
            raw = apk.read('assets/data/release_notes.json')
            packed = json.loads(raw)
        if channel == 'pico_cn_store' and not china_store_note(packed):
            raise ValueError('China store release notes contain YouTube references')
        if packed != {'schema': 1, 'entries': packaged}:
            raise ValueError(f'Packaged release notes differ from source capped at {version} for {channel}')
    locales = player_locales()
    for row in included:
        date.fromisoformat(row['date'])
        for lang in locales:
            try:
                check_copy(row, lang)
            except ValueError as error:
                if not debug or row['version'] != version:
                    raise
                print(f'WARNING: {error}', file=sys.stderr)
    if not any(row['version'] == version for row in included):
        if not debug:
            raise ValueError(f'Missing exact release notes for {version}')
        print(f'WARNING: no release notes for Debug {version}', file=sys.stderr)
    return len(included)


def main():
    args = argparse.ArgumentParser()
    args.add_argument('snapshot', type=Path)
    args.add_argument('version')
    args.add_argument('--build-type', choices=['Debug', 'Release'], required=True)
    args.add_argument('--apk', type=Path)
    args.add_argument('--channel', choices=['standard', 'quest_store', 'pico_cn_store'], default='standard')
    ns = args.parse_args()
    try:
        count = check(ns.snapshot, ns.version, ns.build_type == 'Debug', ns.apk, ns.channel)
    except (OSError, ValueError, TypeError, KeyError, zipfile.BadZipFile) as error:
        args.exit(1, f'Release notes check failed: {error}\n')
    print(f'Release notes checked for {ns.version}: {count} versions')


if __name__ == '__main__':
    main()
