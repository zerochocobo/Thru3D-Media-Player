package main

import (
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestContentDirectory(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/description.xml", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, `<root><device><UDN>uuid:test</UDN><friendlyName>Fixture</friendlyName><serviceList><service><serviceType>%s1</serviceType><controlURL>/content</controlURL></service></serviceList></device></root>`, directoryService)
	})
	mux.HandleFunc("/content", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "POST" || r.Header.Get("SOAPAction") != "\""+directoryService+"1#Browse\"" {
			t.Error("not SOAP")
		}
		b, _ := io.ReadAll(r.Body)
		if !strings.Contains(string(b), "BrowseDirectChildren") && !strings.Contains(string(b), "a&amp;b") && !strings.Contains(string(b), ">book<") && !strings.Contains(string(b), ">silent<") {
			t.Error("object ID encoding")
		}
		fmt.Fprint(w, `<s:Envelope xmlns:s="x"><s:Body><u:BrowseResponse xmlns:u="y"><Result><![CDATA[<DIDL-Lite><container id="folder" childCount="3"><title>folder</title><upnp:albumArtURI xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">/folder.jpg</upnp:albumArtURI></container><item id="a&amp;b"><title>test</title><class>object.item.videoItem</class><res protocolInfo="http-get:*:image/jpeg:*">/cover.jpg</res><res duration="0:02:04.750" resolution="1920x1080" size="4096" protocolInfo="http-get:*:video/mp4:*" pv:subtitleFileUri="/subs/one.ass" pv:subtitleFileType="ASS" xmlns:pv="http://www.pv.com/pvns/">/movie.mp4</res><res protocolInfo="http-get:*:text/srt:*" xml:lang="zh">/captions/1</res><res protocolInfo="http-get:*:text/plain:*">/notes.txt</res><sec:CaptionInfoEx xmlns:sec="http://www.sec.co.kr/" sec:type="srt">/captions/1</sec:CaptionInfoEx></item><item id="p"><title>photo</title><class>object.item.imageItem</class><res resolution="160x120" protocolInfo="http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_TN">/small.jpg</res><res resolution="4000x3000" protocolInfo="http-get:*:image/jpeg:*">/image.jpg</res></item><item id="book"><title>A book</title><class>object.item</class><res protocolInfo="http-get:*:application/epub+zip:*">/files/one.EPUB?x=1</res></item><item id="other"><title>notes</title><class>object.item</class><res protocolInfo="http-get:*:text/plain:*">/files/notes.doc</res></item><item id="s"><title>song</title><class>object.item.audioItem</class><res protocolInfo="http-get:*:audio/mpeg:*">/song.mp3</res></item></DIDL-Lite>]]></Result><TotalMatches>6</TotalMatches></u:BrowseResponse></s:Body></s:Envelope>`)
	})
	server := httptest.NewServer(mux)
	defer server.Close()
	s := dlna(t.Context(), obj{"action": "save", "location": server.URL})
	if s["name"] != "Fixture" {
		t.Fatal("DLNA description")
	}
	s["action"] = "browse"
	s["object_id"] = "0"
	s["documents"] = []any{"epub"}
	rows := dlna(t.Context(), s)
	if len(rows["entries"].([]obj)) != 5 || strings.Contains(marshal(rows), "/movie.mp4") {
		t.Fatal("DIDL projection")
	}
	items := rows["entries"].([]obj)
	if items[1]["duration_ms"] != int64(124750) || items[1]["height"] != 1080 || items[2]["kind"] != "image" || items[4]["kind"] != "audio" {
		t.Fatal("DIDL fields")
	}
	if items[0]["cover"] != server.URL+"/folder.jpg" || items[0]["child_count"] != 3 || items[1]["cover"] != server.URL+"/cover.jpg" ||
		items[2]["thumbnail_uri"] != server.URL+"/small.jpg" || items[2]["width"] != 4000 ||
		items[3]["kind"] != "file" || items[3]["file"] != "one.EPUB" || items[4]["mime"] != "audio/mpeg" {
		t.Fatal("covers and documents ", marshal(rows))
	}
	base := mediaEndpoint(nil, "http://192.168.0.32:7000/list")
	if resourceEndpoint(base, "http://10.0.0.2:7000/a.mp4").String() != "http://192.168.0.32:7000/a.mp4" ||
		resourceEndpoint(base, "http://10.0.0.2:1111/a.mp4") != nil {
		t.Fatal("resource host")
	}
	s["action"] = "stream"
	s["object_id"] = "a&b"
	film := dlna(t.Context(), s)
	if film["url"] != server.URL+"/movie.mp4" {
		t.Fatal("metadata")
	}
	beside := film["captions"].([]obj)
	if len(beside) != 2 || beside[0]["url"] != server.URL+"/captions/1" || beside[0]["title"] != "zh · SRT" ||
		beside[1]["extension"] != "ass" || beside[1]["title"] != "one.ass" {
		t.Fatal("subtitles ", beside)
	}
	s["object_id"] = "book"
	if dlna(t.Context(), s)["url"] != server.URL+"/files/one.EPUB?x=1" {
		t.Fatal("a book's address")
	}
	s["object_id"], s["parent_id"] = "silent", "0"
	if dlna(t.Context(), s) != nil {
		t.Fatal("nothing of that name in its folder")
	}
	if mediaEndpoint(mediaEndpoint(nil, server.URL), "http://other.invalid/file") != nil {
		t.Fatal("foreign resource")
	}
}
