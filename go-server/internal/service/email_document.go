package service

import (
	"bytes"
	_ "embed"
	"html/template"
	"strings"

	"github.com/wneessen/go-mail"
)

// The email palette follows the light color scheme of the app
// (flutter/lib/util/theme/data/material_theme.dart).
const (
	emailPage       = "#F3F5F8" // surface
	emailCard       = "#FFFFFF" // surfaceContainer
	emailLine       = "#DCE2E9" // outlineVariant
	emailText       = "#171C22" // onSurface
	emailMuted      = "#525B66" // onSurfaceVariant
	emailButton     = "#E88F1D" // primaryContainer, the filled button
	emailButtonText = "#1F0E00" // onPrimaryContainer
	emailAccent     = "#8A4B00" // primaryOnSurface
	emailCode       = "#FFE9D8" // primary at 30% on white, the selected chip
	emailCodeText   = "#422100" // onPrimary
)

const emailLogoContentID = "stick-it-logo"

//go:embed assets/email-logo.png
var emailLogo []byte

// EmailDocument is the structured content of one email. It holds plain text
// only: the shared layout escapes every value, so no caller can add markup.
type EmailDocument struct {
	Heading string       `json:"heading"`
	Blocks  []EmailBlock `json:"blocks"`
}

type EmailBlockKind string

const (
	EmailParagraph  EmailBlockKind = "paragraph"
	EmailNote       EmailBlockKind = "note"        // muted small print
	EmailCode       EmailBlockKind = "code"        // one-time code on its own row
	EmailButton     EmailBlockKind = "button"      // the main action
	EmailLinkButton EmailBlockKind = "link_button" // an alternative to the main action
	EmailFallback   EmailBlockKind = "fallback"    // the button's address, to copy
)

type EmailBlock struct {
	Kind EmailBlockKind `json:"kind"`
	Text string         `json:"text,omitempty"`
	URL  string         `json:"url,omitempty"`
	// Inlines replaces Text in paragraphs that contain a code or link.
	Inlines []EmailInline `json:"inlines,omitempty"`
}

// EmailInline is a run of text, a one-time code, or a link when URL is set.
type EmailInline struct {
	Text string `json:"text"`
	Code bool   `json:"code,omitempty"`
	URL  string `json:"url,omitempty"`
}

func (b EmailBlock) Content() []EmailInline {
	if len(b.Inlines) > 0 {
		return b.Inlines
	}
	return []EmailInline{{Text: b.Text}}
}

// Lines lets the layout keep line breaks inside a run of text.
func (i EmailInline) Lines() []string { return strings.Split(i.Text, "\n") }

// Preheader is the hidden text mail apps show next to the subject. Codes are
// left out so they do not appear in notifications because of it.
func (d EmailDocument) Preheader() string {
	const limit = 120
	var words []string
	for _, block := range d.Blocks {
		if block.Kind != EmailParagraph {
			continue
		}
		for _, inline := range block.Content() {
			if !inline.Code {
				words = append(words, strings.Fields(inline.Text)...)
			}
		}
	}
	text := []rune(strings.Join(words, " "))
	if len(text) > limit {
		return string(text[:limit]) + "…"
	}
	return string(text)
}

// PlainText is the text alternative for clients that do not show HTML.
func (d EmailDocument) PlainText() string {
	var parts []string
	for _, block := range d.Blocks {
		switch block.Kind {
		case EmailFallback: // the button already prints its address
		case EmailButton, EmailLinkButton:
			parts = append(parts, block.Text+":\n"+block.URL)
		default:
			var text strings.Builder
			for _, inline := range block.Content() {
				text.WriteString(inline.Text)
				if inline.URL != "" {
					text.WriteString(" (" + inline.URL + ")")
				}
			}
			parts = append(parts, text.String())
		}
	}
	return strings.Join(parts, "\n\n")
}

// textDocument lays out plain text, with blank lines separating paragraphs.
func textDocument(heading, text string) EmailDocument {
	document := EmailDocument{Heading: heading}
	for _, paragraph := range splitParagraphs(text) {
		document.Blocks = append(document.Blocks, EmailBlock{Kind: EmailParagraph, Text: strings.Join(paragraph, "\n")})
	}
	return document
}

func splitParagraphs(text string) [][]string {
	var paragraphs [][]string
	var current []string
	for _, line := range strings.Split(strings.ReplaceAll(text, "\r\n", "\n"), "\n") {
		if strings.TrimSpace(line) != "" {
			current = append(current, line)
		} else if len(current) > 0 {
			paragraphs = append(paragraphs, current)
			current = nil
		}
	}
	if len(current) > 0 {
		paragraphs = append(paragraphs, current)
	}
	return paragraphs
}

func (d EmailDocument) HTML() (string, error) {
	var output bytes.Buffer
	if err := emailLayout.ExecuteTemplate(&output, "layout", d); err != nil {
		return "", err
	}
	return output.String(), nil
}

// setEmailBody adds the text and HTML versions, and the logo when the HTML
// uses it. The logo travels with the email because mail apps block remote images.
func setEmailBody(message *mail.Msg, text, htmlBody string) error {
	if text == "" {
		message.SetBodyString(mail.TypeTextHTML, htmlBody)
	} else {
		message.SetBodyString(mail.TypeTextPlain, text)
		if htmlBody != "" {
			message.AddAlternativeString(mail.TypeTextHTML, htmlBody)
		}
	}
	if !strings.Contains(htmlBody, "cid:"+emailLogoContentID) {
		return nil
	}
	return message.EmbedReader("stick-it.png", bytes.NewReader(emailLogo),
		mail.WithFileContentID("<"+emailLogoContentID+">"), mail.WithFileContentType("image/png"))
}

