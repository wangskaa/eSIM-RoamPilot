package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func newLocalAdminRequest(method, target string, body string) *http.Request {
	var reader *bytes.Buffer
	if body != "" {
		reader = bytes.NewBufferString(body)
	} else {
		reader = &bytes.Buffer{}
	}
	req := httptest.NewRequest(method, target, reader)
	req.RemoteAddr = "127.0.0.1:54321"
	req.Host = "127.0.0.1:9787"
	return req
}

func TestWebhookAndOTPWaiter(t *testing.T) {
	tmpState := filepath.Join(t.TempDir(), "state.json")
	hub := NewHubServer(tmpState)
	t.Cleanup(hub.Close)
	hub.config.AutoCopyOTP = false
	hub.config.DesktopNotify = false
	handler := hub.routes()

	// 1. Start a long-polling OTP waiter in background
	otpDone := make(chan string, 1)
	go func() {
		req := newLocalAdminRequest(http.MethodGet, "/api/local/otp/latest?wait=5&onlyNew=1&sender=Google", "")
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, req)
		var resp struct {
			OK  bool   `json:"ok"`
			OTP string `json:"otp"`
		}
		_ = json.Unmarshal(w.Body.Bytes(), &resp)
		otpDone <- resp.OTP
	}()

	time.Sleep(80 * time.Millisecond)

	// 2. Queue a reverse bot command while phone is offline
	botReq := newLocalAdminRequest(http.MethodPost, "/api/local/bot", `{"text":"/status"}`)
	botW := httptest.NewRecorder()
	handler.ServeHTTP(botW, botReq)

	// 3. Post an incoming SMS webhook from the phone with valid Bearer token
	smsPayload := `{"event":"sms.received","sender":"Google","body":"Your Google verification code is 948271.","carrierName":"Club Sim","slotIndex":1}`
	whReq := httptest.NewRequest(http.MethodPost, "/webhook", bytes.NewBufferString(smsPayload))
	whReq.Header.Set("Authorization", "Bearer "+hub.config.WebhookToken)
	whW := httptest.NewRecorder()
	handler.ServeHTTP(whW, whReq)
	if whW.Code != http.StatusOK {
		t.Fatalf("unexpected webhook status: %d", whW.Code)
	}

	var whResp struct {
		OK              bool             `json:"ok"`
		PendingCommands []PendingCommand `json:"pendingCommands"`
	}
	if err := json.Unmarshal(whW.Body.Bytes(), &whResp); err != nil {
		t.Fatalf("unmarshal webhook response: %v", err)
	}
	if len(whResp.PendingCommands) != 1 || whResp.PendingCommands[0].Text != "/status" {
		t.Fatalf("expected queued /status command in webhook response, got %+v", whResp.PendingCommands)
	}

	select {
	case gotOTP := <-otpDone:
		if gotOTP != "948271" {
			t.Fatalf("expected OTP 948271, got %q", gotOTP)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for long-polling OTP")
	}

	// Ensure coalesced background save flushes cleanly before TempDir cleanup.
	hub.Close()
}

