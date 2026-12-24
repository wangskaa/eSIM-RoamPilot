package imscore

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/binary"
	"fmt"
	"io"
	"mime"
	"mime/multipart"
	"strings"
	"sync"
	"time"

	"github.com/1239t/swu-go/pkg/logger"
	"github.com/emiago/sipgo/sip"
	"github.com/google/uuid"

	"proletarius.local/core/internal/vowifi/messaging"
	"proletarius.local/core/internal/vowifi/voiceclient"
)

const (
	ussdMIMEContentType = "application/vnd.3gpp.ussd+xml"
	ussdInfoPackage     = "g.3gpp.ussd"
	ussdResponseTimeout = 15 * time.Second
)

type ussdSession struct {
	callID       string
	code         string
	targetURI    string
	localTag     string
	remoteTag    string
	remoteTarget string
	routeSet     []string
	cseq         uint32
	inviteBranch string
	events       chan ussdInboundEvent
	closed       bool
}

type ussdInboundEvent struct {
	text      string
	language  string
	errorCode string
	ended     bool
	sipCode   int
}

type ussdRuntime struct {
	service  *Service
	mu       sync.Mutex
	sessions map[string]*ussdSession
	cseq     uint32
}

func newUSSDRuntime(service *Service) *ussdRuntime {
	return &ussdRuntime{
		service:  service,
		sessions: make(map[string]*ussdSession),
	}
}

func (u *ussdRuntime) Close() {
	if u == nil {
		return
	}
	u.mu.Lock()
	for id, sess := range u.sessions {
		if !sess.closed {
			sess.closed = true
			close(sess.events)
		}
		delete(u.sessions, id)
	}
	u.mu.Unlock()
}

// handleIncomingRequest intercepts inbound Port-S SIP INFO / BYE requests
// belonging to an active 3GPP TS 24.390 USSD dialog before callRuntime rejects
// unknown Call-IDs with 481.
func (u *ussdRuntime) handleIncomingRequest(req *sip.Request, responder SIPResponder) bool {
	if u == nil || req == nil {
		return false
	}
	callID := strings.TrimSpace(sipCallIDFromRequest(req))
	if callID == "" {
		return false
	}
	method := strings.ToUpper(string(req.Method))
	if method != "INFO" && method != "BYE" && method != "NOTIFY" {
		return false
	}

	u.mu.Lock()
	sess, exists := u.sessions[callID]
	u.mu.Unlock()
	if !exists || sess == nil {
		// Unsolicited network-initiated USSD push (3GPP TS 24.390 §5.2) via
		// out-of-dialog INFO / NOTIFY carrying application/vnd.3gpp.ussd+xml.
		if (method == "INFO" || method == "NOTIFY") && u.service != nil && deliverPassiveUSSDNotification(u.service.cfg, req) {
			if responder != nil {
				_ = responder(newIncomingResponse(req, 200, "OK", nil))
			}
			return true
		}
		return false
	}

	if responder != nil {
		_ = responder(newIncomingResponse(req, 200, "OK", nil))
	}

	ct := ""
	if hdr := req.GetHeader("Content-Type"); hdr != nil {
		ct = hdr.Value()
	}
	text, lang, errCode, parsed := extractUSSDFromSIPBody(ct, req.Body())
	ended := method == "BYE" || isTerminalUSSDXML(req.Body())

	if parsed || method == "BYE" {
		ev := ussdInboundEvent{
			text:      text,
			language:  lang,
			errorCode: errCode,
			ended:     ended,
			sipCode:   200,
		}
		u.mu.Lock()
		if !sess.closed {
			select {
			case sess.events <- ev:
			default:
			}
			if ended {
				sess.closed = true
				close(sess.events)
				delete(u.sessions, callID)
			}
		}
		u.mu.Unlock()
	}
	return true
}

func isTerminalUSSDXML(body []byte) bool {
	lower := strings.ToLower(string(body))
	return strings.Contains(lower, "unstructuredss-notify") ||
		strings.Contains(lower, "<error-code>")
}

