// Package netguard contains pure standard-library Fake-IP detection and
// SOCKS5/ePDG endpoint-pinning state machines shared across platforms.
package netguard

import "net"

// IsProxyFakeIP returns true when ip belongs to a synthetic Fake-IP range
// commonly injected by Clash / Mihomo / Surge / Shadowrocket / sing-box TUN
// DNS interceptors:
//   - 198.18.0.0/15 (RFC 2544 benchmark IPv4 Fake-IP default)
//   - 28.0.0.0/8 (legacy Clash IPv4 Fake-IP range)
//   - 100.64.0.0/10 (RFC 6598 CGNAT IPv4 Fake-IP range; never a public ePDG)
//   - fc00::/7 (RFC 4193 Unique Local IPv6, covering sing-box/Mihomo fc00::/18 & fd00::/8)
func IsProxyFakeIP(ip net.IP) bool {
	if ip == nil {
		return false
	}
	if ip4 := ip.To4(); ip4 != nil {
		if ip4[0] == 198 && (ip4[1] == 18 || ip4[1] == 19) {
			return true
		}
		if ip4[0] == 28 {
			return true
		}
		if ip4[0] == 100 && (ip4[1]&0xC0) == 64 {
			return true
		}
		return false
	}
	if ip16 := ip.To16(); ip16 != nil {
		if (ip16[0] & 0xFE) == 0xFC {
			return true
		}
	}
	return false
}

// EndpointPin tracks the pinned ePDG cluster node IP and active remote UDP port
// across IKE_SA_INIT -> NAT-T 4500 -> ESP transitions.
type EndpointPin struct {
	LockedIP net.IP
	Port     int
}

// ObserveInbound validates and updates the pinned endpoint from an inbound packet.
func (p *EndpointPin) ObserveInbound(srcIP net.IP, inboundPort int, isIKE bool) bool {
	var accept bool
	p.LockedIP, p.Port, accept = ObserveInboundEndpoint(
		p.LockedIP,
		p.Port,
		srcIP,
		inboundPort,
		isIKE,
	)
	return accept
}

// ObserveInboundEndpoint pins the session to the first real answering IKE ePDG
// node IP, rejects packets from mismatched IPs thereafter, and prevents late
// port-500 retransmissions from downgrading a session that has already moved
// onto NAT-T (4500 or a NAT-mapped port).
func ObserveInboundEndpoint(
	lockedIP net.IP,
	currentPort int,
	srcIP net.IP,
	inboundPort int,
	isIKE bool,
) (nextLockedIP net.IP, nextPort int, accept bool) {
	nextLockedIP = lockedIP
	nextPort = currentPort

	if nextLockedIP != nil {
		if srcIP != nil && !nextLockedIP.Equal(srcIP) {
			return nextLockedIP, nextPort, false
		}
	} else if isIKE && srcIP != nil && !srcIP.IsUnspecified() && !IsProxyFakeIP(srcIP) {
		nextLockedIP = append(net.IP(nil), srcIP...)
	}

	if inboundPort > 0 && inboundPort <= 65535 {
		isNatTDowngradeTo500 := currentPort != 0 && currentPort != 500 && inboundPort == 500
		if !isNatTDowngradeTo500 {
			nextPort = inboundPort
		}
	}
	return nextLockedIP, nextPort, true
}
