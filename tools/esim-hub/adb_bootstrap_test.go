package main

import (
	"strings"
	"testing"
)

func TestParseGatewayBootstrapTicket(t *testing.T) {
	const ticket = "0123456789abcdef0123456789abcdef0123456789abcdef"
	got, err := parseGatewayBootstrapTicket("Result: Bundle[{ok=true, ticket=" + ticket + "}]\n")
	if err != nil || got != ticket {
		t.Fatalf("got %q, %v; want %q", got, err, ticket)
	}

	got, err = parseGatewayBootstrapTicket("Result: Bundle[{ticket=" + ticket + ", ok=true}]")
	if err != nil || got != ticket {
		t.Fatalf("reordered bundle: got %q, %v", got, err)
	}

	for _, bad := range []string{
		"Result: Bundle[{ok=false}]",
		"Result: null",
		"Error while accessing provider:io.github.wangskaa.esimroampilot.multi.adbbridge",
		"Result: Bundle[{ok=true, ticket=0123}]",
		"Result: Bundle[{ok=true, ticket=" + ticket + "ff}]",
	} {
		if got, err := parseGatewayBootstrapTicket(bad); err == nil {
			t.Fatalf("expected error for %q, got ticket %q", bad, got)
		}
	}

	// N4: Legacy App returning `Result: null` must emit an explicit upgrade message.
	if _, err := parseGatewayBootstrapTicket("Result: null\n"); err == nil || !strings.Contains(err.Error(), "v1.1.1") {
		t.Fatalf("expected explicit v1.1.1 upgrade hint for legacy Result: null, got: %v", err)
	}

	if !isMissingProviderOutput("Error while accessing provider:io.github.wangskaa.esimroampilot.multi.adbbridge") {
		t.Fatal("expected missing provider detection to match provider access error")
	}
	if isMissingProviderOutput("Result: Bundle[{ok=false}]") {
		t.Fatal("ok=false must not be treated as missing provider")
	}
}
