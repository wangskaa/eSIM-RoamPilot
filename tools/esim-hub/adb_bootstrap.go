package main

import (
	"context"
	"errors"
	"fmt"
	"os/exec"
	"regexp"
	"strings"
)

// phoneAppPackage is the application id hosting the Android REST gateway (:8787).
// Only the `m` (multi) build flavor runs RemoteGatewayService; minting a
// bootstrap ticket in another flavor's process would never be visible to `:8787`.
const phoneAppPackage = "io.github.wangskaa.esimroampilot.multi"

var phoneAppPackageFallbacks = []string{
	phoneAppPackage,
}

var gatewayBootstrapTicketPattern = regexp.MustCompile(`\bticket=([0-9a-f]{48})\b`)

// parseGatewayBootstrapTicket extracts the ticket from `content call` output,
// which looks like `Result: Bundle[{ok=true, ticket=<48 hex>}]`.
func parseGatewayBootstrapTicket(output string) (string, error) {
	if m := gatewayBootstrapTicketPattern.FindStringSubmatch(output); m != nil {
		return m[1], nil
	}
	trimmed := strings.TrimSpace(output)
	if strings.Contains(trimmed, "ok=false") {
		return "", errors.New("phone refused to issue a bootstrap ticket (caller is not the ADB shell user)")
	}
	if strings.EqualFold(trimmed, "Result: null") || isMissingProviderOutput(trimmed) {
		return "", errors.New("请将手机端 SimPilot App 升级至 v1.1.1 或更高版本（当前手机版本不支持一次性 ADB 握手票据）")
	}
	return "", fmt.Errorf("no bootstrap ticket in provider output: %q", trimmed)
}

func isMissingProviderOutput(output string) bool {
	lower := strings.ToLower(output)
	return strings.Contains(lower, "could not find provider") ||
		strings.Contains(lower, "error while accessing provider") ||
		strings.Contains(lower, "unknown authority")
}

// fetchGatewayBootstrapTicket asks the phone app for a one-time ticket that
// only the ADB shell user can obtain. The REST gateway requires it before it
// accepts an unauthenticated first-time webhook bootstrap over loopback.
func fetchGatewayBootstrapTicket(ctx context.Context, adb, serial string) (string, error) {
	var lastErr error
	for _, pkg := range phoneAppPackageFallbacks {
		out, err := exec.CommandContext(
			ctx, adb, "-s", serial, "shell", "content", "call",
			"--uri", "content://"+pkg+".adbbridge",
			"--method", "gatewayBootstrap",
		).CombinedOutput()
		text := string(out)
		if err != nil {
			lastErr = fmt.Errorf("adb content call (%s) failed: %w (%s)", pkg, err, strings.TrimSpace(text))
			if isMissingProviderOutput(text) {
				continue
			}
			return "", lastErr
		}
		ticket, parseErr := parseGatewayBootstrapTicket(text)
		if parseErr == nil {
			return ticket, nil
		}
		lastErr = parseErr
		if isMissingProviderOutput(text) {
			continue
		}
		return "", parseErr
	}
	if lastErr != nil {
		return "", lastErr
	}
	return "", errors.New("no SimPilot adbbridge provider found on device")
}
