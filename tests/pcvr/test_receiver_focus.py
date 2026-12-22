"""Exercise the Windows receiver on loopback without sending any LAN traffic."""
from pathlib import Path
import http.client
import json
import struct
import subprocess
import sys
import time


def verify(exe):
    with subprocess.Popen([exe],stdin=subprocess.PIPE,stdout=subprocess.PIPE,creationflags=subprocess.CREATE_NO_WINDOW) as p:
        def send(op,**args):
            data=json.dumps(dict(args,op=op)).encode()
            p.stdin.write(struct.pack("<I",len(data))+data)
            p.stdin.flush()
            n,=struct.unpack("<I",p.stdout.read(4))
            reply=json.loads(p.stdout.read(n))
            assert reply.get("success"),(op,reply)
            return reply

        def port():
            for _ in range(150):
                state=send("status")
                if state.get("port"): return state["port"]
                time.sleep(.04)
            raise AssertionError(state)

        def offer():
            for action,values in [("SetAVTransportURI","<CurrentURI>http://192.168.1.9/video.mp4</CurrentURI><CurrentURIMetaData/>"),("Play","<Speed>1</Speed>")]:
                ns="urn:schemas-upnp-org:service:AVTransport:1"
                body=(f'<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:{action} xmlns:u="{ns}"><InstanceID>0</InstanceID>{values}</u:{action}></s:Body></s:Envelope>')
                client=http.client.HTTPConnection("127.0.0.1",listen_port,timeout=5)
                client.request("POST","/AVTransport/control",body,{"SOAPAction":f'"{ns}#{action}"',"Content-Type":"text/xml"})
                reply=client.getresponse()
                data=reply.read()
                client.close()
                assert reply.status==200,(action,data[:480])
            token=send("status")["pending_token"]
            assert token>0 and send("accept",token=token)["token"]==token
            return token

        try:
            send("listen",enabled=True,focused=True,loopback=True)
            listen_port=port()
            active=offer()
            for _ in range(3):
                send("foreground",focused=False)
                state=send("status")
                assert not state["running"] and state["active_token"]==active
                send("foreground",focused=True)
                assert port()==listen_port and send("status")["active_token"]==active
            send("finish",token=active)
            assert offer()!=active
            send("listen",enabled=False)
            print("PCVR_DLNA three focus cycles, port, active token and second cast passed")
        finally:
            p.stdin.close()
            try: p.wait(timeout=6)
            except subprocess.TimeoutExpired: p.kill()


if __name__=="__main__":
    verify(Path(sys.argv[1]).resolve())