func extractUSSDFromSIPBody(contentType string, body []byte) (text, lang, errCode string, ok bool) {
	if len(bytes.TrimSpace(body)) == 0 {
		return "", "", "", false
	}
	if text, lang, errCode, ok = voiceclient.ParseUSSDXML(body); ok {
		return text, lang, errCode, true
	}
	ct := strings.TrimSpace(contentType)
	if ct == "" {
		return "", "", "", false
	}
	mediaType, params, err := mime.ParseMediaType(ct)
	if err != nil || !strings.HasPrefix(strings.ToLower(mediaType), "multipart/") {
		return "", "", "", false
	}
	boundary := params["boundary"]
	if boundary == "" {
		return "", "", "", false
	}
	reader := multipart.NewReader(bytes.NewReader(body), boundary)
	for {
		part, partErr := reader.NextPart()
		if partErr == io.EOF {
			break
		}
		if partErr != nil {
			break
		}
		partBytes, readErr := io.ReadAll(io.LimitReader(part, 64*1024))
		_ = part.Close()
		if readErr != nil {
			continue
		}
		if t, l, e, parsed := voiceclient.ParseUSSDXML(partBytes); parsed {
			return t, l, e, true
		}
	}
	return "", "", "", false
}

func formatUSSDDialstringURI(code, homeDomain, realm string) (string, error) {
	trimmed := strings.TrimSpace(code)
	if trimmed == "" {
		return "", fmt.Errorf("USSD 代码不能为空")
	}
	domain := strings.TrimSpace(homeDomain)
	if domain == "" {
		domain = strings.TrimSpace(realm)
	}
	domain = strings.TrimPrefix(strings.TrimPrefix(domain, "sip:"), "SIP:")
	if domain == "" {
		return "", fmt.Errorf("IMS 归属域未就绪，无法构造 USSD 请求")
	}
	// RFC 3261 §19.1.1 & 3GPP TS 24.390 §4.3.2: '#' must be percent-encoded
	// as %23 in the SIP URI userinfo component.
	escapedUser := strings.NewReplacer(
		"%", "%25",
		"#", "%23",
		" ", "",
	).Replace(trimmed)
	return fmt.Sprintf("sip:%s;phone-context=%s@%s;user=dialstring", escapedUser, domain, domain), nil
}

func (u *ussdRuntime) buildNoMediaSDP() []byte {
	ip := u.service.cfg.LocalIP.String()
	family := "IP4"
	if u.service.cfg.LocalIP.To4() == nil {
		family = "IP6"
	}
	var sessID uint32
	_ = binary.Read(rand.Reader, binary.BigEndian, &sessID)
	if sessID == 0 {
		sessID = uint32(time.Now().Unix())
	}
	// 3GPP TS 24.390 Annex A.2: USSD INVITE SDP carries session-level fields
	// without any m= media line.
	return []byte(fmt.Sprintf(
		"v=0\r\no=- %d %d IN %s %s\r\ns=-\r\nc=IN %s %s\r\nt=0 0\r\n",
		sessID, sessID, family, ip, family, ip,
	))
}

func buildMultipartUSSDBody(sdp, xmlPayload []byte) (contentType string, body []byte) {
	const boundary = "ussi3gppboundary"
	var buf bytes.Buffer
	buf.WriteString("--" + boundary + "\r\n")
	buf.WriteString("Content-Type: application/sdp\r\n\r\n")
	buf.Write(sdp)
	if !bytes.HasSuffix(sdp, []byte("\r\n")) {
		buf.WriteString("\r\n")
	}
	buf.WriteString("--" + boundary + "\r\n")
	buf.WriteString("Content-Type: " + ussdMIMEContentType + "\r\n\r\n")
	buf.Write(xmlPayload)
	if !bytes.HasSuffix(xmlPayload, []byte("\r\n")) {
		buf.WriteString("\r\n")
	}
	buf.WriteString("--" + boundary + "--\r\n")
	return `multipart/mixed;boundary="` + boundary + `"`, buf.Bytes()
}

func (u *ussdRuntime) originatingIdentities() (fromURI, preferredIdentity string) {
	if u != nil && u.service != nil {
		if u.service.calls != nil {
			return u.service.calls.originatingIdentities()
		}
		fallback := strings.TrimSpace(u.service.cfg.PublicURI)
		return fallback, fallback
	}
	return "", ""
}

