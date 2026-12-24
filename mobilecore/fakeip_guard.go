package mobilecore

import (
	"context"
	"fmt"
	"net"
	"strings"
	"time"
)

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
