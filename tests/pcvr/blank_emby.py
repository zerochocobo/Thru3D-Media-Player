"""blank_emby.py DIR: start the installed Emby program as a blank server of its own for test_server_live.gd.

Its data, its made-up films and pictures and a throwaway user are kept in DIR, on port 18196 of this
computer only. A server the computer already has keeps its own data and port. The last line printed is
the test's THRU3D_LIVE_SERVER; "blank_emby.py DIR stop" ends the server.
"""
import json
import os
import secrets
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

H=Path(sys.argv[1]).resolve(); D=H/'data'; M=H/'media'; B='http://127.0.0.1:18196/emby'
EXE=Path(os.environ['APPDATA'])/'Emby-Server/system/EmbyServer.exe'
def call(m,p,body=None,token=''):
    h={'X-Emby-Authorization':'Emby Client="setup", Device="pc", DeviceId="setup", Version="1"'}
    if token: h['X-Emby-Token']=token
    data=None
    if body is not None: data=json.dumps(body).encode(); h['Content-Type']='application/json'
    r=urllib.request.urlopen(urllib.request.Request(B+p,data,h,method=m),timeout=20); t=r.read()
    try: return json.loads(t)
    except ValueError: return t[:200]
def media():
    if M.exists(): return
    ff=['ffmpeg','-y','-loglevel','error']
    for i in range(1,4):
        d=M/'Movies'/('Test Film %d (2020)'%i); d.mkdir(parents=True)
        subprocess.run([*ff,'-f','lavfi','-i','testsrc2=s=1280x720:r=24:d=240','-f','lavfi','-i','sine=f=%d:d=240'%(300*i),'-c:v','libx264','-preset','ultrafast','-g','48','-c:a','aac','-shortest',str(d/('Test Film %d (2020).mkv'%i))],check=True)
        subprocess.run([*ff,'-f','lavfi','-i','color=c=%s:s=400x600'%['red','green','blue'][i-1],'-frames:v','1',str(d/'poster.jpg')],check=True)
        (d/('Test Film %d (2020).zh.srt'%i)).write_text('1\n00:00:01,000 --> 00:00:50,000\n字幕%d\n'%i,encoding='utf8')
    d=M/'Shows'/'Test Show (2021)'/'Season 1'; d.mkdir(parents=True)
    for i in range(1,4): (d/('Test Show S01E%02d.mkv'%i)).write_bytes((M/'Movies/Test Film 1 (2020)/Test Film 1 (2020).mkv').read_bytes())
    d=M/'Photos'/'Album'; d.mkdir(parents=True)
    for i in range(1,5): subprocess.run([*ff,'-f','lavfi','-i','testsrc2=s=%s'%['2000x1500','3000x2000','1200x1800','4096x2048'][i-1],'-frames:v','1',str(d/('photo-%d.jpg'%i))],check=True)
def start():
    (D/'config').mkdir(parents=True,exist_ok=True)
    x=D/'config/system.xml'
    if not x.exists(): x.write_text('<?xml version="1.0"?><ServerConfiguration xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><EnableUPnP>false</EnableUPnP><HttpServerPortNumber>18196</HttpServerPortNumber><PublicPort>18196</PublicPort><HttpsPortNumber>18920</HttpsPortNumber><EnableAutoUpdate>false</EnableAutoUpdate><EnableRemoteAccess>false</EnableRemoteAccess><ServerName>blank</ServerName></ServerConfiguration>',encoding='utf8')
    p=subprocess.Popen([str(EXE),'-programdata',str(D),'-noautorunwebapp'],stdout=open(H/'server.log','wb'),stderr=subprocess.STDOUT,creationflags=0x00004000|0x08000000)
    (H/'pid').write_text(str(p.pid)); end=time.time()+60
    while time.time()<end:
        try: print(call('GET','/System/Info/Public')); return
        except Exception: time.sleep(1)
    raise SystemExit('no answer')
def stop():
    pid=(H/'pid').read_text()
    subprocess.run(['powershell','-NoProfile','-Command',"Get-CimInstance Win32_Process -Filter 'ProcessId=%d or ParentProcessId=%d' | Where-Object { $_.CommandLine -like '*%s*' -or $_.CommandLine -like '*embytray*localhost:18196*' } | ForEach-Object { Stop-Process -Id $_.ProcessId }"%(int(pid),int(pid),D)],check=True)
if __name__=='__main__':
    if sys.argv[2:]==['stop']: stop(); sys.exit()
    H.mkdir(parents=True,exist_ok=True)
    media(); start(); f=H/'login.json'
    if not f.exists():
        w=secrets.token_hex(8); f.write_text(json.dumps({'user':'tester','word':w}))
        call('GET','/Startup/User'); call('POST','/Startup/User',{'Name':'tester','Password':w}); call('POST','/Startup/Complete')
    l=json.loads(f.read_text())
    a=call('POST','/Users/AuthenticateByName',{'Username':l['user'],'Pw':l['word']}); T=a['AccessToken']
    have={v['Name'] for v in call('GET','/Library/VirtualFolders',None,T)}
    for n,k in (('Movies','movies'),('Shows','tvshows'),('Photos','homevideos')):
        if n not in have: call('POST','/Library/VirtualFolders',{'Name':n,'CollectionType':k,'RefreshLibrary':True,'Paths':[str(M/n)],'LibraryOptions':{'EnableRealtimeMonitor':False,'EnablePhotos':True,'PathInfos':[{'Path':str(M/n)}],'EnableInternetProviders':False}},T)
    for i in range(30):
        c=call('GET','/Items/Counts',None,T); n=call('GET','/Users/%s/Items?Recursive=true&IncludeItemTypes=Movie,Episode,Photo,Series&Limit=50'%a['User']['Id'],None,T)
        if n['TotalRecordCount']>=11: break
        time.sleep(1)
    print(len(n['Items']),'items')
    print(';'.join(['emby','127.0.0.1','18196',l['user'],l['word']]))
