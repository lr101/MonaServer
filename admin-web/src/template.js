// Email template rules. These mirror login_link_template.go so mistakes show up
// while writing; the server validates again when it sends.

export const variables = [
  { name: 'username', description: 'The recipient’s username', subject: false },
  { name: 'email', description: 'The address receiving the email', subject: false },
  { name: 'login_code', description: 'Six-character one-time sign-in code', subject: false },
  { name: 'login_link', description: 'One-time sign-in link, valid for 24 hours', subject: false },
  { name: 'expires_in', description: 'The link lifetime, shown as “24 hours”', subject: true },
  { name: 'app_name', description: 'The app name, Stick-It', subject: true },
];

export const newCampaign = {
  name: '',
  subject: 'Sign in to {{app_name}}',
  body: 'Hello {{username}},\n\nEnter this one-time code in the app to sign in to {{app_name}}:\n{{login_code}}\n\nPrefer the link?\n{{login_link}}\n\nThe code and link expire in {{expires_in}}. If you did not request this email, you can ignore it.',
  status: 'draft',
};

const placeholder = /{{\s*([a-z_]+)\s*}}/g;
const names = (text) => [...text.matchAll(placeholder)].map((match) => match[1]);
const bytes = (text) => new TextEncoder().encode(text).length;

export function templateProblem({ subject, body }) {
  subject = subject?.trim() ?? '';
  body = body?.trim() ?? '';
  if (!subject || !body) return 'Add both a subject and a message.';
  if (/[\r\n]/.test(subject)) return 'Keep the subject on one line.';
  if (bytes(subject) > 200 || bytes(body) > 10_000) return 'Keep the subject within 200 bytes and the message within 10,000 bytes.';
  for (const text of [subject, body]) {
    const rest = text.replace(placeholder, '');
    if (rest.includes('{{') || rest.includes('}}') || names(text).some((name) => !variables.some((variable) => variable.name === name))) {
      return 'Use only the listed variables, written with double braces, such as {{username}}.';
    }
  }
  if (names(subject).some((name) => !variables.find((variable) => variable.name === name).subject)) {
    return 'Only {{app_name}} and {{expires_in}} can be used in the subject.';
  }
  for (const required of ['login_link', 'login_code']) {
    if (!names(body).includes(required)) return `Add {{${required}}} to the message so recipients can sign in.`;
  }
  if (worstCaseBytes(subject) > 200 || worstCaseBytes(body) > 10_000 || worstCaseBytes(body, true) > 20_000) {
    return 'The personalized email could become too large. Shorten it or remove repeated variables.';
  }
  return null;
}

const maximumBytes = { username: 1020, email: 320, login_code: 6, login_link: 1586, expires_in: 9, app_name: 8 };

function worstCaseBytes(text, html = false) {
  const escaped = { '&': 5, '<': 4, '>': 4, '"': 5, "'": 5, '\n': 5 };
  const fixed = text.replace(placeholder, '');
  let size = bytes(fixed);
  if (html) for (const character of fixed) size += escaped[character] ? escaped[character] - 1 : 0;
  for (const name of names(text)) {
    size += html ? maximumBytes[name] * 6 + (name === 'login_link' ? 22 : 0) : maximumBytes[name];
  }
  return size;
}

export function preview(text) {
  const sample = {
    username: 'Alex', email: 'alex@example.com', app_name: 'Stick-It', expires_in: '24 hours',
    login_code: 'A2B4C6', login_link: 'https://example.com/login?token=example',
  };
  return text.replace(placeholder, (match, name) => sample[name] ?? match);
}
