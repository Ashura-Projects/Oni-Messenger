import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import WebSocket from 'ws';
import { setup, register, api } from './helpers.js';

let app, db, a, b, base;

before(async () => {
  ({ app, db } = await setup());
  a = await register(app, 'alice');
  b = await register(app, 'basile');
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `ws://127.0.0.1:${app.server.address().port}/ws`;
});
after(async () => {
  await app.close();
  await db.end();
});

function connect(who) {
  return new Promise((res, rej) => {
    const ws = new WebSocket(`${base}?token=${who.token}`);
    const inbox = [];
    ws.on('message', (d) => inbox.push(JSON.parse(String(d))));
    ws.on('open', () => res({ ws, inbox }));
    ws.on('error', rej);
  });
}

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

test('temps réel : nouveau message et signalisation d\'appel', async () => {
  const ca = await connect(a);
  const cb = await connect(b);
  const d = await api(app, a, 'POST', '/api/chats/direct', { userId: b.user.id });
  await api(app, a, 'POST', `/api/chats/${d.body.chat.id}/messages`, { kind: 'text', body: 'coucou' });
  await wait(150);
  assert.ok(cb.inbox.some((e) => e.type === 'message.new' && e.message.body === 'coucou'), 'reçu en direct');
  ca.ws.send(JSON.stringify({ type: 'call', to: b.user.id, payload: { kind: 'offer', sdp: 'v=0' } }));
  await wait(150);
  const call = cb.inbox.find((e) => e.type === 'call');
  assert.equal(call.from, a.user.id);
  assert.equal(call.payload.kind, 'offer');
  cb.ws.close();
  await wait(100);
  ca.ws.send(JSON.stringify({ type: 'call', to: b.user.id, payload: { kind: 'offer' } }));
  await wait(150);
  assert.ok(ca.inbox.some((e) => e.type === 'call' && e.payload.kind === 'unavailable'), 'hors ligne : indisponible');
  ca.ws.close();
});
