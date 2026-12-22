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
		if !strings.Contains(string(b), "BrowseDirectChildren") && !strings.Contains(string(b), "a&amp;b") {
			t.Error("object ID encoding")
		}
		fmt.Fprint(w, `<s:Envelope xmlns:s="x"><s:Body><u:BrowseResponse xmlns:u="y"><Result><![CDATA[<DIDL-Lite><container id="folder"><title>folder</title></container><item id="a&amp;b"><title>test</title><class>object.item.videoItem</class><res protocolInfo="http-get:*:image/jpeg:*">/cover.jpg</res><res duration="0:02:04.750" resolution="1920x1080" size="4096" protocolInfo="http-get:*:video/mp4:*">/movie.mp4</res></item><item id="p"><title>photo</title><class>object.item.imageItem</class><res protocolInfo="http-get:*:image/jpeg:*">/image.jpg</res></item><item id="s"><title>song</title><class>object.item.audioItem</class><res protocolInfo="http-get:*:audio/mpeg:*">/song.mp3</res></item></DIDL-Lite>]]></Result><TotalMatches>4</TotalMatches></u:BrowseResponse></s:Body></s:Envelope>`)
	})
	server := httptest.NewServer(mux)
	defer server.Close()
	s := dlna(t.Context(), obj{"action": "save", "location": server.URL})
	if s["name"] != "Fixture" {
		t.Fatal("DLNA description")
	}
	s["action"] = "browse"
	s["object_id"] = "0"
	rows := dlna(t.Context(), s)
	if len(rows["entries"].([]obj)) != 4 || strings.Contains(marshal(rows), server.URL) {
		t.Fatal("DIDL projection")
	}
	items := rows["entries"].([]obj)
	if items[1]["duration_ms"] != int64(124750) || items[1]["height"] != 1080 || items[2]["kind"] != "image" || items[3]["kind"] != "audio" {
		t.Fatal("DIDL fields")
	}
	base := mediaEndpoint(nil, "http://192.168.0.32:7000/list")
	if resourceEndpoint(base, "http://10.0.0.2:7000/a.mp4").String() != "http://192.168.0.32:7000/a.mp4" ||
		resourceEndpoint(base, "http://10.0.0.2:1111/a.mp4") != nil {
		t.Fatal("resource host")
	}
	s["action"] = "stream"
	s["object_id"] = "a&b"
	if dlna(t.Context(), s)["url"] != server.URL+"/movie.mp4" {
		t.Fatal("metadata")
	}
	if mediaEndpoint(mediaEndpoint(nil, server.URL), "http://other.invalid/file") != nil {
		t.Fatal("foreign resource")
	}
}
