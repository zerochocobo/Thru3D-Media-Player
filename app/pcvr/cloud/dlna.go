package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/xml"
	"fmt"
	"golang.org/x/net/ipv4"
	"io"
	"net"
	"net/http"
	"net/url"
	"path"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const directoryService = "urn:schemas-upnp-org:service:ContentDirectory:"

var upnpClient = &http.Client{Transport: &http.Transport{Proxy: nil, MaxIdleConnsPerHost: 2},
	Timeout: 9 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

func mediaEndpoint(base *url.URL, raw string) *url.URL {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil {
		return nil
	}
	if base != nil {
		u = base.ResolveReference(u)
	}
	if u.Scheme != "http" && u.Scheme != "https" || u.Hostname() == "" || u.User != nil || u.Fragment != "" {
		return nil
	}
	if base != nil && !strings.EqualFold(base.Hostname(), u.Hostname()) {
		return nil
	}
	return u
}

func fetchXML(ctx context.Context, endpoint *url.URL, service string, body []byte, out any) bool {
	method := "GET"
	if service != "" {
		method = "POST"
	}
	req, e := http.NewRequestWithContext(ctx, method, endpoint.String(), bytes.NewReader(body))
	if e != nil {
		return false
	}
	if service != "" {
		req.Header.Set("Content-Type", "text/xml; charset=utf-8")
		req.Header.Set("SOAPAction", strconv.Quote(service+"#Browse"))
	}
	r, e := upnpClient.Do(req)
	if e != nil {
		return false
	}
	defer r.Body.Close()
	if r.StatusCode != http.StatusOK {
		return false
	}
	b, e := io.ReadAll(io.LimitReader(r.Body, (8<<20)+1))
	return e == nil && len(b) <= 8<<20 && xml.Unmarshal(b, out) == nil
}

type upnpDevice struct {
	Name     string `xml:"friendlyName"`
	UDN      string `xml:"UDN"`
	Services []struct {
		Type    string `xml:"serviceType"`
		Control string `xml:"controlURL"`
	} `xml:"serviceList>service"`
	Children []upnpDevice `xml:"deviceList>device"`
}

func describe(ctx context.Context, endpoint *url.URL) obj {
	var root struct {
		Base   string     `xml:"URLBase"`
		Device upnpDevice `xml:"device"`
	}
	if !fetchXML(ctx, endpoint, "", nil, &root) {
		return nil
	}
	base := endpoint
	if root.Base != "" {
		base = mediaEndpoint(endpoint, root.Base)
		if base == nil {
			return nil
		}
	}
	devices := []upnpDevice{root.Device}
	for len(devices) > 0 {
		d := devices[0]
		devices = append(devices[1:], d.Children...)
		for _, s := range d.Services {
			if !strings.HasPrefix(s.Type, directoryService) || s.Control == "" {
				continue
			}
			if n, e := strconv.Atoi(strings.TrimPrefix(s.Type, directoryService)); e != nil || n < 1 {
				continue
			}
			control := mediaEndpoint(base, s.Control)
			if control == nil {
				continue
			}
			name := d.Name
			if name == "" {
				name = base.Host
			}
			key := d.UDN
			if key == "" {
				key = endpoint.String()
			}
			return obj{"id": fingerprint([]string{"dlna", key})[:32], "name": name, "location": endpoint.String(), "control_url": control.String(), "service_type": s.Type}
		}
	}
	return nil
}

// Windows uses the same standard MediaServer SSDP multicast as DlnaClient.
// Each multicast socket uses a local address and an explicit outbound adapter.
// Discard off-link senders and never follow a different host in LOCATION.
func multicast(ctx context.Context, port int, packets []string, receive func(net.IP, string)) {
	adapters, _ := net.Interfaces()
	var lock sync.Mutex
	var wg sync.WaitGroup
	deadline := time.Now().Add(2800 * time.Millisecond)
	for _, dev := range adapters {
		// WMPNetworkSvc can publish its dynamic description only on 127.0.0.1.
		// Windows does not necessarily mark that interface as multicast capable.
		loop := dev.Flags&net.FlagLoopback != 0
		if dev.Flags&net.FlagUp == 0 || (loop && port != 1900) || (!loop && dev.Flags&net.FlagMulticast == 0) {
			continue
		}
		addrs, _ := dev.Addrs()
		for _, addr := range addrs {
			subnet, ok := addr.(*net.IPNet)
			if !ok || subnet.IP.To4() == nil || !(subnet.IP.IsPrivate() || subnet.IP.IsLinkLocalUnicast() || loop && subnet.IP.IsLoopback()) {
				continue
			}
			wg.Add(1)
			go func() {
				defer wg.Done()
				c, err := net.ListenUDP("udp4", &net.UDPAddr{IP: subnet.IP})
				if err != nil {
					return
				}
				defer c.Close()
				pc := ipv4.NewPacketConn(c)
				if pc.SetMulticastInterface(&dev) != nil || pc.SetMulticastTTL(1) != nil {
					return
				}
				if port == 1900 {
					_ = pc.SetMulticastLoopback(true)
				}
				dest := &net.UDPAddr{IP: net.IPv4(239, 255, 255, 250), Port: port}
				next := time.Now()
				buf := make([]byte, 16384)
				for count := 0; count < 512 && ctx.Err() == nil && time.Now().Before(deadline); count++ {
					if !time.Now().Before(next) {
						for _, p := range packets {
							c.WriteToUDP([]byte(p), dest)
						}
						next = next.Add(1100 * time.Millisecond)
					}
					c.SetReadDeadline(time.Now().Add(220 * time.Millisecond))
					n, from, err := c.ReadFromUDP(buf)
					if err != nil {
						if e, ok := err.(net.Error); ok && e.Timeout() {
							continue
						}
						return
					}
					if !subnet.Contains(from.IP) || loop && !from.IP.IsLoopback() {
						continue
					}
					lock.Lock()
					receive(from.IP, string(buf[:n]))
					lock.Unlock()
				}
			}()
			break
		}
	}
	wg.Wait()
}

func computerReply(packet, probe string) bool {
	var reply struct {
		Relates string `xml:"Header>RelatesTo"`
		Matches []struct {
			Types string `xml:"Types"`
		} `xml:"Body>ProbeMatches>ProbeMatch"`
	}
	if xml.Unmarshal([]byte(packet), &reply) != nil || reply.Relates != probe {
		return false
	}
	for _, m := range reply.Matches {
		for _, t := range strings.Fields(m.Types) {
			if t == "Computer" || strings.HasSuffix(t, ":Computer") {
				return true
			}
		}
	}
	return false
}

func computers(ctx context.Context) obj {
	var nonce [16]byte
	rand.Read(nonce[:])
	id := fmt.Sprintf("urn:uuid:%x-%x-%x-%x-%x", nonce[:4], nonce[4:6], nonce[6:8], nonce[8:10], nonce[10:])
	packet := `<?xml version="1.0" encoding="utf-8"?><s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:a="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery"><s:Header><a:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</a:Action><a:MessageID>` + id + `</a:MessageID><a:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</a:To></s:Header><s:Body><d:Probe/></s:Body></s:Envelope>`
	hosts := []string{}
	seen := map[string]bool{}
	multicast(ctx, 3702, []string{packet}, func(ip net.IP, p string) {
		if len(hosts) < 64 && !seen[ip.String()] && computerReply(p, id) {
			hosts = append(hosts, ip.String())
			seen[ip.String()] = true
		}
	})
	return obj{"hosts": hosts}
}

func ssdpLocation(from net.IP, packet string) *url.URL {
	if !from.IsPrivate() && !from.IsLinkLocalUnicast() && !from.IsLoopback() {
		return nil
	}
	for _, line := range strings.Split(packet, "\n") {
		name, v, _ := strings.Cut(line, ":")
		if !strings.EqualFold(strings.TrimSpace(name), "location") {
			continue
		}
		u := mediaEndpoint(nil, v)
		if u != nil && net.ParseIP(u.Hostname()).Equal(from) {
			return u
		}
	}
	return nil
}

// Query loopback first. Some servers publish only on a LAN adapter, even
// when the player is on the same PC. Keep those replies first as well.
func localDLNA(ctx context.Context) []obj {
	ctx, cancel := context.WithTimeout(ctx, 900*time.Millisecond)
	defer cancel()
	out := make(chan obj, 5)
	for _, path := range []string{"8200/rootDesc.xml", "32469/DeviceDescription.xml", "8895/deviceDescription.xml", "8096/dlna/description.xml", "9000/DeviceDescription.xml"} {
		go func() { out <- describe(ctx, mediaEndpoint(nil, "http://127.0.0.1:"+path)) }()
	}
	local := []obj{}
	for range cap(out) {
		if row := <-out; row != nil {
			local = append(local, row)
		}
	}
	return local
}

func discover(ctx context.Context) obj {
	servers := localDLNA(ctx)
	local := map[string]bool{"127.0.0.1": true}
	if addresses, err := net.InterfaceAddrs(); err == nil {
		for _, addr := range addresses {
			if ip, ok := addr.(*net.IPNet); ok {
				local[ip.IP.String()] = true
			}
		}
	}
	seen := map[string]bool{}
	locations := []*url.URL{}
	packets := []string{}
	for _, target := range []string{"urn:schemas-upnp-org:device:MediaServer:1", directoryService + "1", "ssdp:all"} {
		packets = append(packets, "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: "+target+"\r\n\r\n")
	}
	multicast(ctx, 1900, packets, func(ip net.IP, p string) {
		if u := ssdpLocation(ip, p); u != nil && !seen[u.String()] && len(locations) < 48 {
			seen[u.String()] = true
			locations = append(locations, u)
		}
	})
	responses := make(chan obj, len(locations))
	deadline, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	for _, u := range locations {
		go func() { responses <- describe(deadline, u) }()
	}
	for range locations {
		if row := <-responses; row != nil {
			servers = append(servers, row)
		}
	}
	isLocal := func(item obj) bool {
		u := mediaEndpoint(nil, str(item, "location"))
		return u != nil && local[u.Hostname()]
	}
	sort.SliceStable(servers, func(i, j int) bool { return isLocal(servers[i]) && !isLocal(servers[j]) })
	unique := []obj{}
	keys := map[string]bool{}
	for _, row := range servers {
		key := str(row, "id")
		if isLocal(row) {
			u := mediaEndpoint(nil, str(row, "location"))
			key = "local:" + u.Port() + ":" + u.Path + ":" + str(row, "name")
		}
		if !keys[key] {
			unique = append(unique, row)
			keys[key] = true
		}
	}
	return obj{"servers": unique}
}

type didlItem struct {
	ID         string         `xml:"id,attr"`
	Children   string         `xml:"childCount,attr"`
	Title      string         `xml:"title"`
	Class      string         `xml:"class"`
	Art        []string       `xml:"albumArtURI"`
	Resources  []didlResource `xml:"res"`
	CaptionsEx []didlCaption  `xml:"CaptionInfoEx"`
	Captions   []didlCaption  `xml:"CaptionInfo"`
}

type didlResource struct {
	URL        string `xml:",chardata"`
	Size       int64  `xml:"size,attr"`
	Type       string `xml:"protocolInfo,attr"`
	Duration   string `xml:"duration,attr"`
	Resolution string `xml:"resolution,attr"`
	Language   string `xml:"lang,attr"`
	Beside     string `xml:"subtitleFileUri,attr"`
	BesideType string `xml:"subtitleFileType,attr"`
}

func (res didlResource) size() (w, h int) {
	if n, _ := fmt.Sscanf(res.Resolution, "%dx%d", &w, &h); n != 2 || w < 1 || h < 1 || w > 65536 || h > 65536 {
		return 0, 0
	}
	return
}

// The name the server's own address gives the file.
func (res didlResource) file() string {
	u, e := url.Parse(strings.TrimSpace(res.URL))
	if e != nil || strings.HasSuffix(u.Path, "/") {
		return ""
	}
	return path.Base("/" + u.Path)
}

func extension(name string) string { return strings.ToLower(strings.TrimPrefix(path.Ext(name), ".")) }

// The picture that stands for a folder, a film or a song. A folder and a picture take a small one only.
func (r didlItem) cover(base *url.URL, small bool) string {
	for _, art := range r.Art {
		if u := resourceEndpoint(base, strings.TrimSpace(art)); u != nil && strings.TrimSpace(art) != "" {
			return u.String()
		}
	}
	for _, res := range r.Resources {
		if !strings.Contains(strings.ToLower(res.Type), ":image/") {
			continue
		}
		w, h := res.size()
		_, profile, _ := strings.Cut(res.Type, "DLNA.ORG_PN=")
		thumb := strings.HasSuffix(strings.Split(profile, ";")[0], "_TN") || w > 0 && w <= 512 && h <= 512
		if u := resourceEndpoint(base, strings.TrimSpace(res.URL)); u != nil && (thumb || !small) {
			return u.String()
		}
	}
	return ""
}

// Which of an item's addresses is the file itself. "file": its name tells what it is.
func (r didlItem) choose(base *url.URL, documents map[string]bool) (chosen didlResource, address *url.URL, kind string) {
	area := -1
	for _, want := range []string{"video", "audio", "image"} {
		if strings.Contains(r.Class, "imageItem") && want != "image" || strings.Contains(r.Class, "audioItem") && want != "audio" {
			continue
		}
		for _, res := range r.Resources {
			u := resourceEndpoint(base, strings.TrimSpace(res.URL))
			proto := strings.ToLower(res.Type)
			generic := proto == "" || strings.Contains(proto, ":application/octet-stream:") || strings.Contains(proto, ":*:*:")
			fits := strings.Contains(proto, ":"+want+"/") && (want != "image" || strings.Contains(r.Class, "imageItem"))
			if u == nil || !fits && !(generic && strings.Contains(r.Class, want+"Item")) {
				continue
			}
			w, h := res.size()
			if address == nil || want == "image" && w*h > area {
				chosen, address, kind, area = res, u, want, w*h
			}
		}
		if address != nil {
			return
		}
	}
	if strings.Contains(r.Class, "imageItem") || strings.Contains(r.Class, "audioItem") || strings.Contains(r.Class, "videoItem") {
		return
	}
	for _, res := range r.Resources {
		if u := resourceEndpoint(base, strings.TrimSpace(res.URL)); u != nil && (documents[extension(res.file())] || documents[extension(r.Title)]) {
			return res, u, "file"
		}
	}
	return
}

type didlCaption struct {
	URL  string `xml:",chardata"`
	Type string `xml:"type,attr"`
}

func subtitleType(value string) string {
	switch strings.TrimSpace(strings.Split(strings.ToLower(value), ";")[0]) {
	case "srt", "application/x-subrip", "application/srt", "text/srt", "text/x-srt":
		return "srt"
	case "ass", "application/x-ass", "text/x-ass":
		return "ass"
	case "ssa", "application/x-ssa", "text/x-ssa":
		return "ssa"
	case "vtt", "text/vtt":
		return "vtt"
	}
	return ""
}

// What a server offers as subtitles of one film (DlnaClient.subtitles).
func captions(base *url.URL, r didlItem) []obj {
	found := []obj{}
	seen := map[string]bool{}
	add := func(raw, kind, language string) {
		u := resourceEndpoint(base, strings.TrimSpace(raw))
		if u == nil || len(found) >= 8 {
			return
		}
		name := path.Base(u.Path)
		ext := subtitleType(kind)
		if ext == "" {
			ext = subtitleType(strings.TrimPrefix(path.Ext(name), "."))
		}
		key := strings.ReplaceAll(u.String(), "mime=text/srt", "")
		if ext == "" || seen[strings.TrimRight(key, "?&")] {
			return
		}
		seen[strings.TrimRight(key, "?&")] = true
		title := strings.ToUpper(ext)
		if language != "" {
			title = language + " · " + title
		} else if len(name) > 1 {
			title = name
		}
		found = append(found, obj{"url": u.String(), "extension": ext, "title": title, "language": language})
	}
	for _, res := range r.Resources {
		mime := ""
		if parts := strings.Split(res.Type, ":"); len(parts) > 2 {
			mime = strings.ToLower(parts[2])
		}
		if subtitleType(mime) != "" || mime == "text/plain" || mime == "application/octet-stream" {
			add(res.URL, mime, res.Language)
		}
	}
	for _, c := range append(append([]didlCaption{}, r.CaptionsEx...), r.Captions...) {
		add(c.URL, c.Type, "")
	}
	for _, res := range r.Resources {
		add(res.Beside, res.BesideType, "")
	}
	return found
}

// Some MediaServers publish their other adapter in DIDL. Use the
// discovered server's host only, never credentials or the alternate host.
func resourceEndpoint(base *url.URL, raw string) *url.URL {
	if u := mediaEndpoint(base, raw); u != nil {
		return u
	}
	u := mediaEndpoint(nil, raw)
	if base == nil || u == nil || u.Scheme != base.Scheme || u.Port() != base.Port() {
		return nil
	}
	u.Host = base.Host
	return mediaEndpoint(base, u.String())
}

func resourceTime(value string) int64 {
	t := strings.Split(value, ":")
	if len(t) != 3 {
		return 0
	}
	h, e := strconv.ParseUint(t[0], 10, 16)
	m, f := strconv.ParseUint(t[1], 10, 8)
	s, g := strconv.ParseFloat(t[2], 64)
	if e != nil || f != nil || g != nil || m >= 60 || !(s >= 0 && s < 60) {
		return 0
	}
	return int64(h*3600+m*60)*1000 + int64(s*1000+.5)
}

func browseDLNA(ctx context.Context, base *url.URL, service, id string, single bool, documents map[string]bool, limit int, find string) obj {
	if id == "" || len(id) > 4096 || !strings.HasPrefix(service, directoryService) {
		return nil
	}
	if n, e := strconv.Atoi(strings.TrimPrefix(service, directoryService)); e != nil || n < 1 {
		return nil
	}
	var escaped bytes.Buffer
	xml.EscapeText(&escaped, []byte(id))
	flag := "BrowseDirectChildren"
	if single {
		flag = "BrowseMetadata"
	}
	rows := []obj{}
	seen := map[string]bool{}
	page := 128
	if limit > 0 {
		page = limit
	}
	for offset := 0; offset < 10000; {
		body := fmt.Sprintf(`<?xml version="1.0" encoding="utf-8"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:Browse xmlns:u="%s"><ObjectID>%s</ObjectID><BrowseFlag>%s</BrowseFlag><Filter>*</Filter><StartingIndex>%d</StartingIndex><RequestedCount>%d</RequestedCount><SortCriteria/></u:Browse></s:Body></s:Envelope>`, service, escaped.String(), flag, offset, page)
		var soap struct {
			Value struct {
				Result string
				Total  int `xml:"TotalMatches"`
			} `xml:"Body>BrowseResponse"`
		}
		if !fetchXML(ctx, base, service, []byte(body), &soap) {
			return nil
		}
		var doc struct {
			Folders []didlItem `xml:"container"`
			Files   []didlItem `xml:"item"`
		}
		if xml.Unmarshal([]byte(soap.Value.Result), &doc) != nil {
			return nil
		}
		count := len(doc.Folders) + len(doc.Files)
		for i, r := range append(doc.Folders, doc.Files...) {
			if r.ID == "" || seen[r.ID] || len(r.ID) > 4096 {
				continue
			}
			seen[r.ID] = true
			if i < len(doc.Folders) {
				row := obj{"id": r.ID, "title": r.Title, "container": true}
				if n, e := strconv.Atoi(r.Children); e == nil {
					row["child_count"] = n
				}
				if art := r.cover(base, true); art != "" {
					row["cover"] = art
				}
				rows = append(rows, row)
				continue
			}
			res, u, kind := r.choose(base, documents)
			if u == nil {
				continue
			}
			if single && r.ID == id || find != "" && r.ID == find {
				return obj{"url": u.String(), "kind": kind, "captions": captions(base, r)}
			}
			row := obj{"id": r.ID, "title": r.Title, "container": false, "size": res.Size, "kind": kind, "file": res.file()}
			if parts := strings.Split(strings.ToLower(res.Type), ":"); kind == "audio" && len(parts) > 2 {
				row["mime"] = strings.TrimSpace(strings.Split(parts[2], ";")[0])
			}
			if d := resourceTime(res.Duration); d > 0 {
				row["duration_ms"] = d
			}
			if w, h := res.size(); w > 0 {
				row["width"] = w
				row["height"] = h
			}
			if art := r.cover(base, kind == "image"); kind == "image" && art != "" && art != u.String() {
				row["thumbnail_uri"] = art
			} else if kind != "image" && art != "" {
				row["cover"] = art
			}
			rows = append(rows, row)
		}
		if single {
			return nil
		}
		offset += count
		if count == 0 || offset >= soap.Value.Total || limit > 0 {
			break
		}
	}
	return obj{"entries": rows}
}
func dlna(ctx context.Context, q obj) obj {
	ctx, cancel := context.WithTimeout(ctx, 24*time.Second)
	defer cancel()
	switch str(q, "action") {
	case "computers":
		return computers(ctx)
	case "discover":
		return discover(ctx)
	case "save":
		u := mediaEndpoint(nil, str(q, "location"))
		if u == nil {
			return nil
		}
		if u.Path != "" && u.Path != "/" {
			return describe(ctx, u)
		}
		for _, route := range []string{"/description.xml", "/rootDesc.xml", "/DeviceDescription.xml", "/", "/upnp/desc.xml"} {
			u.Path = route
			if server := describe(ctx, u); server != nil {
				return server
			}
		}
	case "browse", "stream":
		endpoint := mediaEndpoint(nil, str(q, "control_url"))
		if endpoint != nil {
			documents := map[string]bool{}
			if list, ok := q["documents"].([]any); ok {
				for _, ext := range list {
					documents[fmt.Sprint(ext)] = true
				}
			}
			service, id, parent := str(q, "service_type"), str(q, "object_id"), str(q, "parent_id")
			if q["action"] != "stream" {
				return browseDLNA(ctx, endpoint, service, id, false, documents, int(number(q, "limit")), "")
			}
			found := browseDLNA(ctx, endpoint, service, id, true, documents, 0, "")
			if found == nil && parent != "" && parent != id {
				// Some servers tell a file's address only in the list of its folder.
				if found = browseDLNA(ctx, endpoint, service, parent, false, documents, 0, id); found["url"] == nil {
					return nil
				}
			}
			return found
		}
	}
	return nil
}