func (u *ussdRuntime) buildSIPWireRequest(
	method string,
	requestURI string,
	toURI string,
	callID string,
	cseq uint32,
	branch string,
	localTag string,
	remoteTag string,
	routeSet []string,
	contentType string,
	body []byte,
	extraHeaders [][2]string,
) []byte {
	s := u.service
	transport := strings.ToUpper(registerTransportName(s.cfg, ""))
	localPortC := s.transportRuntime.policy.LocalPortC
	fromURI, preferredIdentity := u.originatingIdentities()

	var b strings.Builder
	fmt.Fprintf(&b, "%s %s SIP/2.0\r\n", method, requestURI)
	fmt.Fprintf(&b, "Via: SIP/2.0/%s %s;branch=%s;rport\r\n", transport, formatRegisterViaHost(s.cfg.LocalIP, localPortC), branch)
	b.WriteString("Max-Forwards: 70\r\n")
	if len(routeSet) > 0 {
		for _, r := range routeSet {
			fmt.Fprintf(&b, "Route: %s\r\n", r)
		}
	} else {
		fmt.Fprintf(&b, "Route: <sip:%s;lr>\r\n", effectiveRouteAddr(s.cfg))
	}
	fmt.Fprintf(&b, "From: <%s>;tag=%s\r\n", fromURI, localTag)
	if remoteTag != "" {
		fmt.Fprintf(&b, "To: <%s>;tag=%s\r\n", toURI, remoteTag)
	} else {
		fmt.Fprintf(&b, "To: <%s>\r\n", toURI)
	}
	fmt.Fprintf(&b, "Call-ID: %s\r\n", callID)
	fmt.Fprintf(&b, "CSeq: %d %s\r\n", cseq, method)

	if method == "INVITE" {
		contactState := registerState{sipInstance: strings.TrimSpace(s.cfg.SIPInstanceURN)}
		contact := buildIMSCoreContact(s.cfg, contactState, s.transportRuntime.policy.LocalPortS)
		if !strings.Contains(strings.ToLower(contact), ussdInfoPackage) {
			contact += ";" + ussdInfoPackage
		}
		fmt.Fprintf(&b, "Contact: %s\r\n", contact)
		if preferredIdentity != "" {
			fmt.Fprintf(&b, "P-Preferred-Identity: <%s>\r\n", preferredIdentity)
		}
		b.WriteString("P-Preferred-Service: urn:urn-7:3gpp-service.ims.icsi.mmtel\r\n")
		fmt.Fprintf(&b, "Accept-Contact: *;+g.3gpp.icsi-ref=\"%s\";%s\r\n", encodedICSIRef(s.cfg.Template), ussdInfoPackage)
		b.WriteString("Recv-Info: " + ussdInfoPackage + "\r\n")
		b.WriteString("Accept: application/sdp, " + ussdMIMEContentType + ", multipart/mixed\r\n")
		b.WriteString("Supported: 100rel,timer,replaces\r\n")
	}
	b.WriteString("Allow: INVITE,ACK,CANCEL,BYE,UPDATE,PRACK,INFO,OPTIONS,MESSAGE\r\n")
	if templateIncludesCallPANI(s.cfg.Template) {
		if pani := effectiveCallPANI(s.cfg.Template); pani != "" {
			fmt.Fprintf(&b, "P-Access-Network-Info: %s\r\n", pani)
		}
	}
	if ua := strings.TrimSpace(s.cfg.UserAgent); ua != "" {
		fmt.Fprintf(&b, "User-Agent: %s\r\n", ua)
	}
	if s.verifyHeader != "" {
		fmt.Fprintf(&b, "Security-Verify: %s\r\n", s.verifyHeader)
	}
	for _, kv := range extraHeaders {
		if kv[0] != "" && kv[1] != "" {
			fmt.Fprintf(&b, "%s: %s\r\n", kv[0], kv[1])
		}
	}
	if contentType != "" && len(body) > 0 {
		fmt.Fprintf(&b, "Content-Type: %s\r\n", contentType)
	}
	fmt.Fprintf(&b, "Content-Length: %d\r\n\r\n", len(body))
	if len(body) > 0 {
		b.Write(body)
	}
	return []byte(b.String())
}

