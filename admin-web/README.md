# MonaServer admin web

The administrator app: a React single-page app built with Vite. It works on
phones and desktops.

It has **no login**. Everyone who can open it is an administrator, so it must
only be reachable from the VPN. See
[`docs/DEPLOYMENT.md`](../docs/DEPLOYMENT.md).

| Page | What it does |
|---|---|
| Dashboard | Totals and 7-day growth, active users, sign-ups and pins per day, open reports, email delivery |
| Users | Search, edit, verify an email, send a sign-in link or password reset, make someone a moderator in the app |
| Emails | Write an email, preview it, test it on one user, send it to all eligible users |
| Reports | Review, resolve or dismiss, add notes |
| Activity | What was changed and when |

## Emails with sign-in links

Every email contains a personal one-time sign-in link and code, valid for 24
hours. The message must include `{{login_link}}` and `{{login_code}}`; the
editor lists the other variables. Sending goes to accounts with a verified email
and no sign-in restriction. Accounts that turned off general emails are skipped
unless you untick the option.

You write plain text; the server puts it in the same layout as every other
Stick-It email, with the subject as the heading. A blank line starts a new
paragraph. `{{login_code}}` alone on a line becomes a highlighted code, and
`{{login_link}}` alone on a line becomes a button. The preview shows the result.
Its layout, `src/email-layout.js`, is generated from
`go-server/internal/service/email_document.go`: after changing the layout, run
`go test ./internal/service -run TestAdminEmailPreview -update` in `go-server/`.

Sending runs in the browser tab, so keep the tab open. Progress is saved in that
browser. An interrupted send can be resumed, and resuming never emails anyone
twice. Editing or archiving an email stops a send that is still running.

The server needs `PUBLIC_EMAIL_LOGIN=true` and the email settings from
[`.env.example`](../.env.example).

## Development

```sh
npm ci
npm run dev    # proxies the API to http://127.0.0.1:8090, or $ADMIN_API
npm test
npm run build
```

The root [`Dockerfile`](../Dockerfile) builds this app into the combined image.
`admin-web/Dockerfile` builds only the static files; a proxy in front of it must
send `/api/v3/admin/` to the admin listener and keep the original `Host` header,
because the server compares it with the browser's origin.
