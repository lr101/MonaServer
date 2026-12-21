import { api } from './api.js';

// A send is one pass over the eligible accounts with one send ID. The server
// queues an account at most once per send ID, so repeating a request after a
// lost response or a closed tab never sends a second email.

const storagePrefix = 'admin.login-email-send.';
const batchSize = 5;
// These mean the remaining accounts would fail the same way.
const stopStatuses = [0, 404, 409, 503];

export function isEligible(user) {
  return Boolean(user.email) && user.emailVerified && user.securityState === 'normal' &&
    !user.passwordDisabled && !user.passwordResetRequired;
}

export const hasOptedOut = (user) => user.eligibilityReasons?.includes('email_opted_out') ?? false;

export async function loadRecipients(listUsers = api.listUsers) {
  const recipients = [];
  let cursor;
  do {
    const page = await listUsers({ cursor, limit: 100, securityStatus: 'normal', verifiedEmail: true });
    recipients.push(...page.items.filter(isEligible).map((user) => ({ id: user.id, optedOut: hasOptedOut(user) })));
    cursor = page.nextCursor;
  } while (cursor);
  return recipients;
}

export function newSend(campaign, ids) {
  return {
    campaignId: campaign.id, campaignRevision: campaign.revision, sendId: randomId(), total: ids.length,
    queuedIds: [], skippedIds: [], failedIds: [], pendingIds: ids,
  };
}

export const remaining = (send) => [...send.failedIds, ...send.pendingIds];

// crypto.randomUUID only exists on HTTPS and localhost.
export function randomId() {
  if (crypto.randomUUID) return crypto.randomUUID();
  const value = crypto.getRandomValues(new Uint8Array(16));
  value[6] = (value[6] & 0x0f) | 0x40;
  value[8] = (value[8] & 0x3f) | 0x80;
  const hex = [...value].map((byte) => byte.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

/** Queues every remaining account, reporting progress after each batch. */
export async function runSend(send, { sendLoginLink = api.sendLoginLink, onProgress = () => {}, shouldStop = () => false } = {}) {
  let current = { ...send, failedIds: [], pendingIds: remaining(send) };
  const context = { campaignId: send.campaignId, campaignRevision: send.campaignRevision, sendId: send.sendId };
  onProgress(current);
  while (current.pendingIds.length && !shouldStop()) {
    const batch = current.pendingIds.slice(0, batchSize);
    const outcomes = await Promise.allSettled(batch.map((id) => sendLoginLink(id, context)));
    const next = {
      ...current, queuedIds: [...current.queuedIds], skippedIds: [...current.skippedIds], failedIds: [...current.failedIds],
      pendingIds: current.pendingIds.slice(batch.length),
    };
    let blocked = null;
    outcomes.forEach((outcome, index) => {
      if (outcome.status === 'fulfilled') next.queuedIds.push(batch[index]);
      else if (outcome.reason?.status === 410) next.skippedIds.push(batch[index]);
      else {
        next.failedIds.push(batch[index]);
        if (stopStatuses.includes(outcome.reason?.status)) blocked = outcome.reason;
      }
    });
    current = next;
    onProgress(current);
    if (blocked) return { send: current, error: blocked };
  }
  return { send: current, error: null };
}

export function saveSend(send, storage = localStorage) {
  try { storage.setItem(storagePrefix + send.campaignId, JSON.stringify(send)); } catch { /* storage may be blocked or full */ }
}

/** Returns the last send of this campaign revision, so it can be resumed. */
export function restoreSend(campaign, storage = localStorage) {
  try {
    const send = JSON.parse(storage.getItem(storagePrefix + campaign.id));
    const lists = ['queuedIds', 'skippedIds', 'failedIds', 'pendingIds'];
    if (!send?.sendId || Number(send.campaignRevision) !== campaign.revision || !lists.every((key) => Array.isArray(send[key]))) return null;
    const pendingIds = send.pendingIds.filter((id) => !send.failedIds.includes(id));
    return { ...send, campaignId: campaign.id, campaignRevision: campaign.revision, pendingIds };
  } catch {
    return null;
  }
}

// The running send lives outside React so it survives page changes.
let active = null;
let stopRequested = false;
const listeners = new Set();
const publish = (value) => {
  active = value;
  listeners.forEach((listener) => listener());
};

export const activeSend = {
  subscribe: (listener) => { listeners.add(listener); return () => listeners.delete(listener); },
  get: () => active,
  stop: () => { stopRequested = true; },
  async start(send) {
    if (active) throw new Error('Another send is still running.');
    stopRequested = false;
    active = send;
    try {
      return await runSend(send, {
        shouldStop: () => stopRequested,
        onProgress: (progress) => { saveSend(progress); publish(progress); },
      });
    } finally {
      publish(null);
    }
  },
};