func (u *ussdRuntime) SendUSSD(ctx context.Context, command string) (*messaging.USSDResult, error) {
	if u == nil || u.service == nil || u.service.transportRuntime == nil || !u.service.MessagingReady() {
		return nil, fmt.Errorf("IMS 隧道尚未就绪，请等待 Wi-Fi 通话完成注册后再发送 USSD")
	}
	code := strings.TrimSpace(command)
	if code == "" {
		return nil, fmt.Errorf("USSD 代码不能为空")
	}

	// Primary attempt: 3GPP TS 24.390 §4.3.2 multipart/mixed (no-media SDP + vnd.3gpp.ussd+xml).
	var extraHeaders [][2]string
	res, statusCode, err := u.attemptUSSDInvite(ctx, code, true, extraHeaders)
	if err != nil && (statusCode == 421 || statusCode == 494) && u.service.verifyHeader != "" {
		extraHeaders = [][2]string{
			{"Require", "sec-agree"},
			{"Proxy-Require", "sec-agree"},
		}
		logger.Info("USSD INVITE requested sec-agree extension, retrying with sec-agree headers",
			logger.Int("sip_code", statusCode),
			logger.String("code", code))
		res, statusCode, err = u.attemptUSSDInvite(ctx, code, true, extraHeaders)
	}
	if err != nil && (statusCode == 415 || statusCode == 488 || statusCode == 606) {
		// Fallback attempt: single-part application/vnd.3gpp.ussd+xml for TAS/SBC nodes
		// that reject no-media SDP or multipart/mixed on USSi INVITE (415/488/606).
		logger.Info("USSD multipart INVITE rejected, retrying with single-part XML",
			logger.Int("sip_code", statusCode),
			logger.String("code", code))
		res, _, err = u.attemptUSSDInvite(ctx, code, false, extraHeaders)
	}
	return res, err
}

