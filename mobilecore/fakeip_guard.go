package mobilecore

import (
	"context"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/1239t/swu-go/pkg/ipsec"
	"github.com/1239t/swu-go/pkg/swu"
)

var defaultDoHEndpoints = []string{
	"https://223.5.5.5/resolve",
	"https://1.1.1.1/dns-query",
	"https://dns.google/resolve",
}

// RFC 8484 wire-format DoH resolvers supporting RFC 7871 EDNS0 Client Subnet
// (including domestic IP-literal DNSPod Anycast 1.12.12.12 / 120.53.53.53,
// which avoid GFW TLS SNI resets on direct CN Wi-Fi while resolving Geo-DNS
// carriers such as Vodafone Germany 262-02 -> 139.7.117.169/170).
var defaultRegionalWireDoHEndpoints = []string{
	"https://1.12.12.12/dns-query",
	"https://120.53.53.53/dns-query",
	"https://doh.ffmuc.net/dns-query",
	"https://dnsforge.de/dns-query",
}

func ecsIPv4PrefixForHost(host string) []byte {
	lower := strings.ToLower(host)
	idx := strings.Index(lower, ".mcc")
	if idx < 0 || idx+8 > len(lower) || lower[idx+7] != '.' {
		return nil
	}
	mcc := lower[idx+4 : idx+7]
	switch mcc {
	case "262":
		return []byte{88, 134} // Germany
	case "234", "235":
		return []byte{82, 132} // UK
	case "208":
		return []byte{80, 12} // France
	case "204":
		return []byte{62, 140} // Netherlands
	case "222":
		return []byte{83, 224} // Italy
	case "214":
		return []byte{88, 1} // Spain
	case "228":
		return []byte{178, 192} // Switzerland
	case "232":
		return []byte{77, 116} // Austria
	case "206":
		return []byte{81, 240} // Belgium
	case "240":
		return []byte{90, 224} // Sweden
	case "238":
		return []byte{80, 62} // Denmark
	case "242":
		return []byte{88, 88} // Norway
	case "244":
		return []byte{91, 152} // Finland
	case "260":
		return []byte{83, 8} // Poland
	case "268":
		return []byte{85, 240} // Portugal
	case "272":
		return []byte{86, 40} // Ireland
	case "202":
		return []byte{94, 64} // Greece
	case "230":
		return []byte{89, 24} // Czechia
	case "216":
		return []byte{84, 0} // Hungary
	case "226":
		return []byte{86, 120} // Romania
	case "248":
		return []byte{90, 190} // Estonia
	case "310", "311", "312":
		return []byte{172, 56} // USA
	case "302":
		return []byte{24, 114} // Canada
	case "454":
		return []byte{14, 136} // Hong Kong
	case "455":
		return []byte{202, 175} // Macau
	case "466":
		return []byte{111, 240} // Taiwan
	case "525":
		return []byte{116, 14} // Singapore
	case "440", "441":
		return []byte{126, 0} // Japan
	case "450":
		return []byte{175, 223} // South Korea
	case "505":
		return []byte{1, 128} // Australia
	case "530":
		return []byte{122, 56} // New Zealand
	case "502":
		return []byte{121, 120} // Malaysia
	case "520":
		return []byte{49, 228} // Thailand
	case "515":
		return []byte{112, 198} // Philippines
	case "510":
		return []byte{36, 64} // Indonesia
	default:
		return nil
	}
}

// isProxyFakeIP returns true when ip belongs to a synthetic Fake-IP range
// commonly injected by Clash / Mihomo / Surge / Shadowrocket / Sing-box TUN
// DNS interceptors (RFC 2544 198.18.0.0/15 or 28.0.0.0/8).
func isProxyFakeIP(ip net.IP) bool {
	ip4 := ip.To4()
	if ip4 == nil {
		return false
	}
	if ip4[0] == 198 && (ip4[1] == 18 || ip4[1] == 19) {
		return true
	}
	if ip4[0] == 28 {
		return true
	}
	return false
}

