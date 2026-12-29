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

type Email struct {
	cfg  *config.Config
	tmpl *template.Template
}

func NewEmail(cfg *config.Config, tmpl *template.Template) *Email {
	return &Email{cfg: cfg, tmpl: tmpl}
}

// External: mail servers expect TLS from the start on port 465 and STARTTLS on port 587.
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

func (e *Email) SendHTML(ctx context.Context, to, subject, htmlBody string) error {
	return e.send(ctx, to, subject, "", htmlBody)
}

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

func (e *Email) viewLink(route, token string) string {
	var baseURL string
	if e.cfg != nil {
		baseURL = e.cfg.PublicWebURL()
	}
	return strings.TrimRight(baseURL, "/") + route + token
}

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

type actionEmailData struct {
	Heading string
	Name    string
	Intro   string
	Code    string
	Button  string
	URL     string
	Note    string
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

func (e *Email) SendBulk(ctx context.Context, recipients []string, subject, htmlBody string) error {
	for _, to := range recipients {
		if err := e.SendHTML(ctx, to, subject, htmlBody); err != nil {
			return fmt.Errorf("send to %s: %w", to, err)
		}
	}
	return nil
}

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