func (u *ussdRuntime) attemptUSSDInvite(ctx context.Context, code string, useMultipart bool, extraHeaders [][2]string) (*messaging.USSDResult, int, error) {
	s := u.service
	phoneContext := strings.TrimSpace(s.cfg.CallPhoneContext)
	if phoneContext == "" {
		phoneContext = s.cfg.HomeDomain
	}
	targetURI, err := formatUSSDDialstringURI(code, phoneContext, s.cfg.Realm)
	if err != nil {
		return nil, 0, err
	}
	xmlPayload, err := voiceclient.BuildUSSDXML(code)
	if err != nil {
		return nil, 0, err
	}

	var contentType string
	var body []byte
	if useMultipart {
		contentType, body = buildMultipartUSSDBody(u.buildNoMediaSDP(), xmlPayload)
	} else {
		contentType = ussdMIMEContentType
		body = xmlPayload
	}

	callID := uuid.NewString()
	localTag := sip.GenerateTagN(16)
	inviteBranch := sip.GenerateBranchN(16)

	u.mu.Lock()
	u.cseq++
	if u.cseq == 0 {
		u.cseq = 1
	}
	cseq := u.cseq
	sess := &ussdSession{
		callID:       callID,
		code:         code,
		targetURI:    targetURI,
		localTag:     localTag,
		cseq:         cseq,
		inviteBranch: inviteBranch,
		events:       make(chan ussdInboundEvent, 4),
	}
	u.sessions[callID] = sess
	u.mu.Unlock()

	cleanupSession := func() {
		u.mu.Lock()
		if existing, ok := u.sessions[callID]; ok {
			if !existing.closed {
				existing.closed = true
				close(existing.events)
			}
			delete(u.sessions, callID)
		}
		u.mu.Unlock()
	}

	responses, unsubscribe, err := s.transportRuntime.subscribeResponses(callID)
	if err != nil {
		cleanupSession()
		return nil, 0, fmt.Errorf("IMS 传输通道不可用: %w", err)
	}
	defer unsubscribe()

	inviteWire := u.buildSIPWireRequest(
		"INVITE",
		targetURI,
		targetURI,
		callID,
		cseq,
		inviteBranch,
		localTag,
		"",
		nil,
		contentType,
		body,
		extraHeaders,
	)
	logger.Info("Sending 3GPP TS 24.390 USSD SIP INVITE",
		logger.String("code", code),
		logger.String("target_uri", targetURI),
		logger.String("call_id", callID),
		logger.Bool("multipart", useMultipart))
	if err := s.transportRuntime.enqueueWrite(ctx, inviteWire); err != nil {
		cleanupSession()
		return nil, 0, fmt.Errorf("发送 USSD SIP INVITE 失败: %w", err)
	}

	reqCtx, cancel := context.WithTimeout(ctx, ussdResponseTimeout)
	defer cancel()

	var provisionalText, provisionalLang, provisionalErr string
	var finalResp *sip.Response

	for finalResp == nil {
		select {
		case <-reqCtx.Done():
			cleanupSession()
			return nil, 0, fmt.Errorf("等待运营商 IMS USSD 响应超时 (15s)")
		case ev, ok := <-sess.events:
			if ok && (ev.text != "" || ev.errorCode != "") {
				if ev.ended {
					cleanupSession()
				}
				res, resErr := buildUSSDResultFromParts(callID, ev.text, ev.language, ev.errorCode, ev.ended, ev.sipCode)
				return res, ev.sipCode, resErr
			}
		case resp, ok := <-responses:
			if !ok {
				cleanupSession()
				return nil, 0, fmt.Errorf("IMS 传输连接已断开")
			}
			if resp == nil {
				continue
			}
			// Ignore PRACK responses sharing the same Call-ID when awaiting final INVITE status.
			if resp.CSeq() == nil || !strings.EqualFold(string(resp.CSeq().MethodName), "INVITE") || resp.CSeq().SeqNo != cseq {
				continue
			}
			u.updateSessionDialog(sess, resp)
			respCT := ""
			if h := resp.GetHeader("Content-Type"); h != nil {
				respCT = h.Value()
			}
			if t, l, e, parsed := extractUSSDFromSIPBody(respCT, resp.Body()); parsed {
				provisionalText, provisionalLang, provisionalErr = t, l, e
			}
			if resp.StatusCode > 100 && resp.StatusCode < 200 {
				// Reply PRACK if carrier requires reliable provisional responses (100rel).
				if headerContainsToken(resp.GetHeader("Require"), "100rel") {
					if rseqHdr := resp.GetHeader("RSeq"); rseqHdr != nil {
						u.sendInDialogPRACK(ctx, sess, strings.TrimSpace(rseqHdr.Value()))
					}
				}
				continue
			}
			if resp.StatusCode >= 200 {
				finalResp = resp
			}
		}
	}

	statusCode := int(finalResp.StatusCode)
	reason := strings.TrimSpace(finalResp.Reason)
	logger.Info("Received final SIP response for USSD INVITE",
		logger.String("call_id", callID),
		logger.Int("sip_code", statusCode),
		logger.String("reason", reason))

	if statusCode >= 300 {
		// Non-2xx ACK must carry the original INVITE's branch and CSeq on Port-C.
		ackWire := u.buildSIPWireRequest(
			"ACK",
			targetURI,
			targetURI,
			callID,
			cseq,
			inviteBranch,
			localTag,
			sess.remoteTag,
			nil,
			"",
			nil,
			nil,
		)
		_ = s.transportRuntime.enqueueWrite(context.Background(), ackWire)
		cleanupSession()
		if provisionalErr != "" || provisionalText != "" {
			res, err := buildUSSDResultFromParts(callID, provisionalText, provisionalLang, provisionalErr, true, statusCode)
			return res, statusCode, err
		}
		return nil, statusCode, formatCarrierUSSDRejection(statusCode, reason, s.cfg.MCC, s.cfg.MNC)
	}

	// 2xx OK to INVITE: send dialog ACK immediately.
	ackTarget := sess.targetURI
	if sess.remoteTarget != "" {
		ackTarget = sess.remoteTarget
	}
	ackWire := u.buildSIPWireRequest(
		"ACK",
		ackTarget,
		targetURI,
		callID,
		cseq,
		sip.GenerateBranchN(16),
		localTag,
		sess.remoteTag,
		sess.routeSet,
		"",
		nil,
		nil,
	)
	_ = s.transportRuntime.enqueueWrite(ctx, ackWire)

	if provisionalText != "" || provisionalErr != "" {
		u.sendInDialogBYE(context.Background(), sess)
		cleanupSession()
		res, err := buildUSSDResultFromParts(callID, provisionalText, provisionalLang, provisionalErr, true, statusCode)
		return res, statusCode, err
	}

	// Standard 3GPP TS 24.390 flow: wait for inbound SIP INFO or SIP BYE carrying <ussd-data>.
	select {
	case <-reqCtx.Done():
		u.sendInDialogBYE(context.Background(), sess)
		cleanupSession()
		return nil, statusCode, fmt.Errorf("IMS USSD 会话已建立 (SIP %d)，但运营商未下发 USSD 内容", statusCode)
	case ev, ok := <-sess.events:
		if !ok {
			cleanupSession()
			return &messaging.USSDResult{
				Text:      "运营商已结束 USSD 会话（无返回文本）",
				SessionID: callID,
				Ended:     true,
				SIPCode:   statusCode,
			}, statusCode, nil
		}
		if ev.ended {
			cleanupSession()
		}
		res, err := buildUSSDResultFromParts(callID, ev.text, ev.language, ev.errorCode, ev.ended, statusCode)
		return res, statusCode, err
	}
}