func isUsablePublicEPDGIP(ip net.IP) bool {
	if ip == nil || ip.IsUnspecified() || ip.IsLoopback() || ip.IsMulticast() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() || ip.IsPrivate() {
		return false
	}
	return !isProxyFakeIP(ip)
}

func extractEPDGHost(epdg string) string {
	trimmed := strings.TrimSpace(epdg)
	if trimmed == "" {
		return ""
	}
	if host, _, err := net.SplitHostPort(trimmed); err == nil {
		return strings.TrimSpace(host)
	}
	return strings.Trim(trimmed, "[]")
}

// resolveEPDGViaDoH queries public JSON DoH resolvers for real A/AAAA records
// when system DNS is hijacked by a TUN Fake-IP interceptor, without mutating
// effective.EPDG or RemoteCertificateHostname.
func resolveEPDGViaDoH(ctx context.Context, host, ipStack string, endpoints []string) (net.IP, error) {
	host = strings.TrimSuffix(strings.TrimSpace(host), ".")
	if host == "" {
		return nil, fmt.Errorf("empty ePDG hostname")
	}
	if ip := net.ParseIP(host); ip != nil {
		if isUsablePublicEPDGIP(ip) {
			return ip, nil
		}
		return nil, fmt.Errorf("unusable ePDG literal IP %s", ip)
	}
	useDefaultWireFallback := len(endpoints) == 0
	if len(endpoints) == 0 {
		endpoints = defaultDoHEndpoints
	}
	types := []string{"A", "AAAA"}
	if strings.EqualFold(ipStack, "ipv6") {
		types = []string{"AAAA", "A"}
	} else if strings.EqualFold(ipStack, "ipv4") {
		types = []string{"A"}
	}
	client := &http.Client{Timeout: 2500 * time.Millisecond}
	preferWireEcs := useDefaultWireFallback && ecsIPv4PrefixForHost(host) != nil

	queryWireEndpoints := func(wantType uint16, wireEndpoints []string) net.IP {
		queryPkt, err := buildRFC8484Query(host, wantType)
		if err != nil {
			return nil
		}
		b64 := base64.RawURLEncoding.EncodeToString(queryPkt)
		for _, base := range wireEndpoints {
			reqCtx, cancel := context.WithTimeout(ctx, 2500*time.Millisecond)
			sep := "?"
			if strings.Contains(base, "?") {
				sep = "&"
			}
			req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, base+sep+"dns="+b64, nil)
			if err != nil {
				cancel()
				continue
			}
			req.Header.Set("Accept", "application/dns-message")
			resp, err := client.Do(req)
			if err != nil {
				cancel()
				continue
			}
			raw, readErr := io.ReadAll(io.LimitReader(resp.Body, 4096))
			_ = resp.Body.Close()
			cancel()
			if readErr != nil || resp.StatusCode != http.StatusOK {
				continue
			}
			for _, ip := range parseRFC8484Answers(raw, wantType) {
				if isUsablePublicEPDGIP(ip) {
					return ip
				}
			}
		}
		return nil
	}

	for _, qtype := range types {
		wantType := uint16(1)
		if qtype == "AAAA" {
			wantType = 28
		}
		if preferWireEcs {
			if ip := queryWireEndpoints(wantType, defaultRegionalWireDoHEndpoints); ip != nil {
				return ip, nil
			}
		}
		for _, base := range endpoints {
			reqCtx, cancel := context.WithTimeout(ctx, 2500*time.Millisecond)
			sep := "?"
			if strings.Contains(base, "?") {
				sep = "&"
			}
			reqURL := base + sep + "name=" + url.QueryEscape(host) + "&type=" + qtype
			req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, reqURL, nil)
			if err != nil {
				cancel()
				continue
			}
			req.Header.Set("Accept", "application/dns-json")
			resp, err := client.Do(req)
			if err != nil {
				cancel()
				continue
			}
			var payload struct {
				Answer []struct {
					Type int    `json:"type"`
					Data string `json:"data"`
				} `json:"Answer"`
			}
			decodeErr := json.NewDecoder(resp.Body).Decode(&payload)
			_ = resp.Body.Close()
			cancel()
			if decodeErr != nil {
				continue
			}
			for _, ans := range payload.Answer {
				if ans.Type != int(wantType) {
					continue
				}
				parsed := net.ParseIP(strings.TrimSpace(ans.Data))
				if isUsablePublicEPDGIP(parsed) {
					return parsed, nil
				}
			}
		}
		if useDefaultWireFallback && !preferWireEcs {
			if ip := queryWireEndpoints(wantType, defaultRegionalWireDoHEndpoints); ip != nil {
				return ip, nil
			}
		}
	}
	return nil, fmt.Errorf("no public ePDG address returned by DoH for %s", host)
}

