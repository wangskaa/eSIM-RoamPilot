package mobilecore

import (
	"errors"
	"net"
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