func TestHubSecurityDefaultsHostGuardRedactionAndCommandGate(t *testing.T) {
	tmpState := filepath.Join(t.TempDir(), "state.json")
	hub := NewHubServer(tmpState)
	t.Cleanup(hub.Close)

	if !hub.config.RequireAuth {
		t.Fatal("NewHubServer must default RequireAuth to true")
	}

	hub.mu.Lock()
	hub.config.WebhookToken = "wh_secret_tok_1234567890"
	hub.config.PhoneApiToken = "phone_master_api_tok_9876543210"
	hub.config.FanoutTargets = []FanoutTarget{
		{
			ID:       "fo_1",
			Name:     "Custom Relay",
			Type:     "webhook",
			Endpoint: "https://relay.example.com/hook",
			Secret:   "fanout_relay_secret_abcdef",
			Enabled:  true,
		},
	}
	hub.mu.Unlock()

	handler := hub.routes()

	// 1. Non-loopback unauthenticated requests to /api/local/state, /api/local/config, and /webhook must return 401.
	for _, tc := range []struct {
		method string
		path   string
		body   string
	}{
		{http.MethodGet, "/api/local/state", ""},
		{http.MethodPost, "/api/local/config", `{"config":{"autoCopyOtp":false}}`},
		{http.MethodPost, "/webhook", `{"event":"sms.received","body":"Code: 123456"}`},
	} {
		req := httptest.NewRequest(tc.method, tc.path, bytes.NewBufferString(tc.body))
		req.RemoteAddr = "192.168.1.50:43210"
		req.Host = "127.0.0.1:9787"
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, req)
		if w.Code != http.StatusUnauthorized {
			t.Fatalf("%s %s from LAN without Bearer token returned %d, want 401", tc.method, tc.path, w.Code)
		}
	}

	// 2. DNS Rebinding defense: loopback RemoteAddr with an untrusted domain Host header must return 403.
	rebindReq := httptest.NewRequest(http.MethodGet, "/api/local/state", nil)
	rebindReq.RemoteAddr = "127.0.0.1:51234"
	rebindReq.Host = "evil.attacker.example:9787"
	rebindW := httptest.NewRecorder()
	handler.ServeHTTP(rebindW, rebindReq)
	if rebindW.Code != http.StatusForbidden {
		t.Fatalf("DNS-rebound Host header returned %d, want 403", rebindW.Code)
	}

	// 3. GET /api/local/state must redact phoneApiToken, webhookToken, and fanoutTargets[*].secret,
	// and round-tripping the redacted config back to POST /api/local/config must preserve all secrets.
	stateReq := newLocalAdminRequest(http.MethodGet, "/api/local/state", "")
	stateW := httptest.NewRecorder()
	handler.ServeHTTP(stateW, stateReq)
	if stateW.Code != http.StatusOK {
		t.Fatalf("GET /api/local/state returned %d, want 200", stateW.Code)
	}
	rawBody := stateW.Body.String()
	for _, secret := range []string{
		"wh_secret_tok_1234567890",
		"phone_master_api_tok_9876543210",
		"fanout_relay_secret_abcdef",
	} {
		if strings.Contains(rawBody, secret) {
			t.Fatalf("GET /api/local/state leaked plaintext secret %q in response: %s", secret, rawBody)
		}
	}

	var stateResp struct {
		Config HubConfig `json:"config"`
	}
	if err := json.Unmarshal(stateW.Body.Bytes(), &stateResp); err != nil {
		t.Fatalf("decode /api/local/state: %v", err)
	}
	stateResp.Config.AutoCopyOTP = false
	savePayload, _ := json.Marshal(map[string]any{"config": stateResp.Config})
	saveReq := newLocalAdminRequest(http.MethodPost, "/api/local/config", string(savePayload))
	saveW := httptest.NewRecorder()
	handler.ServeHTTP(saveW, saveReq)
	if saveW.Code != http.StatusOK {
		t.Fatalf("POST /api/local/config round-trip returned %d: %s", saveW.Code, saveW.Body.String())
	}
	if hub.config.WebhookToken != "wh_secret_tok_1234567890" ||
		hub.config.PhoneApiToken != "phone_master_api_tok_9876543210" ||
		len(hub.config.FanoutTargets) != 1 ||
		hub.config.FanoutTargets[0].Secret != "fanout_relay_secret_abcdef" {
		t.Fatalf("round-trip config save overwrote secrets: %+v", hub.config)
	}

	// 4. "command" shell fanout must be rejected by default unless --allow-command-fanout is enabled.
	cmdCfg := stateResp.Config
	cmdCfg.FanoutTargets = []FanoutTarget{
		{
			ID:       "fo_cmd",
			Name:     "Shell Exec",
			Type:     "command",
			Endpoint: "echo pwned",
			Enabled:  true,
		},
	}
	cmdPayload, _ := json.Marshal(map[string]any{"config": cmdCfg})
	cmdReq := newLocalAdminRequest(http.MethodPost, "/api/local/config", string(cmdPayload))
	cmdW := httptest.NewRecorder()
	handler.ServeHTTP(cmdW, cmdReq)
	if cmdW.Code != http.StatusForbidden {
		t.Fatalf("saving enabled command fanout without --allow-command-fanout returned %d, want 403", cmdW.Code)
	}
	if err := hub.sendToFanoutTarget(cmdCfg.FanoutTargets[0], WebhookEvent{Event: "sms.received", Body: "123456"}); err == nil {
		t.Fatal("sendToFanoutTarget must reject command execution when allowCommandFanout is false")
	}

	// 5. Partial POST /api/local/config omitting requireAuth MUST NOT silently reset RequireAuth to false.
	partialReq := newLocalAdminRequest(http.MethodPost, "/api/local/config", `{"config":{"autoCopyOtp":true}}`)
	partialW := httptest.NewRecorder()
	handler.ServeHTTP(partialW, partialReq)
	if partialW.Code != http.StatusOK {
		t.Fatalf("partial config save returned %d", partialW.Code)
	}
	if !hub.config.RequireAuth {
		t.Fatal("partial POST /api/local/config omitting requireAuth reset RequireAuth to false!")
	}

	// 6. Legacy state.json on disk (written before RequireAuth defaulted to true) must migrate RequireAuth to true once.
	legacyStatePath := filepath.Join(t.TempDir(), "legacy-state.json")
	legacyJSON := `{"config":{"listenAddr":"0.0.0.0:9787","webhookToken":"legacy_wh_tok_123","requireAuth":false}}`
	if err := os.WriteFile(legacyStatePath, []byte(legacyJSON), 0600); err != nil {
		t.Fatalf("write legacy state: %v", err)
	}
	upgradedHub := NewHubServer(legacyStatePath)
	t.Cleanup(upgradedHub.Close)
	if !upgradedHub.config.RequireAuth {
		t.Fatal("legacy state.json without migration marker failed to upgrade RequireAuth to true")
	}

	// 7. ADB bridge response builder must redact both webhookToken and phone apiToken inside configureReply.
	bridgeResp := buildADBBridgeResponse(
		"SER123",
		"http://127.0.0.1:9787/webhook",
		"wh_secret_tok_1234567890",
		true,
		http.StatusOK,
		[]byte(`{"ok":true,"apiToken":"phone_master_api_tok_9876543210","webhookToken":"wh_secret_tok_1234567890"}`),
		"",
	)
	bridgeBytes, _ := json.Marshal(bridgeResp)
	bridgeStr := string(bridgeBytes)
	if strings.Contains(bridgeStr, "wh_secret_tok_1234567890") || strings.Contains(bridgeStr, "phone_master_api_tok_9876543210") {
		t.Fatalf("ADB bridge response leaked plaintext tokens: %s", bridgeStr)
	}
}

