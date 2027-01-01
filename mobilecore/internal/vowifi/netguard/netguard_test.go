package netguard

import (
	"net"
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
		{"100.64.0.1", true},
		{"100.96.12.34", true},
		{"100.127.255.254", true},
		{"fc00::1234", true},
		{"fc00:0:0:1::1", true},
		{"fd00::1", true},
		{"fdff:ffff::1", true},
		{"100.63.255.254", false},
		{"100.128.0.1", false},
		{"198.20.0.1", false},
		{"88.82.13.40", false},
		{"2001:4860:4860::8888", false},
		{"fe80::1", false},
	}
	for _, tc := range cases {
		got := IsProxyFakeIP(net.ParseIP(tc.ip))
		if got != tc.want {
			t.Fatalf("IsProxyFakeIP(%q) = %v, want %v", tc.ip, got, tc.want)
		}
	}
	if IsProxyFakeIP(nil) {
		t.Fatal("IsProxyFakeIP(nil) = true, want false")
	}
}

func TestEndpointPinLocksRealNodeAndPreventsNatTPortDowngradeTo500(t *testing.T) {
	pin := &EndpointPin{Port: 500}

	// Synthetic IPv4/CGNAT/IPv6 Fake-IPs must never lock the endpoint.
	for _, fake := range []string{"198.18.0.55", "100.64.0.12", "fc00::abcd"} {
		if !pin.ObserveInbound(net.ParseIP(fake), 500, true) {
			t.Fatalf("pre-lock Fake-IP %s packet unexpectedly rejected", fake)
		}
		if pin.LockedIP != nil {
			t.Fatalf("Fake-IP %s must not lock endpoint: %v", fake, pin.LockedIP)
		}
	}

	// First real IKE_SA_INIT response on NAT-T 4500 locks IP and upgrades port.
	epdgNode1 := net.ParseIP("88.82.13.41")
	if !pin.ObserveInbound(epdgNode1, 4500, true) {
		t.Fatal("valid IKE_SA_INIT response rejected")
	}
	if !pin.LockedIP.Equal(epdgNode1) || pin.Port != 4500 {
		t.Fatalf("expected locked 88.82.13.41:4500, got %v:%d", pin.LockedIP, pin.Port)
	}

	// Late/duplicate IKE_SA_INIT retransmission arriving from port 500 MUST NOT
	// downgrade pin.Port back to 500 (which would strip the 4-byte Non-ESP Marker).
	_ = pin.ObserveInbound(epdgNode1, 500, true)
	if pin.Port != 4500 {
		t.Fatalf("NAT-T port was downgraded to %d by late port-500 packet", pin.Port)
	}

	// Sibling/spoofed IP must be rejected even on 4500.
	if pin.ObserveInbound(net.ParseIP("88.82.13.42"), 4500, true) {
		t.Fatal("mismatched ePDG node IP accepted after lock")
	}

	// Legitimate NAT rebinding drift (4500 -> 34500) on the locked IP still updates port,
	// and a late port-500 packet still cannot downgrade 34500 back to 500.
	if !pin.ObserveInbound(epdgNode1, 34500, false) {
		t.Fatal("NAT port drift on locked IP rejected")
	}
	if pin.Port != 34500 {
		t.Fatalf("expected NAT port drift to 34500, got %d", pin.Port)
	}
	_ = pin.ObserveInbound(epdgNode1, 500, true)
	if pin.Port != 34500 {
		t.Fatalf("NAT-mapped port 34500 was downgraded to %d by late port-500 packet", pin.Port)
	}
}
