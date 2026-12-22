package cloudcore

import (
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"testing"
)

func TestCloudReadDiagnosticsKeepOnlyBoundedNonAddressMessages(t *testing.T) {
	ConfigureReadDiagnostics(true)
	t.Cleanup(func() { ConfigureReadDiagnostics(false) })
	for _, tc := range []struct{ body, reason, message string }{
		{`{"message":"no cookie value"}`, "cdn_cookie_missing", "no cookie value"},
		{`{"message":"no user-agent"}`, "cdn_ua_missing", "no user-agent"},
		{`{"message":"expired url"}`, "cdn_expired", "expired url"},
		{`{"message":"115 pmt 3-2"}`, "cdn_connections_limited", "115 pmt 3-2"},
		{`{"message":"115 pmt 4-2"}`, "cdn_connections_limited", "115 pmt 4-2"},
		{`{"message":"https://private.invalid/movie?token=secret"}`, "upstream_error", ""},
		{`{"message":"/private/film.mp4"}`, "upstream_error", ""},
		{`{"message":"Cookie:secret"}`, "upstream_error", ""},
		{`<html>private body</html>`, "upstream_error", ""},
	} {
		reason, message := readDenial(errors.New("http request [https://private.invalid/?secret] failure,status:403 response:" + tc.body))
		if reason != tc.reason || message != tc.message {
			t.Fatal(reason, message)
		}
		recordReadDiagnostic(403, reason, message, true)
	}
	for i := 0; i < 10; i++ {
		recordReadDiagnostic(403, "cdn_cookie_missing", "no cookie value", true)
	}
	items := readDiagnosticSnapshot()
	if len(items) != 8 {
		t.Fatal("unbounded read diagnostic", len(items))
	}
	raw, _ := json.Marshal(items)
	for _, private := range []string{"private", "secret", "http://", "https://", ".mp4"} {
		if strings.Contains(string(raw), private) {
			t.Fatal("private read material escaped")
		}
	}
	ConfigureReadDiagnostics(false)
	recordReadDiagnostic(403, "cdn_cookie_missing", "no cookie value", true)
	if len(readDiagnosticSnapshot()) != 0 {
		t.Fatal("disabled diagnostics retained a message")
	}
}

func TestRefusalCodeKeepsTheProvidersCodeAndNothingBesideIt(t *testing.T) {
	for body, want := range map[string]string{
		`<?xml version="1.0"?><Error><Code>AccessDenied</Code><Message>Request has expired.</Message><HostId>private.invalid</HostId><EC>0003-00000903</EC></Error>`: "AccessDenied/0003-00000903",
		`<Error><Code>SignatureDoesNotMatch</Code><StringToSign>GET /private</StringToSign></Error>`:                                                                 "SignatureDoesNotMatch",
		`{"code":"ExceedMaxConcurrency","message":"private"}`:                                                                                                        "ExceedMaxConcurrency",
		`<Error><Code>/private/film.mp4</Code></Error>`:                                                                                                              "xml",
		`{"code":43010,"message":"private"}`:                                                                                                                         "json",
		`<!DOCTYPE HTML><HTML>private</HTML>`:                                                                                                                        "html",
		`private words`:                                                                                                                                              "text",
		``:                                                                                                                                                           "empty",
	} {
		if got := refusalCode(errors.New("http request [https://private.invalid/?secret] failure,status:403 response:" + body)); got != want {
			t.Fatal(got, want)
		}
	}
	if refusalCode(errors.New("dial tcp: private.invalid")) != "" {
		t.Fatal("an answer that never came has no code")
	}
}

func TestPlaybackReadsCountOthersAndTheLastDeliveredEnd(t *testing.T) {
	mount := "/reads-" + t.Name()
	first := beginPlaybackRead(mount)
	second := beginPlaybackRead(mount)
	if others, idle := second.others(); others != 1 || idle != -1 {
		t.Fatal("other read not counted", others, idle)
	}
	first.delivered = true
	first.end()
	first.end() // Once only.
	if others, idle := second.others(); others != 0 || idle < 0 {
		t.Fatal("delivered end not recorded", others, idle)
	}
	refused := beginPlaybackRead(mount)
	ended := playbackReads.ended[mount]
	refused.end() // A refused read neither stays counted nor becomes the last delivered end.
	if playbackReads.ended[mount] != ended || playbackReads.active[mount] != 1 {
		t.Fatal("refused read moved the counts")
	}
	second.end()
	if _, ok := playbackReads.active[mount]; ok {
		t.Fatal("finished mount kept a count")
	}
	probe := beginPlaybackRead(mount)
	defer probe.end()
	if got := connectionsDetail("115 pmt 3-2", probe); !regexp.MustCompile(`^pmt=3-2 active=0 idle_ms=[0-9]+$`).MatchString(got) {
		t.Fatal(got)
	}
	if got := connectionsDetail("https://private.invalid/pmt 3-2", probe); !regexp.MustCompile(`^active=0 idle_ms=[0-9]+$`).MatchString(got) {
		t.Fatal(got)
	}
}