func buildRFC8484Query(host string, qtype uint16) ([]byte, error) {
	trimmed := strings.TrimSuffix(strings.TrimSpace(host), ".")
	if trimmed == "" {
		return nil, fmt.Errorf("empty DNS query name")
	}
	ecsPrefix := ecsIPv4PrefixForHost(trimmed)
	arCount := uint16(0)
	if len(ecsPrefix) == 2 {
		arCount = 1
	}
	buf := make([]byte, 12, 80)
	binary.BigEndian.PutUint16(buf[0:2], 0x1234)
	binary.BigEndian.PutUint16(buf[2:4], 0x0100)  // RD=1
	binary.BigEndian.PutUint16(buf[4:6], 1)       // QDCOUNT=1
	binary.BigEndian.PutUint16(buf[10:12], arCount) // ARCOUNT=0/1
	for _, label := range strings.Split(trimmed, ".") {
		if len(label) == 0 || len(label) > 63 {
			return nil, fmt.Errorf("invalid DNS label in %s", host)
		}
		buf = append(buf, byte(len(label)))
		buf = append(buf, label...)
	}
	buf = append(buf, 0x00)
	tail := make([]byte, 4)
	binary.BigEndian.PutUint16(tail[0:2], qtype)
	binary.BigEndian.PutUint16(tail[2:4], 1) // IN
	buf = append(buf, tail...)
	if len(ecsPrefix) == 2 {
		// RFC 6891 OPT RR (type=41, UDP size=4096) + RFC 7871 ECS (option=8, IPv4 /16)
		buf = append(buf,
			0x00,
			0x00, 0x29,
			0x10, 0x00,
			0x00, 0x00, 0x00, 0x00,
			0x00, 0x0A,
			0x00, 0x08,
			0x00, 0x06,
			0x00, 0x01,
			0x10,
			0x00,
			ecsPrefix[0],
			ecsPrefix[1],
		)
	}
	return buf, nil
}

func skipDNSWireName(pkt []byte, offset int) int {
	for steps := 0; steps < 128; steps++ {
		if offset < 0 || offset >= len(pkt) {
			return -1
		}
		b := pkt[offset]
		if b == 0 {
			return offset + 1
		}
		if (b & 0xC0) == 0xC0 {
			if offset+1 >= len(pkt) {
				return -1
			}
			return offset + 2
		}
		if (b & 0xC0) != 0 {
			return -1
		}
		next := offset + 1 + int(b)
		if next > len(pkt) {
			return -1
		}
		offset = next
	}
	return -1
}

func parseRFC8484Answers(pkt []byte, wantType uint16) []net.IP {
	if len(pkt) < 12 || (pkt[3]&0x0F) != 0 {
		return nil
	}
	qdCount := int(binary.BigEndian.Uint16(pkt[4:6]))
	anCount := int(binary.BigEndian.Uint16(pkt[6:8]))
	offset := 12
	for i := 0; i < qdCount; i++ {
		offset = skipDNSWireName(pkt, offset)
		if offset < 0 || offset+4 > len(pkt) {
			return nil
		}
		offset += 4
	}
	var out []net.IP
	for i := 0; i < anCount; i++ {
		offset = skipDNSWireName(pkt, offset)
		if offset < 0 || offset+10 > len(pkt) {
			break
		}
		rrType := binary.BigEndian.Uint16(pkt[offset : offset+2])
		rrClass := binary.BigEndian.Uint16(pkt[offset+2 : offset+4])
		rdLen := int(binary.BigEndian.Uint16(pkt[offset+8 : offset+10]))
		offset += 10
		if offset+rdLen > len(pkt) {
			break
		}
		if rrClass == 1 && rrType == wantType {
			if wantType == 1 && rdLen == 4 {
				ip := net.IPv4(pkt[offset], pkt[offset+1], pkt[offset+2], pkt[offset+3])
				out = append(out, ip)
			} else if wantType == 28 && rdLen == 16 {
				ip := make(net.IP, 16)
				copy(ip, pkt[offset:offset+16])
				out = append(out, ip)
			}
		}
		offset += rdLen
	}
	return out
}