func TestParseLPACode(t *testing.T) {
	p := parseLPACode("LPA:1$rsp.truphone.com$QRF-SPEEDTEST")
	if !p.Valid || p.SMDPAddress != "rsp.truphone.com" || p.MatchingID != "QRF-SPEEDTEST" {
		t.Fatalf("unexpected parsed LPA: %+v", p)
	}
}

func TestExtractOTPParity(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "test", "fixtures", "otp_shared_cases.json"))
	if err != nil {
		t.Fatalf("read shared OTP corpus: %v", err)
	}
	var corpus struct {
		Extract []struct {
			Body string  `json:"body"`
			OTP  *string `json:"otp"`
		} `json:"extract"`
		StripPrefix []struct {
			Raw    string `json:"raw"`
			Digits string `json:"digits"`
		} `json:"stripPrefix"`
	}
	if err := json.Unmarshal(raw, &corpus); err != nil {
		t.Fatalf("parse shared OTP corpus: %v", err)
	}
	for _, tc := range corpus.Extract {
		want := ""
		if tc.OTP != nil {
			want = *tc.OTP
		}
		if got := extractOTP(tc.Body); got != want {
			t.Fatalf("extractOTP(%q) = %q; want %q", tc.Body, got, want)
		}
	}
	for _, sc := range corpus.StripPrefix {
		if got := stripOTPPrefix(sc.Raw); got != sc.Digits {
			t.Fatalf("stripOTPPrefix(%q) = %q; want %q", sc.Raw, got, sc.Digits)
		}
	}
}

