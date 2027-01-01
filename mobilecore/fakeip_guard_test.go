package mobilecore

import (
	"context"
	"encoding/hex"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestIsProxyFakeIP(t *testing.T) {
	cases := []struct {
		ip   string
		want bool
	}{
		{"198.18.0.15", true},
		{"198.19.255.254", true},
		{"28.0.0.12", true},
		{"100.64.0.12", true},
		{"100.127.255.254", true},
		{"fc00::1234", true},
		{"fd00::1", true},
		{"100.128.0.1", false},
		{"198.20.0.1", false},
		{"88.82.13.40", false},
		{"2001:db8::1", false},
	}
	for _, tc := range cases {
		got := isProxyFakeIP(net.ParseIP(tc.ip))
		if got != tc.want {
			t.Fatalf("isProxyFakeIP(%q) = %v, want %v", tc.ip, got, tc.want)
		}
	}
}

func TestResolveEPDGViaDoHFiltersFakeAndPrivateAnswers(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/dns-json")
		_, _ = w.Write([]byte(`{"Answer":[{"type":1,"data":"198.18.0.99"},{"type":1,"data":"127.0.0.1"},{"type":1,"data":"88.82.13.40"}]}`))
	}))
	defer srv.Close()

	ip, err := resolveEPDGViaDoH(
		context.Background(),
		"epdg.epc.mnc015.mcc234.pub.3gppnetwork.org",
		"ipv4",
		[]string{srv.URL},
	)
	if err != nil {
		t.Fatalf("resolveEPDGViaDoH failed: %v", err)
	}
	if !ip.Equal(net.ParseIP("88.82.13.40")) {
		t.Fatalf("expected real public IP 88.82.13.40, got %v", ip)
	}
}

func TestDecorateFakeIPTimeoutError(t *testing.T) {
	orig := errors.New("IKE authentication timed out (stage=transport, limit=90s)")
	decorated := decorateFakeIPTimeoutError(
		orig,
		"epdg.epc.mnc015.mcc234.pub.3gppnetwork.org:500",
		"198.18.0.42",
	)
	if decorated == nil || !strings.Contains(decorated.Error(), "198.18.0.42") || !strings.Contains(decorated.Error(), "Fake-IP") {
		t.Fatalf("expected Fake-IP diagnostic, got: %v", decorated)
	}
}

func TestParseRFC8484AnswersDecodesVodafoneDeCompressedCnameAndARecords(t *testing.T) {
	q, err := buildRFC8484Query("epdg.epc.mnc002.mcc262.pub.3gppnetwork.org", 1)
	if err != nil || len(q) < 33 {
		t.Fatalf("buildRFC8484Query failed: %v", err)
	}
	if q[11] != 0x01 || q[len(q)-2] != 88 || q[len(q)-1] != 134 {
		t.Fatalf("expected ARCOUNT=1 with DE /16 ECS 88.134, got header=%x tail=%x", q[:12], q[len(q)-6:])
	}
	if len(defaultRegionalWireDoHEndpoints) == 0 || !strings.HasPrefix(defaultRegionalWireDoHEndpoints[0], "https://1.12.12.12/") {
		t.Fatalf("expected IP-literal DNSPod DoH primary endpoint, got: %v", defaultRegionalWireDoHEndpoints)
	}
	rawHex := "123481800001000300000000046570646703657063066d6e63303032066d" +
		"6363323632037075620b336770706e6574776f726b036f72670000010001" +
		"c00c000500010000001e001e0465706467036570630464727a310b766f64" +
		"61666f6e652d697002646500c048000100010000001e00048b0775a9c048" +
		"000100010000001e00048b0775a8"
	pkt, err := hex.DecodeString(rawHex)
	if err != nil {
		t.Fatalf("hex decode failed: %v", err)
	}
	ips := parseRFC8484Answers(pkt, 1)
	if len(ips) != 2 || !ips[0].Equal(net.ParseIP("139.7.117.169")) || !ips[1].Equal(net.ParseIP("139.7.117.168")) {
		t.Fatalf("unexpected decoded Vodafone DE ePDG IPs: %v", ips)
	}
}