func (u *ussdRuntime) ContinueUSSD(ctx context.Context, sessionID, input string) (*messaging.USSDResult, error) {
	if u == nil || u.service == nil || u.service.transportRuntime == nil {
		return nil, fmt.Errorf("IMS 隧道未就绪")
	}
	trimmedID := strings.TrimSpace(sessionID)
	reply := strings.TrimSpace(input)
	if reply == "" {
		return nil, fmt.Errorf("回复内容不能为空")
	}
	u.mu.Lock()
	sess := u.sessions[trimmedID]
	var infoCSeq uint32
	if sess != nil {
		sess.cseq++
		infoCSeq = sess.cseq
	}
	u.mu.Unlock()
	if sess == nil {
		return u.SendUSSD(ctx, reply)
	}

	xmlPayload, err := voiceclient.BuildUSSDXML(reply)
	if err != nil {
		return nil, err
	}
	responses, unsubscribe, subErr := u.service.transportRuntime.subscribeResponses(sess.callID)
	if subErr == nil {
		defer unsubscribe()
	}
	target := sess.targetURI
	if sess.remoteTarget != "" {
		target = sess.remoteTarget
	}
	infoWire := u.buildSIPWireRequest(
		"INFO",
		target,
		sess.targetURI,
		sess.callID,
		infoCSeq,
		sip.GenerateBranchN(16),
		sess.localTag,
		sess.remoteTag,
		sess.routeSet,
		ussdMIMEContentType,
		xmlPayload,
		[][2]string{
			{"Info-Package", ussdInfoPackage},
			{"Recv-Info", ussdInfoPackage},
		},
	)
	if err := u.service.transportRuntime.enqueueWrite(ctx, infoWire); err != nil {
		return nil, fmt.Errorf("发送 USSD 回复失败: %w", err)
	}

	reqCtx, cancel := context.WithTimeout(ctx, ussdResponseTimeout)
	defer cancel()
	for {
		select {
		case <-reqCtx.Done():
			return nil, fmt.Errorf("等待运营商 USSD 回复超时 (15s)")
		case resp, ok := <-responses:
			if !ok {
				responses = nil
				continue
			}
			if resp == nil || resp.CSeq() == nil || !strings.EqualFold(string(resp.CSeq().MethodName), "INFO") || resp.CSeq().SeqNo != infoCSeq {
				continue
			}
			if resp.StatusCode >= 300 {
				return nil, formatCarrierUSSDRejection(int(resp.StatusCode), strings.TrimSpace(resp.Reason), u.service.cfg.MCC, u.service.cfg.MNC)
			}
			respCT := ""
			if h := resp.GetHeader("Content-Type"); h != nil {
				respCT = h.Value()
			}
			if t, l, e, parsed := extractUSSDFromSIPBody(respCT, resp.Body()); parsed {
				ended := isTerminalUSSDXML(resp.Body())
				if ended {
					_ = u.CancelUSSD(context.Background(), sess.callID)
				}
				return buildUSSDResultFromParts(sess.callID, t, l, e, ended, int(resp.StatusCode))
			}
		case ev, ok := <-sess.events:
			if !ok {
				return &messaging.USSDResult{
					Text:      "USSD 会话已结束",
					SessionID: sess.callID,
					Ended:     true,
					SIPCode:   200,
				}, nil
			}
			res, resErr := buildUSSDResultFromParts(sess.callID, ev.text, ev.language, ev.errorCode, ev.ended, ev.sipCode)
			return res, resErr
		}
	}
}

