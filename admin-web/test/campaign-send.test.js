import assert from 'node:assert/strict';
import test from 'node:test';
import { AdminError } from '../src/api.js';
import { isEligible, loadRecipients, newSend, randomId, remaining, restoreSend, runSend, saveSend } from '../src/campaign-send.js';

const campaign = { id: 'campaign', revision: 3 };
const user = (id, extra) => ({ id, email: `${id}@example.com`, emailVerified: true, securityState: 'normal', passwordDisabled: false, passwordResetRequired: false, eligibilityReasons: [], ...extra });
const memoryStorage = () => {
  const values = new Map();
  return { getItem: (key) => values.get(key) ?? null, setItem: (key, value) => values.set(key, value) };
};

test('collects eligible recipients from every page', async () => {
  const pages = { undefined: { items: [user('a'), user('b', { emailVerified: false })], nextCursor: 'next' }, next: { items: [user('c', { eligibilityReasons: ['email_opted_out'] })], nextCursor: null } };
  const recipients = await loadRecipients(async ({ cursor }) => pages[cursor]);
  assert.deepEqual(recipients, [{ id: 'a', optedOut: false }, { id: 'c', optedOut: true }]);
  assert.equal(isEligible(user('d', { passwordResetRequired: true })), false);
});

test('sends each account once with the campaign revision and send ID', async () => {
  const calls = [];
  const start = newSend(campaign, ['a', 'b', 'c', 'd', 'e', 'f', 'g']);
  const { send, error } = await runSend(start, { sendLoginLink: async (id, context) => {
    calls.push(id);
    assert.deepEqual(context, { campaignId: 'campaign', campaignRevision: 3, sendId: start.sendId });
    if (id === 'b') throw new AdminError(410, 'gone');
    if (id === 'c') throw new AdminError(500, 'broken');
  } });
  assert.equal(error, null);
  assert.deepEqual(calls, ['a', 'b', 'c', 'd', 'e', 'f', 'g']);
  assert.deepEqual(send.queuedIds, ['a', 'd', 'e', 'f', 'g']);
  assert.deepEqual(send.skippedIds, ['b']);
  assert.deepEqual(remaining(send), ['c']);
});

test('resumes only the remaining accounts under the same send ID', async () => {
  const start = newSend(campaign, ['a', 'b']);
  const first = await runSend(start, { sendLoginLink: async (id) => { if (id === 'b') throw new AdminError(500, 'broken'); } });
  const calls = [];
  const second = await runSend(first.send, { sendLoginLink: async (id, { sendId }) => { calls.push([id, sendId]); } });
  assert.deepEqual(calls, [['b', start.sendId]]);
  assert.deepEqual(second.send.queuedIds, ['a', 'b']);
  assert.deepEqual(remaining(second.send), []);
});

test('stops when the server cannot serve the rest and keeps them for later', async () => {
  for (const status of [0, 404, 409, 503]) {
    let calls = 0;
    const { send, error } = await runSend(newSend(campaign, ['a', 'b', 'c', 'd', 'e', 'f', 'g']), {
      sendLoginLink: async () => { calls++; throw new AdminError(status, 'stop'); },
    });
    assert.equal(calls, 5);
    assert.equal(error.status, status);
    assert.equal(remaining(send).length, 7);
  }
});

test('can be stopped between batches', async () => {
  let stop = false;
  const { send } = await runSend(newSend(campaign, ['a', 'b', 'c', 'd', 'e', 'f']), { sendLoginLink: async () => { stop = true; }, shouldStop: () => stop });
  assert.equal(send.queuedIds.length, 5);
  assert.deepEqual(send.pendingIds, ['f']);
});

test('restores progress only for the same campaign revision', () => {
  const storage = memoryStorage();
  const send = newSend(campaign, ['a']);
  saveSend(send, storage);
  assert.deepEqual(restoreSend(campaign, storage), send);
  assert.equal(restoreSend({ ...campaign, revision: 4 }, storage), null);
  assert.equal(restoreSend({ id: 'other', revision: 3 }, storage), null);
  storage.setItem('admin.login-email-send.campaign', 'broken');
  assert.equal(restoreSend(campaign, storage), null);
});

test('resumes a send stored by the previous admin app', () => {
  const storage = memoryStorage();
  storage.setItem('admin.login-email-send.campaign', JSON.stringify({
    campaignRevision: 3, sendId: 'old', status: 'sending', total: 3, allIds: ['a', 'b', 'c'],
    queuedIds: ['a'], skippedIds: [], failedIds: ['b', 'c'], pendingIds: ['c'], finished: false,
  }));
  assert.deepEqual(remaining(restoreSend(campaign, storage)), ['b', 'c']);
});

test('creates a version 4 UUID without crypto.randomUUID', (t) => {
  const { randomUUID } = crypto;
  Object.defineProperty(crypto, 'randomUUID', { value: undefined, configurable: true });
  t.after(() => Object.defineProperty(crypto, 'randomUUID', { value: randomUUID, configurable: true }));
  assert.match(randomId(), /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
});
