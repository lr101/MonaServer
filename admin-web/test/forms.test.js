import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { axisMaximum } from '../src/format.js';
import layout from '../src/email-layout.js';
import { newCampaign, preview, previewEmail, templateProblem } from '../src/template.js';
import { canReceiveLoginLink, formValues, signsOut, userUpdate } from '../src/user-update.js';

const body = 'Hi {{username}} {{login_code}} {{login_link}}';

test('accepts the starter email', () => assert.equal(templateProblem(newCampaign), null));

test('explains what is missing or unsupported', () => {
  for (const [template, expected] of [
    [{ subject: '', body }, /subject and a message/],
    [{ subject: 'Hi', body: 'Hi {{login_code}}' }, /login_link/],
    [{ subject: 'Hi', body: 'Hi {{login_link}}' }, /login_code/],
    [{ subject: 'Hi', body: `${body} {{password}}` }, /listed variables/],
    [{ subject: 'Hi', body: `${body} {{ oops` }, /listed variables/],
    [{ subject: 'Hi {{username}}', body }, /in the subject/],
    [{ subject: 'é'.repeat(101), body }, /200 bytes/],
    [{ subject: 'Hi', body: body + '{{username}}'.repeat(10) }, /too large/],
    [{ subject: 'Hi', body: body + '<'.repeat(3000) }, /too large/],
  ]) assert.match(templateProblem(template), expected);
});

test('previews known variables and leaves others visible', () => {
  assert.equal(preview('{{ username }} {{unknown}}'), 'Alex {{unknown}}');
});

test('previews exactly the email the server sends', () => {
  const fixtures = JSON.parse(readFileSync(new URL('./email-fixtures.json', import.meta.url), 'utf8'));
  for (const { Subject: subject, Body: body, HTML: html } of fixtures) {
    assert.equal(previewEmail({ subject, body }), html.replace(layout.logoId, layout.logo));
  }
});

test('shows unknown variables and unfinished text in the preview as text', () => {
  const html = previewEmail({ subject: '', body: '{{password}} {{ oops <img src=x>' });
  assert.match(html, /{{password}} {{ oops &lt;img src=x&gt;/);
});

const user = {
  username: 'alice', email: 'alice@example.com', emailVerified: true, accountActivated: true, authGeneration: 4, securityState: 'normal',
  passwordDisabled: false, passwordResetRequired: false, communicationOptOut: false, pushOptedOut: true, isAdmin: false,
};

test('sends only changed user fields with the expected generation', () => {
  const values = formValues(user);
  assert.equal(userUpdate(user, values), null);
  assert.deepEqual(userUpdate(user, { ...values, username: ' bob ', pushAllowed: true, isAdmin: true }),
    { expectedAuthGeneration: 4, username: 'bob', pushOptedOut: false, isAdmin: true });
  assert.equal(signsOut({ username: 'bob' }), false);
  assert.equal(signsOut(userUpdate(user, { ...values, securityState: 'compromised' })), true);
});

test('can lift a password restriction on a normal account', () => {
  const restricted = { ...user, passwordResetRequired: true };
  assert.equal(formValues(restricted).securityState, 'restricted');
  assert.equal(canReceiveLoginLink(restricted), false);
  assert.deepEqual(userUpdate(restricted, { ...formValues(restricted), securityState: 'normal' }),
    { expectedAuthGeneration: 4, passwordDisabled: false, passwordResetRequired: false });
});

test('picks round chart maximums that fit the data', () => {
  assert.deepEqual([[], [3], [5], [9], [15], [230], [1000]].map(axisMaximum), [4, 4, 6, 10, 20, 400, 1000]);
});