var emailColors = strings.NewReplacer(
	"$page", emailPage, "$card", emailCard, "$line", emailLine, "$text", emailText, "$muted", emailMuted,
	"$buttonText", emailButtonText, "$button", emailButton, "$accent", emailAccent,
	"$codeText", emailCodeText, "$code", emailCode,
	"$font", "Signika,-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif",
)

// Mail apps ignore most stylesheets, so the layout uses tables and inline
// styles. The mso comments give Outlook on Windows a fixed width, because it
// does not support max-width.
//
// The admin email editor previews this layout. After changing it, run
// go test ./internal/service -run TestAdminEmailPreview -update
var emailLayout = template.Must(template.New("email").Funcs(template.FuncMap{
	"outlookStart": func() template.HTML {
		return `<!--[if mso]><table role="presentation" width="560" align="center" cellpadding="0" cellspacing="0"><tr><td><![endif]-->`
	},
	"outlookEnd": func() template.HTML { return `<!--[if mso]></td></tr></table><![endif]-->` },
}).Parse(emailColors.Replace(`
{{- define "layout" -}}
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light">
<meta name="supported-color-schemes" content="light">
<title>{{.Heading}}</title>
<style>
@media (max-width:480px){.page{padding:20px 12px 28px!important}.card{padding:28px 20px 12px!important}}
</style>
</head>
<body style="margin:0;padding:0;background-color:$page;">
{{with .Preheader}}<div style="display:none;max-height:0;overflow:hidden;opacity:0;">{{.}}</div>{{end}}
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="$page" style="background-color:$page;">
<tr><td class="page" align="center" style="padding:36px 16px 44px;">
{{outlookStart}}
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;margin:0 auto;text-align:left;font-family:$font;">
<tr><td style="padding:0 4px 18px;">
<table role="presentation" cellpadding="0" cellspacing="0"><tr>
<td style="padding-right:12px;"><img src="cid:` + emailLogoContentID + `" width="44" height="44" alt="" style="display:block;border:0;border-radius:12px;"></td>
<td style="font-family:$font;font-size:21px;line-height:1.2;font-weight:700;color:$text;">Stick-It</td>
</tr></table>
</td></tr>
<tr><td class="card" bgcolor="$card" style="padding:36px 36px 20px;background-color:$card;border:1px solid $line;border-radius:20px;font-family:$font;font-size:16px;line-height:1.6;color:$text;overflow-wrap:break-word;word-break:break-word;">
<h1 style="margin:0 0 20px;font-size:26px;line-height:1.25;font-weight:700;color:$text;">{{.Heading}}</h1>
{{range .Blocks}}{{template "block" .}}{{end}}
</td></tr>
<tr><td style="padding:20px 4px 0;font-family:$font;font-size:13px;line-height:1.5;color:$muted;">© Stick-It · This is an automated message, please don’t reply.</td></tr>
</table>
{{outlookEnd}}
</td></tr>
</table>
</body>
</html>
{{- end -}}

{{- define "block" -}}
{{- if eq .Kind "code" -}}
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:4px 0 20px;"><tr><td align="center" bgcolor="$code" style="padding:18px 8px 18px 16px;background-color:$code;border-radius:14px;font-family:$font;font-size:32px;line-height:1.2;font-weight:700;letter-spacing:8px;color:$codeText;">{{.Text}}</td></tr></table>
{{- else if eq .Kind "button" -}}
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:4px 0 24px;"><tr><td align="center" bgcolor="$button" style="background-color:$button;border-radius:14px;"><a href="{{.URL}}" style="display:inline-block;padding:13px 28px;border:1px solid $button;border-radius:14px;font-family:$font;font-size:16px;line-height:1.4;font-weight:700;color:$buttonText;text-decoration:none;">{{.Text}}</a></td></tr></table>
{{- else if eq .Kind "link_button" -}}
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:4px 0 24px;"><tr><td align="center" bgcolor="$card" style="background-color:$card;border-radius:14px;"><a href="{{.URL}}" style="display:inline-block;padding:11px 24px;border:1px solid $line;border-radius:14px;font-family:$font;font-size:16px;line-height:1.4;font-weight:600;color:$accent;text-decoration:none;">{{.Text}}</a></td></tr></table>
{{- else if eq .Kind "fallback" -}}
<p style="margin:0 0 16px;padding-top:16px;border-top:1px solid $line;font-size:13px;line-height:1.5;color:$muted;">If the button doesn’t work, copy and paste this link into your browser:<br><a href="{{.URL}}" style="color:$accent;word-break:break-all;">{{.URL}}</a></p>
{{- else if eq .Kind "note" -}}
<p style="margin:0 0 16px;font-size:14px;color:$muted;">{{range .Content}}{{template "inline" .}}{{end}}</p>
{{- else -}}
<p style="margin:0 0 16px;">{{range .Content}}{{template "inline" .}}{{end}}</p>
{{- end}}
{{end -}}

{{- define "inline" -}}
{{- if .URL -}}<a href="{{.URL}}" style="font-weight:600;color:$accent;">{{.Text}}</a>
{{- else if .Code -}}<strong style="letter-spacing:1px;">{{.Text}}</strong>
{{- else}}{{range $index, $row := .Lines}}{{if $index}}<br>{{end}}{{$row}}{{end}}{{end -}}
{{- end -}}
`)))
