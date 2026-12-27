package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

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
		req := httptest.NewRequest(http.MethodGet, "/api/local/otp/latest?wait=5&onlyNew=1&sender=Google", nil)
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
	botReq := httptest.NewRequest(http.MethodPost, "/api/local/bot", bytes.NewBufferString(`{"text":"/status"}`))
	botW := httptest.NewRecorder()
	handler.ServeHTTP(botW, botReq)

	// 3. Post an incoming SMS webhook from the phone
	smsPayload := `{"event":"sms.received","sender":"Google","body":"Your Google verification code is 948271.","carrierName":"Club Sim","slotIndex":1}`
	whReq := httptest.NewRequest(http.MethodPost, "/webhook", bytes.NewBufferString(smsPayload))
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

func TestParseLPACode(t *testing.T) {
	p := parseLPACode("LPA:1$rsp.truphone.com$QRF-SPEEDTEST")
	if !p.Valid || p.SMDPAddress != "rsp.truphone.com" || p.MatchingID != "QRF-SPEEDTEST" {
		t.Fatalf("unexpected parsed LPA: %+v", p)
	}
}

func TestExtractOTPParity(t *testing.T) {
	cases := []struct {
		body string
		want string
	}{
		{"G-482910 is your Google verification code.", "G-482910"},
		{"Your code is 4821. Order #123456", "4821"},
		{"Your verification code for Telegram is 4821. Order #123456", "4821"},
		{"Shipping postcode 10001, login code is 5829", "5829"},
		{"[106901] Your verification code is 839204.", "839204"},
		{"[10086] Your login code is 4829.", "4829"},
		{"Shipping zipcode: 94107. Your OTP is: G-482910", "G-482910"},
		{"您的信用卡消费 ¥1288 元，余额 5600.00 元", ""},
		{"【2026新春活动】账单通知，祝您新年快乐！", ""},
	}
	for _, tc := range cases {
		if got := extractOTP(tc.body); got != tc.want {
			t.Fatalf("extractOTP(%q) = %q; want %q", tc.body, got, tc.want)
		}
	}
}
