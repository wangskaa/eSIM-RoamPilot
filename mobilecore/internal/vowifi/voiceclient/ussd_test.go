package voiceclient

import (
	"strings"
	"testing"
)

func TestUSSDXMLBuildAndParse(t *testing.T) {
	raw, err := BuildUSSDXML("*#1345#")
	if err != nil {
		t.Fatalf("BuildUSSDXML failed: %v", err)
	}
	if !strings.Contains(string(raw), "<ussd-string>*#1345#</ussd-string>") {
		t.Fatalf("unexpected USSD XML: %s", string(raw))
	}

	text, lang, errCode, ok := ParseUSSDXML(raw)
	if !ok {
		t.Fatal("expected ParseUSSDXML to succeed")
	}
	if text != "*#1345#" || lang != "en" || errCode != "" {
		t.Fatalf("unexpected parsed fields: text=%q lang=%q err=%q", text, lang, errCode)
	}

	errXML := []byte(`<?xml version="1.0" encoding="UTF-8"?><ussd-data><error-code>34</error-code></ussd-data>`)
	text, _, errCode, ok = ParseUSSDXML(errXML)
	if !ok || errCode != "34" || text != "" {
		t.Fatalf("expected error-code 34, got ok=%v text=%q err=%q", ok, text, errCode)
	}
}