// newReaderSWUDirectTransportFactory preserves standard system UDP resolution
// on normal networks, and transparently falls back to DoH only when system DNS
// resolves the ePDG hostname to a TUN Fake-IP (198.18.0.0/15 or 28.0.0.0/8).
// Importantly, swu.Config.EpDGAddr and RemoteIdentifier stay untouched so
// Three UK and strict X.509 / IDr certificate policies remain 100% intact.
func newReaderSWUDirectTransportFactory(ipStack string) func(string, string) (swu.Transport, error) {
	return func(local, remote string) (swu.Transport, error) {
		host, portText, err := net.SplitHostPort(remote)
		if err == nil && host != "" && net.ParseIP(host) == nil {
			lookupCtx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
			addrs, lookupErr := net.DefaultResolver.LookupIPAddr(lookupCtx, host)
			cancel()
			sawFakeOrEmpty := lookupErr != nil || len(addrs) == 0
			if lookupErr == nil {
				for _, a := range addrs {
					if isProxyFakeIP(a.IP) || a.IP.IsLoopback() || a.IP.IsUnspecified() {
						sawFakeOrEmpty = true
						break
					}
				}
			}
			if sawFakeOrEmpty {
				dohCtx, dohCancel := context.WithTimeout(context.Background(), 5*time.Second)
				realIP, dohErr := resolveEPDGViaDoH(dohCtx, host, ipStack, nil)
				dohCancel()
				if dohErr == nil && realIP != nil {
					return ipsec.NewSocketManager(local, net.JoinHostPort(realIP.String(), portText), "")
				}
			}
		}
		return ipsec.NewSocketManager(local, remote, "")
	}
}

// detectFakeIPForDirectEPDG checks whether system DNS resolves epdg to a
// Fake-IP when running in Direct mode (no SOCKS5 proxy configured).
func detectFakeIPForDirectEPDG(ctx context.Context, proxy, epdg string) string {
	if strings.TrimSpace(proxy) != "" {
		return ""
	}
	host := extractEPDGHost(epdg)
	if host == "" {
		return ""
	}
	if literal := net.ParseIP(host); literal != nil {
		if isProxyFakeIP(literal) {
			return literal.String()
		}
		return ""
	}
	lookupCtx, cancel := context.WithTimeout(ctx, 1500*time.Millisecond)
	defer cancel()
	addrs, err := net.DefaultResolver.LookupIPAddr(lookupCtx, host)
	if err != nil {
		return ""
	}
	for _, a := range addrs {
		if isProxyFakeIP(a.IP) {
			return a.IP.String()
		}
	}
	return ""
}

func decorateFakeIPTimeoutError(err error, epdg, fakeIP string) error {
	if err == nil || strings.TrimSpace(fakeIP) == "" {
		return err
	}
	msg := strings.ToLower(err.Error())
	if !strings.Contains(msg, "timed out") &&
		!strings.Contains(msg, "timeout") &&
		!strings.Contains(msg, "unreachable") &&
		!strings.Contains(msg, "refused") &&
		!strings.Contains(msg, "closed before readiness") {
		return err
	}
	host := extractEPDGHost(epdg)
	return fmt.Errorf(
		"ePDG (%s) 无响应，且域名被系统 TUN 代理劫持成了假地址 (%s, Fake-IP)：请在当前卡「配置」中直接填写本地 SOCKS5 代理端口，或在代理软件中把 +.3gppnetwork.org 加入 fake-ip-filter / 设为 DIRECT 直连（也可在离线工具箱一键复制分流规则）。原始错误: %w",
		host,
		fakeIP,
		err,
	)
}
