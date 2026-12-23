package service

import (
	"context"
	"errors"
	"net"
	"strings"

	"github.com/wneessen/go-mail"
)

// SMTPEmailProvider adapts the existing Email transport to the structured
// delivery seam. A missing Email/config is reported as disabled instead of a
// false success.
type SMTPEmailProvider struct{ email *Email }

func NewSMTPEmailProvider(email *Email) *SMTPEmailProvider { return &SMTPEmailProvider{email: email} }

func (p *SMTPEmailProvider) SendEmail(ctx context.Context, message RenderedEmail) ProviderResult {
	if p == nil || p.email == nil || p.email.cfg == nil || strings.TrimSpace(p.email.cfg.MailHost) == "" {
		return ProviderResult{Outcome: ProviderDisabled, ErrorCode: "provider_disabled"}
	}
	if !validRecipient(message.To) || hasControlHeaderByte(message.Subject) {
		return ProviderResult{Outcome: ProviderPermanentFailure, ErrorCode: "invalid_email_message"}
	}
	msg := mail.NewMsg()
	if err := msg.From(p.email.cfg.MailFrom); err != nil {
		return ProviderResult{Outcome: ProviderPermanentFailure, ErrorCode: "invalid_sender"}
	}
	if err := msg.To(message.To); err != nil {
		return ProviderResult{Outcome: ProviderPermanentFailure, ErrorCode: "invalid_recipient"}
	}
	msg.Subject(message.Subject)
	if err := setEmailBody(msg, message.Text, message.HTML); err != nil {
		return ProviderResult{Outcome: ProviderPermanentFailure, ErrorCode: "invalid_email_message"}
	}
	client, err := p.email.client()
	if err != nil {
		return ProviderResult{Outcome: ProviderPermanentFailure, ErrorCode: "smtp_configuration"}
	}
	if err := client.DialAndSendWithContext(ctx, msg); err != nil {
		return classifySMTPError(ctx, err)
	}
	return ProviderResult{Outcome: ProviderAccepted}
}

func classifySMTPError(ctx context.Context, err error) ProviderResult {
	if err == nil {
		return ProviderResult{Outcome: ProviderAccepted}
	}
	if ctx != nil && ctx.Err() != nil {
		// Once SMTP has begun, cancellation cannot prove whether the server
		// accepted the message. Preserve uncertainty for bounded retry policy.
		return ProviderResult{Outcome: ProviderUnknownDelivery, ErrorCode: "ack_timeout"}
	}
	var netErr net.Error
	// net.Error.Temporary is deprecated; non-timeout transient failures are
	// matched by the message checks below.
	if errors.As(err, &netErr) && netErr.Timeout() {
		return ProviderResult{Outcome: ProviderTransientFailure, ErrorCode: "smtp_timeout"}
	}
	text := strings.ToLower(err.Error())
	if strings.Contains(text, "timeout") || strings.Contains(text, "temporar") || strings.Contains(text, "connection") || strings.Contains(text, "unavailable") || strings.Contains(text, "try again") {
		return ProviderResult{Outcome: ProviderTransientFailure, ErrorCode: RedactProviderError(err)}
	}
	if strings.Contains(text, "mailbox") || strings.Contains(text, "recipient") || strings.Contains(text, "address") || strings.Contains(text, "5.") {
		return ProviderResult{Outcome: ProviderPermanentFailure, ErrorCode: "smtp_rejected"}
	}
	return ProviderResult{Outcome: ProviderUnknownDelivery, ErrorCode: "smtp_unknown"}
}
