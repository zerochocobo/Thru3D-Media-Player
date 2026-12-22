package main

import (
	"net"
	"testing"
)

func TestDeviceResponses(t *testing.T) {
	ip := net.ParseIP("192.168.1.45")
	if ssdpLocation(ip, "HTTP/1.1 200 OK\r\nLocation: http://192.168.1.45:8200/root.xml\r\n") == nil ||
		ssdpLocation(ip, "LOCATION: http://192.168.1.46/root.xml\n") != nil {
		t.Fatal("DLNA sender mismatch")
	}
	loop := net.ParseIP("127.0.0.1")
	if ssdpLocation(loop, "LOCATION: http://127.0.0.1:2869/upnphost/device.xml\r\n") == nil ||
		ssdpLocation(ip, "LOCATION: http://127.0.0.1:2869/upnphost/device.xml\r\n") != nil {
		t.Fatal("loopback description only from a loopback server")
	}
	answer := "<Envelope><Header><RelatesTo>abc</RelatesTo></Header><Body><ProbeMatches><ProbeMatch><Types>ws:Device pub:Computer</Types></ProbeMatch></ProbeMatches></Body></Envelope>"
	if !computerReply(answer, "abc") || computerReply(answer, "other") {
		t.Fatal("WS discovery response")
	}
}