func (u *ussdRuntime) CancelUSSD(ctx context.Context, sessionID string) error {
	if u == nil {
		return nil
	}
	trimmedID := strings.TrimSpace(sessionID)
	u.mu.Lock()
	sess, ok := u.sessions[trimmedID]
	if ok {
		if !sess.closed {
			sess.closed = true
			close(sess.events)
		}
		delete(u.sessions, trimmedID)
	}
	u.mu.Unlock()
	if ok && sess != nil {
		u.sendInDialogBYE(ctx, sess)
	}
	return nil
}

func (u *ussdRuntime) updateSessionDialog(sess *ussdSession, resp *sip.Response) {
	if sess == nil || resp == nil {
		return
	}
	u.mu.Lock()
	defer u.mu.Unlock()
	if to := resp.To(); to != nil {
		if tag, ok := to.Params.Get("tag"); ok && tag != "" {
			sess.remoteTag = tag
		}
	}
	if contact := resp.GetHeader("Contact"); contact != nil {
		if target := headerAddressURI(contact.Value()); target != "" {
			sess.remoteTarget = target
		}
	}
	if headers := resp.GetHeaders("Record-Route"); len(headers) > 0 {
		routes := make([]string, 0, len(headers))
		for i := len(headers) - 1; i >= 0; i-- {
			if val := strings.TrimSpace(headers[i].Value()); val != "" {
				routes = append(routes, val)
			}
		}
		sess.routeSet = routes
	}
}

func (u *ussdRuntime) sendInDialogPRACK(ctx context.Context, sess *ussdSession, rseq string) {
	if rseq == "" || u.service == nil || u.service.transportRuntime == nil {
		return
	}
	u.mu.Lock()
	sess.cseq++
	cseq := sess.cseq
	inviteCSeq := cseq - 1
	target := sess.targetURI
	if sess.remoteTarget != "" {
		target = sess.remoteTarget
	}
	remoteTag := sess.remoteTag
	routes := append([]string(nil), sess.routeSet...)
	u.mu.Unlock()

	prackWire := u.buildSIPWireRequest(
		"PRACK",
		target,
		sess.targetURI,
		sess.callID,
		cseq,
		sip.GenerateBranchN(16),
		sess.localTag,
		remoteTag,
		routes,
		"",
		nil,
		[][2]string{{"RAck", fmt.Sprintf("%s %d INVITE", rseq, inviteCSeq)}},
	)
	_ = u.service.transportRuntime.enqueueWrite(ctx, prackWire)
}

func (u *ussdRuntime) sendInDialogBYE(ctx context.Context, sess *ussdSession) {
	if sess == nil || u.service == nil || u.service.transportRuntime == nil {
		return
	}
	u.mu.Lock()
	sess.cseq++
	cseq := sess.cseq
	target := sess.targetURI
	if sess.remoteTarget != "" {
		target = sess.remoteTarget
	}
	remoteTag := sess.remoteTag
	routes := append([]string(nil), sess.routeSet...)
	u.mu.Unlock()

	byeWire := u.buildSIPWireRequest(
		"BYE",
		target,
		sess.targetURI,
		sess.callID,
		cseq,
		sip.GenerateBranchN(16),
		sess.localTag,
		remoteTag,
		routes,
		"",
		nil,
		nil,
	)
	_ = u.service.transportRuntime.enqueueWrite(ctx, byeWire)
}

