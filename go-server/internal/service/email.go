package service

import (
	"bytes"
	"context"
	"fmt"
	"html/template"
	"strings"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/wneessen/go-mail"
)

// Email sends transactional + bulk mail. Mirrors the Kotlin EmailService:
//   - recovery, delete, email confirmation, welcome messages
//   - bulk admin mail with per-recipient templating
type Email struct {
	cfg  *config.Config
	tmpl *template.Template
}

func NewEmail(cfg *config.Config, tmpl *template.Template) *Email {
	return &Email{cfg: cfg, tmpl: tmpl}
}

// client builds an SMTP client honoring the port convention from Kotlin MailHelper:
// 465 → SSL on-connect, 587 → STARTTLS, else plain.
func (e *Email) client() (*mail.Client, error) {
	opts := []mail.Option{
		mail.WithPort(e.cfg.MailPort),
		mail.WithUsername(e.cfg.MailUsername),
		mail.WithPassword(e.cfg.MailPassword),
		mail.WithSMTPAuth(mail.SMTPAuthPlain),
	}
	switch e.cfg.MailPort {
	case 465:
		opts = append(opts, mail.WithSSLPort(false))
	case 587:
		opts = append(opts, mail.WithTLSPortPolicy(mail.TLSMandatory))
	default:
		opts = append(opts, mail.WithTLSPolicy(mail.NoTLS))
	}
	return mail.NewClient(e.cfg.MailHost, opts...)
}

// SendHTML sends a single HTML email.
func (e *Email) SendHTML(ctx context.Context, to, subject, htmlBody string) error {
	return e.send(ctx, to, subject, "", htmlBody)
}

// SendDocument sends one email in the shared layout.
func (e *Email) SendDocument(ctx context.Context, to, subject string, document EmailDocument) error {
	htmlBody, err := document.HTML()
	if err != nil {
		return err
	}
	return e.send(ctx, to, subject, document.PlainText(), htmlBody)
}

func (e *Email) send(ctx context.Context, to, subject, text, htmlBody string) error {
	m := mail.NewMsg()
	if err := m.From(e.cfg.MailFrom); err != nil {
		return err
	}
	if err := m.To(to); err != nil {
		return err
	}
	m.Subject(subject)
	if err := setEmailBody(m, text, htmlBody); err != nil {
		return err
	}
	c, err := e.client()
	if err != nil {
		return err
	}
	return c.DialAndSendWithContext(ctx, m)
}

// SendTemplated renders a named template with vars and sends the result.
func (e *Email) SendTemplated(ctx context.Context, to, subject, tmplName string, vars any) error {
	if e.tmpl == nil {
		return fmt.Errorf("no templates loaded")
	}
	var buf bytes.Buffer
	if err := e.tmpl.ExecuteTemplate(&buf, tmplName, vars); err != nil {
		return err
	}
	return e.SendHTML(ctx, to, subject, buf.String())
}

// viewLink builds a direct link to a public view route from a bare token.
func (e *Email) viewLink(route, token string) string {
	var baseURL string
	if e.cfg != nil {
		baseURL = e.cfg.PublicWebURL()
	}
	return strings.TrimRight(baseURL, "/") + route + token
}

// SendEmailConfirmation emails a direct link to confirm the user's address.
// token is the bare email_confirmation_url value.
func (e *Email) SendEmailConfirmation(ctx context.Context, username, to, token string) error {
	document := actionEmail(actionEmailData{
		Heading: "Confirm your email",
		Name:    username,
		Intro:   "Thanks for joining Stick-It! Please confirm your email address to finish setting up your account. This link expires in 24 hours.",
		Button:  "Confirm email",
		URL:     e.viewLink("/public/email-confirmation/", token),
		Note:    "If you didn’t create a Stick-It account, you can safely ignore this email.",
	})
	return e.SendDocument(ctx, to, "Confirm your email", document)
}

