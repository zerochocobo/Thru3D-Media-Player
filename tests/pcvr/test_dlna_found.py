"""test_dlna_found.py SERVICE_PROGRAM: a sender on the network finds the player and reads its description.
By hand only: it listens on the real network, so Windows may ask about its firewall for a program it has not seen."""
import json,re,socket,struct,subprocess,sys,time,urllib.request

child = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE, stdout=subprocess.PIPE)


def ask(**message):
    raw = json.dumps(message).encode()
    child.stdin.write(struct.pack("<I", len(raw)) + raw)
    child.stdin.flush()
    return json.loads(child.stdout.read(struct.unpack("<I", child.stdout.read(4))[0]))


try:
    ask(op="listen", enabled=True, focused=True, uuid="12345678-1234-4234-8234-123456789012", port=0)
    end = time.monotonic() + 8
    while True:
        state = ask(op="status")
        if state["running"] and state["port"]:
            break
        if state["error"] or time.monotonic() > end:
            sys.exit("Not receiving: " + str(state))
        time.sleep(.1)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
        sender.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(state["address"]))
        sender.bind((state["address"], 0))
        sender.settimeout(3)
        kind = "urn:schemas-upnp-org:device:MediaRenderer:1"
        sender.sendto(('M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 1\r\nST: ' + kind + "\r\n\r\n").encode(),
                      ("239.255.255.250", 1900))
        while True:
            answer = sender.recvfrom(4096)[0].decode()
            if "12345678-1234" in answer:
                break
    place = re.search(r"(?im)^location: (\S+)", answer).group(1)
    page = urllib.request.build_opener(urllib.request.ProxyHandler({})).open(place, timeout=5).read().decode()
    assert kind in page and "Thru3D" in page, page[:300]
    time.sleep(1.5)
    assert ask(op="status")["running"]
    ask(op="listen", enabled=False)
    print("PCVR_DLNA_FOUND_OK")
finally:
    child.stdin.close()
    child.wait(10)