func TestDashboardServesSingleTitaniumCockpitSkin(t *testing.T) {
	tmpState := filepath.Join(t.TempDir(), "state.json")
	hub := NewHubServer(tmpState)
	t.Cleanup(hub.Close)

	req := newLocalAdminRequest(http.MethodGet, "/", "")
	w := httptest.NewRecorder()
	hub.routes().ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("GET / returned %d, want 200", w.Code)
	}
	html := w.Body.String()
	if !strings.Contains(html, `data-preset="titanium"`) {
		t.Fatal("GET / HTML must lock data-preset to titanium")
	}
	if strings.Contains(html, `id="themePreset"`) {
		t.Fatal("GET / HTML must not expose deprecated #themePreset multi-skin selector")
	}
	for _, legacy := range []string{`data-preset="tactical"`, `data-preset="aurora"`, `data-preset="nomad"`, `value="bento"`} {
		if strings.Contains(html, legacy) {
			t.Fatalf("GET / HTML still contains deprecated skin token %s", legacy)
		}
	}
}

func mobileButtonDisplayUnits(label string) int {
	runes := []rune(strings.TrimSpace(label))
	units := 0
	for i := 0; i < len(runes); i++ {
		cp := runes[i]
		if cp == 0xFE0F || cp == 0x200D {
			continue
		}
		if cp >= 0x1F1E6 && cp <= 0x1F1FF {
			if i+1 < len(runes) && runes[i+1] >= 0x1F1E6 && runes[i+1] <= 0x1F1FF {
				i++
			}
			units += 2
			continue
		}
		if cp > 0x2E7F || (cp >= 0x1100 && cp <= 0x11FF) || cp >= 0x2300 {
			units += 2
		} else {
			units += 1
		}
	}
	return units
}

func TestRESTFallbackKeyboardObeysMobile4ColBudget(t *testing.T) {
	phoneMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/bot":
			http.NotFound(w, r)
		case "/api/v1/status":
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"ok":true,"activeIccid":"8944100001"}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer phoneMock.Close()

	tmpState := filepath.Join(t.TempDir(), "state.json")
	hub := NewHubServer(tmpState)
	t.Cleanup(hub.Close)
	hub.mu.Lock()
	hub.config.PhoneGatewayURL = phoneMock.URL
	hub.config.PhoneApiToken = "mock_phone_token"
	hub.mu.Unlock()

	req := newLocalAdminRequest(http.MethodPost, "/api/local/bot", `{"text":"/status"}`)
	w := httptest.NewRecorder()
	hub.routes().ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("POST /api/local/bot returned %d: %s", w.Code, w.Body.String())
	}
	var resp struct {
		OK    bool      `json:"ok"`
		Mode  string    `json:"mode"`
		Reply ChatEntry `json:"reply"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode bot fallback response: %v", err)
	}
	if !resp.OK || resp.Mode != "rest_fallback" {
		t.Fatalf("expected rest_fallback reply, got ok=%v mode=%q", resp.OK, resp.Mode)
	}
	if len(resp.Reply.Keyboard) == 0 {
		t.Fatal("expected non-empty fallback keyboard")
	}
	for _, row := range resp.Reply.Keyboard {
		if len(row) == 4 {
			for _, btn := range row {
				if u := mobileButtonDisplayUnits(btn.Text); u > 7 {
					t.Fatalf("4-column fallback button %q has %d display units (> 7 mobile Telegram limit)", btn.Text, u)
				}
			}
		}
	}
}
