package mobilecore

import (
	"net"
	"testing"
)

func TestProxyTransportLocksFirstRealEPDGIPAndRejectsSpoofedOrFakeIP(t *testing.T) {
	tr := &proxyTransport{
		host: "epdg.epc.mnc015.mcc234.pub.3gppnetwork.org",
		port: 500,
	}
	if tr.RemoteIP() != nil {
		t.Fatalf("expected unlocked domain RemoteIP to be nil, got %v", tr.RemoteIP())
	}

	// Synthetic Fake-IP must never lock the session onto a TUN virtual address.
	if !tr.observeInboundEndpoint(net.ParseIP("198.18.0.55"), 500, true) {
		t.Fatal("Fake-IP inbound packet unexpectedly dropped before lock")
	}
	if tr.RemoteIP() != nil {
		t.Fatalf("Fake-IP must not lock RemoteIP: %v", tr.RemoteIP())
	}

	// Non-IKE stray packet before handshake must not lock the session.
	if !tr.observeInboundEndpoint(net.ParseIP("88.82.13.40"), 500, false) {
		t.Fatal("pre-lock packet rejected")
	}
	if tr.RemoteIP() != nil {
		t.Fatalf("non-IKE packet must not lock RemoteIP: %v", tr.RemoteIP())
	}

	// First real IKE_SA_INIT response locks onto the answering ePDG cluster node.
	epdgNode1 := net.ParseIP("88.82.13.41")
	if !tr.observeInboundEndpoint(epdgNode1, 4500, true) {
		t.Fatal("valid IKE_SA_INIT response rejected")
	}
	if got := tr.RemoteIP(); got == nil || !got.Equal(epdgNode1) {
		t.Fatalf("expected locked RemoteIP %s, got %v", epdgNode1, got)
	}
	if tr.RemotePort() != 4500 {
		t.Fatalf("expected RemotePort 4500, got %d", tr.RemotePort())
	}
	if got := tr.RemoteAddrString(); got != "88.82.13.41:4500" {
		t.Fatalf("unexpected RemoteAddrString %q", got)
	}

	// Subsequent packet from a different IP (spoofed or sibling node) must be rejected.
	if tr.observeInboundEndpoint(net.ParseIP("88.82.13.42"), 4500, true) {
		t.Fatal("spoofed or mismatched ePDG node IP was accepted after lock")
	}

	// NAT-mapped port drift from the SAME locked ePDG IP updates the remote port.
	if !tr.observeInboundEndpoint(epdgNode1, 34500, false) {
		t.Fatal("locked ePDG IP packet rejected on NAT port drift")
	}
	if tr.RemotePort() != 34500 {
		t.Fatalf("expected NAT port drift update to 34500, got %d", tr.RemotePort())
	}

	// Late port-500 retransmission must never downgrade NAT-T port back to 500.
	_ = tr.observeInboundEndpoint(epdgNode1, 500, true)
	if tr.RemotePort() != 34500 {
		t.Fatalf("expected NAT-T port 34500 to resist port-500 downgrade, got %d", tr.RemotePort())
	}
}
