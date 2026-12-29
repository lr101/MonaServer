import assert from 'node:assert/strict';
import test from 'node:test';
import { AdminError, api } from '../src/api.js';

function stubFetch(t, respond) {
  const calls = [];
  const original = globalThis.fetch;
  globalThis.fetch = async (url, options) => { calls.push({ url, ...options }); return respond(); };
  t.after(() => { globalThis.fetch = original; });
  return calls;
}

test('builds requests without empty filters', async (t) => {
  const calls = stubFetch(t, () => new Response('{"items":[]}'));
  await api.listUsers({ search: 'a&b', verifiedEmail: false, securityStatus: '', cursor: undefined });
  await api.updateCampaign('id/1', { name: 'x', expectedRevision: 2 });
  assert.equal(calls[0].url, '/api/v3/admin/users?limit=25&search=a%26b&verifiedEmail=false');
  assert.equal(calls[1].url, '/api/v3/admin/campaigns/id%2F1');
  assert.equal(calls[1].method, 'PATCH');
  assert.deepEqual(JSON.parse(calls[1].body), { name: 'x', expectedRevision: 2 });
});

test('accepts empty successful responses', async (t) => {
  stubFetch(t, () => new Response(null, { status: 204 }));
  assert.equal(await api.deleteCampaign('id', 1), null);
});

test('reports HTTP and network failures with a status', async (t) => {
  stubFetch(t, () => new Response('{"message":"internal detail"}', { status: 409 }));
  await assert.rejects(api.metrics(), (error) => error instanceof AdminError && error.status === 409 && /changed/.test(error.message));
  globalThis.fetch = async () => { throw new TypeError('offline'); };
  await assert.rejects(api.metrics(), { status: 0 });
});
