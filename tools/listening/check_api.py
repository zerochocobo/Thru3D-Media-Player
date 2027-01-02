"""Checks a speech recognition server against docs/LIVE_SUBTITLES.md.

  python -B tools/listening/check_api.py http://127.0.0.1:8080/v1
  python -B tools/listening/check_api.py http://127.0.0.1:8200/v1 --key SECRET --audio film.wav --language ja

Only the standard library is needed, so the same file can test whisper.cpp and Thru3D Media Server.
Ends with 1 when something the player depends on is missing.
"""
import argparse, array, http.client, json, math, random, socket, statistics, struct, sys, threading, time, urllib.parse, uuid
from pathlib import Path

SAMPLE = Path(__file__).resolve().parents[2] / 'android/player-plugin/src/main/assets/listening/test.wav'
RATE = 16000


def wav(samples):
    data = array.array('h', samples).tobytes()
    return b'RIFF' + struct.pack('<I', 36 + len(data)) + b'WAVEfmt ' + struct.pack('<IHHIIHH', 16, 1, 1, RATE, RATE * 2, 2, 16) + b'data' + struct.pack('<I', len(data)) + data


def samples_of(path):
    raw = Path(path).read_bytes()
    if raw[:4] != b'RIFF' or struct.unpack('<HHI', raw[20:28]) != (1, 1, RATE) or struct.unpack('<H', raw[34:36])[0] != 16:
        sys.exit('The audio has to be a 16 kHz mono 16-bit WAV file.')
    at = raw.index(b'data')
    return array.array('h', raw[at + 8:at + 8 + struct.unpack('<I', raw[at + 4:at + 8])[0] // 2 * 2])


def sounding(samples, level=300):
    """When the sound begins and ends, by 20 ms windows."""
    step = RATE // 50
    loud = [i for i in range(0, len(samples) - step, step) if math.sqrt(sum(v * v for v in samples[i:i + step]) / step) > level]
    return (loud[0] / RATE, (loud[-1] + step) / RATE) if loud else (0, 0)


class Server:
    def __init__(self, base, key):
        parts = urllib.parse.urlsplit(base.rstrip('/'))
        self.secure, self.host, self.path, self.key = parts.scheme == 'https', parts.netloc, parts.path, key

    def connect(self, timeout=60):
        return (http.client.HTTPSConnection if self.secure else http.client.HTTPConnection)(self.host, timeout=timeout)

    def send(self, audio, fields=(), key=None, name='file', timeout=60):
        line = 'thru3d-' + uuid.uuid4().hex
        body = b''.join(f'--{line}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode() for k, v in fields)
        if audio is not None:
            body += f'--{line}\r\nContent-Disposition: form-data; name="{name}"; filename="audio.wav"\r\nContent-Type: audio/wav\r\n\r\n'.encode() + audio + b'\r\n'
        body += f'--{line}--\r\n'.encode()
        headers = {'Content-Type': 'multipart/form-data; boundary=' + line, 'Accept': 'application/json', 'User-Agent': 'Thru3D'}
        key = self.key if key is None else key
        if key: headers['Authorization'] = 'Bearer ' + key
        link = self.connect(timeout)
        began = time.perf_counter()
        try:
            link.request('POST', self.path + '/audio/transcriptions', body, headers)
            reply = link.getresponse(); text = reply.read().decode('utf-8', 'replace')
            return reply.status, text, reply.headers, time.perf_counter() - began
        finally:
            link.close()


def fields(language):
    """What the player sends beside the audio."""
    return [('language', language), ('response_format', 'verbose_json'), ('timestamp_granularities[]', 'segment'), ('temperature', '0')]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('base'); parser.add_argument('--key', default=''); parser.add_argument('--audio', default=str(SAMPLE)); parser.add_argument('--language', default='en')
    options = parser.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')
    server = Server(options.base, options.key)
    samples = samples_of(options.audio); length = len(samples) / RATE; audio = wav(samples)
    failed = []

    def row(kind, name, good, detail=''):
        if not good and kind == 'must': failed.append(name)
        print(f"{'ok  ' if good else 'FAIL' if kind == 'must' else 'note'}  {name}{'  ' + str(detail) if detail != '' else ''}", flush=True)

    def parsed(text):
        try: value = json.loads(text)
        except ValueError: return None
        return value if isinstance(value, dict) else None

    try: status, text, headers, took = server.send(audio, fields(options.language))
    except OSError as error: sys.exit(f'No answer from {options.base}: {error}')
    answer = parsed(text) or {}
    row('must', 'answers 200 with JSON', status == 200 and bool(answer), status if status != 200 else '')
    if failed:
        # Everything below would be refused for the same reason, and some of it would look like a pass.
        print(f"\nNot ready: {server.path}/audio/transcriptions does not recognize speech here. Check the path, and the key if there is one.")
        return 1
    rows = answer.get('segments') if isinstance(answer.get('segments'), list) else []
    row('must', 'segments with start, end and text', bool(rows) and all(isinstance(r.get(k), (int, float)) for r in rows for k in ('start', 'end')) and all(isinstance(r.get('text'), str) for r in rows),
        [(round(r['start'], 2), round(r['end'], 2), r['text']) for r in rows if isinstance(r.get('start'), (int, float)) and isinstance(r.get('end'), (int, float))][:4])
    timed = [r for r in rows if isinstance(r.get('start'), (int, float)) and isinstance(r.get('end'), (int, float))]
    if timed:
        row('must', 'times run forward in seconds', all(0 <= r['start'] < r['end'] for r in timed) and all(a['start'] <= b['start'] for a, b in zip(timed, timed[1:])))
        begin, end = sounding(samples)
        row('must', 'times match the sound within a second', abs(timed[0]['start'] - begin) < 1 and abs(timed[-1]['end'] - end) < 1,
            f"{timed[0]['start']:.2f}-{timed[-1]['end']:.2f} s, heard {begin:.2f}-{end:.2f} s")
    row('should', 'no_speech_prob and avg_logprob', all('no_speech_prob' in r and 'avg_logprob' in r for r in rows) and bool(rows))
    row('should', 'Content-Type is JSON', 'json' in (headers.get('Content-Type') or ''), headers.get('Content-Type'))

    quiet = wav([0] * (3 * RATE))
    status, text, _, _ = server.send(quiet, fields(options.language))
    row('must', 'silence is an answer, not an error', status == 200 and isinstance((parsed(text) or {}).get('segments'), list), status if status != 200 else '')
    row('should', 'silence holds no words', not ''.join(r.get('text', '') for r in (parsed(text) or {}).get('segments', [])).strip())
    short = wav(samples[:RATE // 4])
    row('must', 'a quarter of a second is accepted', server.send(short, fields(options.language))[0] == 200)
    for code in ('ja', 'zh', 'yue', 'ko', 'de', 'es', 'ar', 'en'):
        status = server.send(quiet, fields(code))[0]
        if status != 200: row('should', f'language {code}', False, status)
    row('must', 'unknown fields and a model name are ignored', server.send(quiet, fields(options.language) + [('model', 'whisper-1'), ('thru3d_unknown', '1')])[0] == 200)

    status = server.send(None, fields(options.language))[0]
    row('must', 'no audio is a 4xx', 400 <= status < 500, status)
    status = server.send(bytes(random.Random(1).randrange(256) for _ in range(4000)), fields(options.language))[0]
    row('must', 'broken audio is an error, not a transcript', status >= 400, status)
    row('should', 'broken audio is a 4xx', 400 <= status < 500, status)
    if options.key:
        row('must', 'a wrong key is a 401', server.send(quiet, fields(options.language), key='wrong')[0] in (401, 403))

    # The player drops a request when the viewer jumps elsewhere.
    link = server.connect(); link.request('POST', server.path + '/audio/transcriptions', b'x', {'Content-Type': 'multipart/form-data; boundary=x', 'Content-Length': '200000'})
    link.sock.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('hh' if sys.platform == 'win32' else 'ii', 1, 0)); link.close()
    row('must', 'an abandoned request does no harm', server.send(quiet, fields(options.language))[0] == 200)

    results = []
    threads = [threading.Thread(target=lambda: results.append(server.send(audio, fields(options.language)))) for _ in range(3)]
    for t in threads: t.start()
    for t in threads: t.join()
    row('must', 'several at once are queued, or refused with 503', len(results) == 3 and all(r[0] in (200, 429, 503) for r in results), [r[0] for r in results])
    if any(r[0] in (429, 503) for r in results): row('should', 'a refusal says when to come back', all(r[2].get('Retry-After') for r in results if r[0] != 200))

    ten = wav((list(samples) + [0] * (10 * RATE))[:10 * RATE])
    times = [server.send(ten, fields(options.language))[3] for _ in range(5)]
    middle = statistics.median(times)
    row('must', 'ten seconds of audio within eight', middle < 8, f'median {middle:.2f} s, longest {max(times):.2f} s')
    row('should', 'ten seconds of audio within three', middle < 3)
    link = server.connect(); link.request('GET', server.path + '/models', headers={'Authorization': 'Bearer ' + options.key} if options.key else {})
    reply = link.getresponse(); listed = parsed(reply.read().decode('utf-8', 'replace')); link.close()
    row('should', 'GET /models lists the models', reply.status == 200 and isinstance((listed or {}).get('data'), list), reply.status)
    print(f"\n{'Ready for the player.' if not failed else 'Not ready: ' + '; '.join(failed)}")
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
