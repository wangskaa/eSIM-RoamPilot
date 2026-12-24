package voiceclient

import (
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"strings"

	"github.com/emiago/sipgo/sip"

	"proletarius.local/core/internal/vowifi/messaging"
)

const ussdContentType = "application/vnd.3gpp.ussd+xml"

type ussdXMLDocument struct {
	XMLName    xml.Name `xml:"ussd-data"`
	Language   string   `xml:"language,omitempty"`
	USSDString string   `xml:"ussd-string,omitempty"`
	ErrorCode  string   `xml:"error-code,omitempty"`
	AnyExt     string   `xml:"anyExt,omitempty"`
}

// BuildUSSDXML encodes a 3GPP TS 24.390 XML USSD payload.
func BuildUSSDXML(command string) ([]byte, error) {
	trimmed := strings.TrimSpace(command)
	if trimmed == "" {
		return nil, errors.New("voiceclient: empty USSD command")
	}
	payload, err := xml.Marshal(ussdXMLDocument{
		Language:   "en",
		USSDString: trimmed,
	})
	if err != nil {
		return nil, err
	}
	return append([]byte(xml.Header), payload...), nil
}

// ParseUSSDXML extracts the USSD display string or error code from a
// 3GPP TS 24.390 XML body.
func ParseUSSDXML(body []byte) (text string, language string, errCode string, ok bool) {
	if len(body) == 0 {
		return "", "", "", false
	}
	var doc ussdXMLDocument
	if err := xml.Unmarshal(body, &doc); err != nil {
		return "", "", "", false
	}
	text = strings.TrimSpace(doc.USSDString)
	language = strings.TrimSpace(doc.Language)
	errCode = strings.TrimSpace(doc.ErrorCode)
	return text, language, errCode, text != "" || errCode != ""
}

// SendUSSD initiates a 3GPP TS 24.390 USSD-over-IMS request via SIP INVITE
// carrying `application/vnd.3gpp.ussd+xml`.
func (c *Client) SendUSSD(ctx context.Context, command string) (*messaging.USSDResult, error) {
	code := strings.TrimSpace(command)
	if code == "" {
		return nil, errors.New("voiceclient: empty USSD command")
	}
	xmlBody, err := BuildUSSDXML(code)
	if err != nil {
		return nil, err
	}

	req, err := c.newRequest(sip.INVITE, c.cfg.PCSCFAddr, false)
	if err != nil {
		return nil, fmt.Errorf("voiceclient: build USSD request: %w", err)
	}
	domain := strings.TrimSpace(c.cfg.HomeDomain)
	if domain == "" {
		domain = strings.TrimSpace(c.cfg.Realm)
	}
	if domain != "" {
		req.Recipient = sip.Uri{
			Scheme: "sip",
			User:   code,
			Host:   domain,
			UriParams: sip.HeaderParams{
				{K: "user", V: "dialstring"},
			},
		}
	}
	req.AppendHeader(sip.NewHeader("Content-Type", ussdContentType))
	req.AppendHeader(sip.NewHeader("Accept", ussdContentType))
	req.AppendHeader(sip.NewHeader("Recv-Info", "g.3gpp.ussd"))
	req.SetBody(xmlBody)

	res, err := c.doTransaction(ctx, req)
	if err != nil {
		return nil, fmt.Errorf("voiceclient: USSD transaction failed: %w", err)
	}

	text, lang, errCode, parsed := ParseUSSDXML(res.Body())
	result := &messaging.USSDResult{
		Text:      text,
		Language:  lang,
		SessionID: req.CallID().Value(),
		Ended:     true,
		SIPCode:   res.StatusCode,
		ErrorCode: errCode,
	}
	if parsed {
		return result, nil
	}
	if res.StatusCode >= 200 && res.StatusCode < 300 {
		rawText := strings.TrimSpace(string(res.Body()))
		if rawText == "" {
			rawText = fmt.Sprintf("USSD accepted (%d %s)", res.StatusCode, res.Reason)
		}
		result.Text = rawText
		return result, nil
	}
	return nil, fmt.Errorf("voiceclient: USSD rejected (%d %s)", res.StatusCode, res.Reason)
}

func (c *Client) ContinueUSSD(ctx context.Context, sessionID, input string) (*messaging.USSDResult, error) {
	return c.SendUSSD(ctx, input)
}

func (c *Client) CancelUSSD(ctx context.Context, sessionID string) error {
	return nil
}