func buildUSSDResultFromParts(callID, text, lang, errCode string, ended bool, sipCode int) (*messaging.USSDResult, error) {
	if errCode != "" && text == "" {
		return nil, fmt.Errorf("运营商返回 USSD 错误码 %s（该卡或当前套餐可能不支持通过 Wi-Fi 通话执行此 USSD 指令）", errCode)
	}
	return &messaging.USSDResult{
		Text:      text,
		Language:  lang,
		SessionID: callID,
		Ended:     ended,
		SIPCode:   sipCode,
		ErrorCode: errCode,
	}, nil
}

func formatCarrierUSSDRejection(statusCode int, reason, mcc, mnc string) error {
	isVodafoneUK := strings.TrimSpace(mcc) == "234" && (strings.TrimSpace(mnc) == "15" || strings.TrimSpace(mnc) == "015")
	carrierHint := "许多海外运营商仅在漫游蜂窝基站（2G/3G/4G）开放 USSD，未在 Wi-Fi 通话 (IMS) 网关部署 USSi 服务"
	if isVodafoneUK {
		carrierHint = "英国 VOXI / Vodafone UK 未在 Wi-Fi 通话 (IMS) 网关开放 USSD 查询（VOXI 为纯线上套餐，查流量/账单请登录 voxi.co.uk，本机号码已在上方状态栏由 IMS 直接下发显示）"
	}
	switch statusCode {
	case 403, 404, 405, 415, 480, 484, 488, 500, 501, 502, 503, 603, 604, 606:
		return fmt.Errorf("运营商 IMS 网关拒绝了该 USSD 指令 (SIP %d %s)：%s。", statusCode, reason, carrierHint)
	default:
		return fmt.Errorf("USSD 请求被运营商拒绝 (SIP %d %s)", statusCode, reason)
	}
}

// deliverPassiveUSSDNotification extracts <ussd-string> from an unsolicited
// inbound SIP MESSAGE / INFO / NOTIFY carrying application/vnd.3gpp.ussd+xml
// and persists it into the user's VoWiFi SMS inbox.
func deliverPassiveUSSDNotification(cfg Config, req *sip.Request) bool {
	if req == nil || (cfg.IncomingSMS == nil && cfg.IncomingSMSMessage == nil) {
		return false
	}
	ct := ""
	if hdr := req.GetHeader("Content-Type"); hdr != nil {
		ct = strings.TrimSpace(hdr.Value())
	}
	lowerCT := strings.ToLower(ct)
	if !strings.Contains(lowerCT, "ussd+xml") && !strings.HasPrefix(lowerCT, "multipart/") {
		return false
	}
	text, _, _, ok := extractUSSDFromSIPBody(ct, req.Body())
	text = strings.TrimSpace(text)
	if !ok || text == "" {
		return false
	}
	sender := strings.TrimSpace(sipMessagePeer(req))
	if sender == "" || strings.Contains(sender, "3gppnetwork.org") {
		sender = "USSD"
	}
	now := time.Now()
	incoming := InboundSMS{
		Sender:       sender,
		Content:      text,
		Timestamp:    now,
		HasTimestamp: true,
	}
	if cfg.IncomingSMSMessage != nil {
		if err := cfg.IncomingSMSMessage(incoming); err != nil {
			logger.Warn("IMS passive USSD inbox persistence failed",
				logger.String("trace_id", strings.TrimSpace(cfg.TraceID)),
				logger.String("error", err.Error()))
		}
		return true
	}
	if cfg.IncomingSMS != nil {
		if err := cfg.IncomingSMS(sender, text, now); err != nil {
			logger.Warn("IMS passive USSD callback failed",
				logger.String("trace_id", strings.TrimSpace(cfg.TraceID)),
				logger.String("error", err.Error()))
		}
		return true
	}
	return false
}
