package imscore

import (
	"strings"
	"testing"
	"time"

	"github.com/emiago/sipgo/sip"
	"proletarius.local/core/internal/vowifi/voiceclient"
)

func TestFormatUSSDDialstringURIEscapesHashAndAddsPhoneContext(t *testing.T) {
	uri, err := formatUSSDDialstringURI("*#100#", "ims.mnc015.mcc234.3gppnetwork.org", "")
	if err != nil {
		t.Fatalf("formatUSSDDialstringURI failed: %v", err)
	}
	want := "sip:*%23100%23;phone-context=ims.mnc015.mcc234.3gppnetwork.org@ims.mnc015.mcc234.3gppnetwork.org;user=dialstring"
	if uri != want {
		t.Fatalf("got %q, want %q", uri, want)
	}
}

func TestExtractUSSDFromMultipartAndSinglePartBodies(t *testing.T) {
	xmlPayload, err := voiceclient.BuildUSSDXML("Your balance is GBP 10.00")
	if err != nil {
		t.Fatalf("BuildUSSDXML: %v", err)
	}
	ct, mpBody := buildMultipartUSSDBody([]byte("v=0\r\no=- 1 1 IN IP4 10.0.0.2\r\ns=-\r\nc=IN IP4 10.0.0.2\r\nt=0 0\r\n"), xmlPayload)
	text, lang, errCode, ok := extractUSSDFromSIPBody(ct, mpBody)
	if !ok || errCode != "" || lang != "en" || text != "Your balance is GBP 10.00" {
		t.Fatalf("unexpected multipart parse result: ok=%v text=%q lang=%q err=%q", ok, text, lang, errCode)
	}

	text2, _, _, ok2 := extractUSSDFromSIPBody(ussdMIMEContentType, xmlPayload)
	if !ok2 || text2 != "Your balance is GBP 10.00" {
		t.Fatalf("unexpected single-part parse result: ok=%v text=%q", ok2, text2)
	}
}

func TestFormatCarrierUSSDRejectionExplainsVodafoneUK(t *testing.T) {
	for _, code := range []int{404, 488, 606} {
		err := formatCarrierUSSDRejection(code, "Not Acceptable", "234", "15")
		if err == nil || !strings.Contains(err.Error(), "VOXI") {
			t.Fatalf("code %d unexpected error text: %v", code, err)
		}
	}
}

func TestDeliverPassiveUSSDNotificationToSMSInbox(t *testing.T) {
	xmlPayload, err := voiceclient.BuildUSSDXML("Welcome to UK roaming. Free incoming SMS active.")
	if err != nil {
		t.Fatalf("BuildUSSDXML: %v", err)
	}
	uri := sip.Uri{}
	if err := sip.ParseUri("sip:+447835389244@ims.mnc015.mcc234.3gppnetwork.org", &uri); err != nil {
		t.Fatalf("ParseUri: %v", err)
	}
	req := sip.NewRequest(sip.MESSAGE, uri)
	req.AppendHeader(sip.NewHeader("From", "<sip:ussd@ims.mnc015.mcc234.3gppnetwork.org>;tag=1234"))
	req.AppendHeader(sip.NewHeader("Content-Type", ussdMIMEContentType))
	req.SetBody(xmlPayload)

	var gotSender, gotText string
	cfg := Config{
		IncomingSMS: func(sender, content string, _ time.Time) error {
			gotSender = sender
			gotText = content
			return nil
		},
	}
	if !deliverPassiveUSSDNotification(cfg, req) {
		t.Fatal("expected deliverPassiveUSSDNotification to return true")
	}
	if gotSender != "USSD" || !strings.Contains(gotText, "Welcome to UK roaming") {
		t.Fatalf("unexpected passive USSD delivery: sender=%q text=%q", gotSender, gotText)
	}
}
