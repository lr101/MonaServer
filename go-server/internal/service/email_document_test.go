package service

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"flag"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"

	"github.com/wneessen/go-mail"
)

var update = flag.Bool("update", false, "rewrite the generated admin email preview files")

func renderDocument(t *testing.T, document EmailDocument) string {
	t.Helper()
	rendered, err := document.HTML()
	if err != nil {
		t.Fatalf("render email: %v", err)
	}
	return rendered
}

func TestEmailDocumentEscapesEveryValue(t *testing.T) {
	const markup = `<script>x</script>`
	rendered := renderDocument(t, EmailDocument{Heading: markup, Blocks: []EmailBlock{
		{Kind: EmailParagraph, Text: markup},
		{Kind: EmailParagraph, Inlines: []EmailInline{{Text: markup, Code: true}, {Text: markup, URL: "javascript:alert(1)"}}},
		{Kind: EmailCode, Text: markup},
		{Kind: EmailButton, Text: markup, URL: `https://app.example/"onclick="x`},
		{Kind: EmailLinkButton, Text: markup, URL: "javascript:alert(1)"},
		{Kind: EmailFallback, URL: "javascript:alert(1)"},
		{Kind: EmailNote, Text: markup},
	}})
	for _, forbidden := range []string{"<script", `href="javascript:`, `"onclick=`} {
		if strings.Contains(rendered, forbidden) {
			t.Errorf("email contains %q:\n%s", forbidden, rendered)
		}
	}
}

func TestEmailDocumentKeepsCodesOutOfThePreheader(t *testing.T) {
	document := loginLinkDocument("Sign in", "Hi {{username}}\nuse {{login_code}} now\n\n{{login_code}}",
		loginLinkTemplateValues{Username: "alice", LoginCode: "A2B4C6"})
	if got, want := document.Preheader(), "Hi alice use now"; got != want {
		t.Fatalf("preheader = %q, want %q", got, want)
	}
}

func TestEmailBodyCarriesTextAndEmbeddedLogo(t *testing.T) {
	document := textDocument("Notice", "First\n\nSecond")
	message := mail.NewMsg()
	if err := setEmailBody(message, document.PlainText(), renderDocument(t, document)); err != nil {
		t.Fatalf("set body: %v", err)
	}
	var output bytes.Buffer
	if _, err := message.WriteTo(&output); err != nil {
		t.Fatalf("write message: %v", err)
	}
	for _, want := range []string{"multipart/related", "multipart/alternative", "text/plain", "text/html", "image/png", "<" + emailLogoContentID + ">"} {
		if !strings.Contains(output.String(), want) {
			t.Errorf("message has no %q", want)
		}
	}
}

// The admin email editor previews this layout in the browser. This test keeps
// its copy current and records what the server renders for a few templates, so
// the admin tests can check that the preview matches.
func TestAdminEmailPreview(t *testing.T) {
	root := filepath.Join("..", "..", "..", "admin-web")
	if _, err := os.Stat(root); os.IsNotExist(err) {
		t.Skip("admin-web is not checked out")
	}
	block := func(block EmailBlock) string {
		var output bytes.Buffer
		if err := emailLayout.ExecuteTemplate(&output, "block", block); err != nil {
			t.Fatalf("render block: %v", err)
		}
		return output.String()
	}
	inline := func(inline EmailInline) string {
		var output bytes.Buffer
		if err := emailLayout.ExecuteTemplate(&output, "inline", inline); err != nil {
			t.Fatalf("render inline: %v", err)
		}
		return output.String()
	}
	page := renderDocument(t, EmailDocument{Heading: "__TEXT__", Blocks: []EmailBlock{{Kind: EmailCode, Text: "__BLOCKS__"}}})
	page = strings.Replace(page, block(EmailBlock{Kind: EmailCode, Text: "__BLOCKS__"}), "__BLOCKS__", 1)
	layout := encodeJSON(t, map[string]string{
		"logoId":     "cid:" + emailLogoContentID,
		"logo":       "data:image/png;base64," + base64.StdEncoding.EncodeToString(emailLogo),
		"page":       page,
		"paragraph":  block(EmailBlock{Kind: EmailParagraph, Text: "__TEXT__"}),
		"code":       block(EmailBlock{Kind: EmailCode, Text: "__TEXT__"}),
		"button":     block(EmailBlock{Kind: EmailLinkButton, Text: loginLinkLabel, URL: "__URL__"}),
		"inlineCode": inline(EmailInline{Code: true, Text: "__TEXT__"}),
		"inlineLink": inline(EmailInline{Text: loginLinkLabel, URL: "__URL__"}),
	})
	compareGenerated(t, filepath.Join(root, "src", "email-layout.js"),
		"// Generated from go-server/internal/service/email_document.go. Do not edit.\n// Run go test ./internal/service -run TestAdminEmailPreview -update\nexport default "+layout+";\n")

	sample := loginLinkTemplateValues{
		Username: "Alex", Email: "alex@example.com", LoginLink: "https://example.com/login?token=example",
		LoginCode: "A2B4C6", ExpiresIn: "24 hours", AppName: LoginLinkAppName,
	}
	preheader := regexp.MustCompile(`<div style="display:none;[^>]*>[^<]*</div>`)
	type fixture struct{ Subject, Body, HTML string }
	fixtures := []fixture{
		{Subject: "Sign in to {{app_name}}", Body: "Hello {{username}},\n\nEnter this code:\n{{login_code}}\n\nPrefer the link?\n  {{ login_link }}  \n\nExpires in {{expires_in}}."},
		{Subject: "One paragraph", Body: "Use {{login_code}} or {{login_link}}, {{email}}.\nSecond line"},
		{Subject: `"Quotes" & <tags> + 'more'`, Body: "\n\n\"Quotes\" & <b>tags</b> + 'more'\n   \n\n\nindent\n  kept\n{{login_code}}\n{{login_link}}\nafter\n"},
	}
	for index := range fixtures {
		item := &fixtures[index]
		item.HTML = preheader.ReplaceAllString(renderDocument(t, loginLinkDocument(renderLoginLinkText(item.Subject, sample), item.Body, sample)), "")
	}
	compareGenerated(t, filepath.Join(root, "test", "email-fixtures.json"), encodeJSON(t, fixtures)+"\n")
}

func encodeJSON(t *testing.T, value any) string {
	t.Helper()
	var output bytes.Buffer
	encoder := json.NewEncoder(&output)
	encoder.SetEscapeHTML(false)
	encoder.SetIndent("", "  ")
	if err := encoder.Encode(value); err != nil {
		t.Fatalf("encode: %v", err)
	}
	return strings.TrimSpace(output.String())
}

func compareGenerated(t *testing.T, path, want string) {
	t.Helper()
	if *update {
		if err := os.WriteFile(path, []byte(want), 0o644); err != nil {
			t.Fatal(err)
		}
		return
	}
	got, err := os.ReadFile(path)
	if err != nil || string(got) != want {
		t.Errorf("%s is out of date; run go test ./internal/service -run TestAdminEmailPreview -update", path)
	}
}