func deliverEmailConfirmation(ctx context.Context, mailer *Email, username, to, token string) error {
	if mailer == nil {
		return ErrEmailDeliveryUnavailable
	}
	if err := mailer.SendEmailConfirmation(ctx, username, to, token); err != nil {
		return fmt.Errorf("%w: %v", ErrEmailDeliveryUnavailable, err)
	}
	return nil
}

// SendPasswordRecovery emails a direct link to reset the user's password.
// token is the bare reset_password_url value.
func (e *Email) SendPasswordRecovery(ctx context.Context, username, to, token string) error {
	document := actionEmail(actionEmailData{
		Heading: "Reset your password",
		Name:    username,
		Intro:   "We received a request to reset your Stick-It password. Click the button below to choose a new one. This link expires in 10 minutes.",
		Button:  "Reset password",
		URL:     e.viewLink("/public/recover/", token),
		Note:    "If you didn’t request this, you can safely ignore this email — your password won’t change.",
	})
	return e.SendDocument(ctx, to, "Password recovery", document)
}

// SendDeleteAccount emails a direct link to confirm account deletion.
// token is the bare deletion_url value; code, when set, is shown to the user.
func (e *Email) SendDeleteAccount(ctx context.Context, username, to, token, code string) error {
	document := actionEmail(actionEmailData{
		Heading: "Delete your account",
		Name:    username,
		Intro:   "We received a request to delete your Stick-It account. Enter the code below in the app, or use the button to confirm on the web. The code and link expire in 10 minutes.",
		Button:  "Delete account",
		URL:     e.viewLink("/public/delete-account/", token),
		Code:    code,
		Note:    "If you didn’t request this, please ignore this email and your account will stay active.",
	})
	return e.SendDocument(ctx, to, "Delete your account", document)
}

// actionEmailData is the content of a transactional email with one action.
type actionEmailData struct {
	Heading string
	Name    string // recipient's username, used in the greeting
	Intro   string // paragraph above the button
	Code    string // optional code to highlight (delete flow)
	Button  string // action label
	URL     string // action link, also shown as text
	Note    string // small print below the button
}

func actionEmail(d actionEmailData) EmailDocument {
	blocks := []EmailBlock{
		{Kind: EmailParagraph, Text: "Hi " + d.Name + ","},
		{Kind: EmailParagraph, Text: d.Intro},
	}
	if d.Code != "" {
		blocks = append(blocks, EmailBlock{Kind: EmailCode, Text: d.Code})
	}
	return EmailDocument{Heading: d.Heading, Blocks: append(blocks,
		EmailBlock{Kind: EmailButton, Text: d.Button, URL: d.URL},
		EmailBlock{Kind: EmailNote, Text: d.Note},
		EmailBlock{Kind: EmailFallback, URL: d.URL},
	)}
}

// SendBulk sends caller-provided HTML to many recipients as it is.
func (e *Email) SendBulk(ctx context.Context, recipients []string, subject, htmlBody string) error {
	for _, to := range recipients {
		if err := e.SendHTML(ctx, to, subject, htmlBody); err != nil {
			return fmt.Errorf("send to %s: %w", to, err)
		}
	}
	return nil
}

// SendBulkText sends the same plain-text message to many recipients in the
// shared layout.
func (e *Email) SendBulkText(ctx context.Context, recipients []string, subject, message string) error {
	document := textDocument(subject, message)
	for _, to := range recipients {
		if err := e.SendDocument(ctx, to, subject, document); err != nil {
			return fmt.Errorf("send to %s: %w", to, err)
		}
	}
	return nil
}

func (e *Email) SendReport(ctx context.Context, username, report, message string) error {
	if e.cfg.MailUsername == "" {
		return fmt.Errorf("report inbox is not configured")
	}
	return e.SendDocument(ctx, e.cfg.MailUsername, "User Report: "+report, reportEmail(username, report, message))
}

func reportEmail(username, report, message string) EmailDocument {
	document := textDocument("User report", message)
	document.Blocks = append([]EmailBlock{
		{Kind: EmailParagraph, Text: "Report from user " + username + ": " + report},
	}, document.Blocks...)
	return document
}
