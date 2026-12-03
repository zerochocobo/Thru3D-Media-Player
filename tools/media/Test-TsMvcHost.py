"""External-media regression for two-PID MVC transport streams (3D camcorder .MTS, tsMuxeR 3D).

Proves both directions: a progressive MVC stream decodes and seeks as full left-first
side-by-side, and every ordinary or unsupported transport stream is released to the
player's ordinary path after a small bounded read. No media enters the repository.
Use the FFmpeg candidate sources rebuilt with build_mvc_host.sh.
"""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import subprocess
import threading
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('media', type=Path, help='progressive two-PID MVC transport stream')
parser.add_argument('--binary-dir', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--ordinary', type=Path, nargs='*', default=[], help='streams that must keep ordinary playback')
parser.add_argument('--interlaced', type=Path, nargs='*', default=[], help='MVC streams the decoder cannot show')
parser.add_argument('--expected-pairs', type=int, default=0)
parser.add_argument('--frame-ticks', type=float, default=3753.75, help='90 kHz ticks per picture, for the looped seek file')
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
args.output.mkdir(parents=True, exist_ok=True)
env = dict(os.environ, LD_LIBRARY_PATH=':'.join(str(args.binary_dir/lib) for lib in
    ('libavcodec','libavformat','libavutil','libswresample','libswscale','libavfilter','libavdevice')))
results = []
MAP_LIMIT = 1024*1024

def run(label, command, timeout=300, success=True):
    value = subprocess.run(list(map(str,command)), env=env, capture_output=True, timeout=timeout)
    (args.output/(label+'.stdout.log')).write_bytes(value.stdout)
    (args.output/(label+'.stderr.log')).write_bytes(value.stderr)
    if success and value.returncode:
        raise RuntimeError(label+' failed; see independent log')
    return value

include = [args.binary_dir/'src', args.binary_dir]
link = [f'-L{args.binary_dir/lib}' for lib in ('libavformat','libavcodec','libavutil')]
for name, source, compiler, extra in (
    ('preflight',root/'benchmarks/native_mvc/ts_preflight_probe.cpp','c++',['-std=c++17']),
    ('seek',root/'benchmarks/native_mvc/iso_seek_recovery_probe.c','cc',[])):
    command = [compiler,'-O2','-Wall','-Wextra','-Werror',*extra,source,
               *[f'-I{p}' for p in include],*link,'-lavformat','-lavcodec','-lavutil','-lm','-o',args.output/name]
    run('compile-'+name,command)

def preflight(label, source, expected, present=None, limit=None):
    value = json.loads(run(label,[args.output/'preflight',source]).stdout)
    assert value['mvc'] == expected, (label,value)
    if expected:
        assert value['width']==3840 and value['height']==1080 and value['present'], value
    if present is not None:
        assert value['present'] == present, (label,value)
    if limit is not None:
        assert 0 < value['header_bytes'] <= limit, (label,value)
    results.append(dict(case=label,**value))
    return value

preflight('local-header',args.media,True)
# The stock demuxer must still claim the same file when nobody names the pairing demuxer.
stock = run('stock-probe',[args.binary_dir/'ffprobe','-v','error','-show_entries','format=format_name','-of','csv=p=0',args.media])
assert stock.stdout.decode().strip() == 'mpegts', stock.stdout
for index, source in enumerate(args.ordinary):
    preflight(f'ordinary-{index:02d}',source,False,present=False,limit=MAP_LIMIT)
for index, source in enumerate(args.interlaced):
    value = preflight(f'interlaced-{index:02d}',source,False,present=True,limit=MAP_LIMIT)
    assert value['reason'] == 'interlaced', value
# Not a transport stream at all, and an MVC stream cut before its first whole picture:
# both views are announced, nothing decodes, so it must be released with the reason.
junk = args.output/'not-a-stream.ts'
junk.write_bytes(bytes(range(256))*64)
preflight('not-a-stream',junk,False,present=False,limit=MAP_LIMIT)
stub = args.output/'truncated.mts'
stub.write_bytes(args.media.open('rb').read(192*40))
assert preflight('truncated',stub,False,limit=MAP_LIMIT)['reason'], 'an undecodable MVC stream must say why'

def decode(label, source, seek=None, duration=None):
    command = [args.binary_dir/'ffmpeg','-nostdin','-v','verbose','-f','thru3d_ts_mvc']
    if seek is not None: command += ['-ss',str(seek)]
    command += ['-i',source,'-map','0:v:0','-map','0:a:0']
    if duration is not None: command += ['-t',str(duration)]
    command += ['-f','null','-']
    value = run(label,command)
    log = value.stderr.decode(errors='replace')
    video = re.findall(r'Output stream #0:0 \(video\): (\d+) frames encoded',log)
    audio = re.findall(r'Output stream #0:1 \(audio\): \d+ frames encoded \((\d+) samples\)',log)
    assert video and audio, label
    frames,samples = int(video[-1]),int(audio[-1])
    assert frames>=50 and samples>=96000, (label,frames,samples)
    assert '3840x1080' in log and 'h264_mvc' in log, label
    assert not re.search(r'Error during demuxing|decode errors;|missing a matched|MVC decoder reset',log.replace('0 decode errors;','')),label
    results.append(dict(case=label,video_pairs=frames,audio_samples=samples))
    return frames

frames = decode('complete-decode',args.media)
if args.expected_pairs: assert frames==args.expected_pairs,(frames,args.expected_pairs)

def stamp(block, at, shift):
    value = ((block[at]>>1)&7)<<30 | block[at+1]<<22 | (block[at+2]>>1)<<15 | block[at+3]<<7 | block[at+4]>>1
    value = (value+shift) & ((1<<33)-1)
    block[at] = (block[at]&0xF1) | ((value>>30)&7)<<1
    block[at+1] = (value>>22)&0xFF
    block[at+2] = (block[at+2]&1) | ((value>>15)&0x7F)<<1
    block[at+3] = (value>>7)&0xFF
    block[at+4] = (block[at+4]&1) | (value&0x7F)<<1

def loop(source, target, repeats, period):
    """Repeat a short clip with shifted clocks and continuous counters: a long file to seek in."""
    data = source.read_bytes()
    size = 192 if data[4]==0x47 and data[196]==0x47 else 188
    lead = size-188
    assert len(data)%size==0 and data[lead]==0x47
    counters = {}
    with target.open('wb') as out:
        for k in range(repeats):
            shift, block = k*period, bytearray(data)
            for at in range(0,len(block),size):
                p = at+lead
                pid = (block[p+1]&0x1F)<<8 | block[p+2]
                field = (block[p+3]>>4)&3
                payload = p+4
                if field&2:
                    length = block[p+4]
                    if length>=7 and block[p+5]&0x10:
                        clock = block[p+6]<<25 | block[p+7]<<17 | block[p+8]<<9 | block[p+9]<<1 | block[p+10]>>7
                        clock = (clock+shift) & ((1<<33)-1)
                        block[p+6:p+10] = bytes((clock>>25&0xFF,clock>>17&0xFF,clock>>9&0xFF,clock>>1&0xFF))
                        block[p+10] = (block[p+10]&0x7F) | (clock&1)<<7
                    payload += 1+length
                if field&1:
                    block[p+3] = (block[p+3]&0xF0) | counters.get(pid,0)
                    counters[pid] = (counters.get(pid,0)+1)&15
                    if block[p+1]&0x40 and pid>=0x20 and payload+19<=at+size and block[payload:payload+3]==b'\x00\x00\x01':
                        flags = block[payload+7]>>6
                        if flags&2: stamp(block,payload+9,shift)
                        if flags==3: stamp(block,payload+14,shift)
            out.write(block)

seconds = frames*args.frame_ticks/90000
repeats = max(2,int(120/seconds)+1)
long_file = args.output/'looped.mts'
loop(args.media,long_file,repeats,round(frames*args.frame_ticks))
preflight('looped-header',long_file,True)
packets = run('looped-packets',[args.binary_dir/'ffprobe','-v','error','-f','thru3d_ts_mvc','-select_streams','v',
    '-show_entries','packet=pts,flags','-of','csv=p=0',long_file]).stdout.decode().split()
stamps = [int(line.split(',')[0]) for line in packets]
assert len(stamps)==frames*repeats and all(b>a for a,b in zip(stamps,stamps[1:])), (len(stamps),frames*repeats)
results.append(dict(case='looped-packets',pairs=len(stamps),entries=sum('K' in line for line in packets)))
total = seconds*repeats
begin = float(run('looped-start',[args.binary_dir/'ffprobe','-v','error','-f','thru3d_ts_mvc','-show_entries',
    'format=start_time','-of','csv=p=0',long_file]).stdout.decode().strip())
# The last target sits inside the first GOP, where a timestamp search has nothing to bracket.
targets = [round(begin+total*f,3) for f in (0.25,0.08,0.42,0.05,0.83,0.64,0.95)] + [round(begin+0.2,3)]
value = run('seek-pixels',[args.output/'seek',long_file,'--ts-mvc',*targets],timeout=600)
seeks = [json.loads(line) for line in value.stdout.splitlines()]
assert len(seeks)==len(targets) and all(x['passed'] and x['mismatch']==0 and x['rejected']==[0,0] for x in seeks),seeks
assert all(x['first_pts']<=x['target'] and x['target']-x['first_pts']<1.5 for x in seeks),seeks
results.append(dict(case='seek-pixels',results=seeks))

requests=[]
served={'/video.mts':long_file,'/linear.mts':long_file}
if args.ordinary: served['/ordinary.ts']=args.ordinary[0]
class Handler(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*_): pass
    def do_HEAD(self): self.serve(False)
    def do_GET(self): self.serve(True)
    def serve(self,body):
        if self.path=='/stall.mts':
            time.sleep(2)
            self.close_connection=True
            return
        media=served[self.path]
        size=media.stat().st_size
        linear=self.path=='/linear.mts'
        value=self.headers.get('Range','')
        match=re.fullmatch(r'bytes=(\d+)-(\d*)',value) if not linear else None
        begin=int(match[1]) if match else 0
        end=min(size-1,int(match[2])) if match and match[2] else size-1
        if begin>=size:
            self.send_response(416);self.send_header('Content-Range',f'bytes */{size}');self.send_header('Content-Length','0');self.end_headers();return
        self.send_response(206 if match else 200)
        if not linear:self.send_header('Accept-Ranges','bytes')
        self.send_header('Content-Length',str(end-begin+1))
        if match:self.send_header('Content-Range',f'bytes {begin}-{end}/{size}')
        self.end_headers()
        record=dict(path=self.path,offset=begin,status=206 if match else 200,sent=0)
        requests.append(record)
        if not body:return
        try:
            with media.open('rb') as source:
                source.seek(begin);remaining=end-begin+1
                while remaining:
                    data=source.read(min(65536,remaining))
                    if not data:break
                    self.wfile.write(data);remaining-=len(data);record['sent']+=len(data)
        except (BrokenPipeError,ConnectionResetError):pass

server=ThreadingHTTPServer(('127.0.0.1',0),Handler)
server.daemon_threads=True
thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
base=f'http://127.0.0.1:{server.server_port}'
try:
    preflight('http-header',base+'/video.mts',True)
    linear=run('http-linear-preserved',[args.output/'preflight',base+'/linear.mts'])
    assert json.loads(linear.stdout)==dict(mvc=False,present=False,width=0,height=0,header_bytes=0,reason='')
    results.append(dict(case='linear-http-original-path',passed=True))
    if args.ordinary:
        before=len(requests)
        preflight('http-ordinary',base+'/ordinary.ts',False,present=False,limit=MAP_LIMIT)
        results.append(dict(case='http-ordinary-requests',requests=requests[before:]))
    decode('http-seek-audio',base+'/video.mts',round(total*0.3,3),3)
    decode('http-start',base+'/video.mts',0,3)
    assert any(x['path']=='/video.mts' and x['offset']>0 and x['status']==206 for x in requests),requests
    started=time.monotonic()
    stalled=run('stalled-deadline',[args.output/'preflight',base+'/stall.mts',250],timeout=5,success=False)
    elapsed=time.monotonic()-started
    assert stalled.returncode and elapsed<2,(stalled.returncode,elapsed)
    results.append(dict(case='http-deadline',deadline_seconds=elapsed))
finally:
    server.shutdown();server.server_close();thread.join(timeout=3)
long_file.unlink()
(args.output/'result.json').write_text(json.dumps(results,indent=2)+'\n')
print(json.dumps(results,indent=2),flush=True)
