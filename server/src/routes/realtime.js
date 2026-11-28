import { createHmac } from 'node:crypto';
import { config } from '../config.js';
import { verifyToken } from '../auth.js';
import { member } from './chats.js';

// Temps réel (WebSocket /ws?token=…) : « en train d'écrire », signalisation des appels audio (offre, réponse,
// candidats ICE, raccrocher, relayés tels quels entre les deux utilisateurs), présence.
// Identifiants TURN temporaires pour traverser les box et réseaux mobiles (coturn, secret partagé).
export function turnCredentials(userId) {
  const expiry = Math.floor(Date.now() / 1000) + 12 * 3600;
  const username = `${expiry}:${userId}`;
  const credential = createHmac('sha1', config.turnSecret).update(username).digest('base64');
  return {
    iceServers: [
      { urls: [`stun:${config.turnHost}:3478`] },
      { urls: [`turn:${config.turnHost}:3478?transport=udp`, `turn:${config.turnHost}:3478?transport=tcp`], username, credential },
    ],
  };
}

export default async function realtime(app) {
  const db = app.db;

  app.get('/api/turn', async (req) => turnCredentials(req.userId));

  app.get('/ws', { websocket: true, config: { public: true } }, (socket, req) => {
    const uid = verifyToken(String(req.query.token || ''));
    if (!uid) {
      socket.close(4001, 'auth');
      return;
    }
    app.hub.add(uid, socket);
    db.query('UPDATE users SET last_seen = now() WHERE id = $1', [uid]).catch(() => {});
    socket.on('message', async (raw) => {
      let ev;
      try {
        ev = JSON.parse(String(raw));
      } catch {
        return;
      }
      if (ev.type === 'ping') {
        socket.send(JSON.stringify({ type: 'pong' }));
      } else if (ev.type === 'typing' && ev.chatId) {
        if (await member(db, ev.chatId, uid)) await app.hub.sendToChat(ev.chatId, { type: 'typing', chatId: ev.chatId, userId: uid }, uid);
      } else if (ev.type === 'call' && ev.to && ev.payload) {
        const ok = app.hub.send(String(ev.to), { type: 'call', from: uid, payload: ev.payload });
        if (!ok && ev.payload.kind === 'offer') socket.send(JSON.stringify({ type: 'call', from: ev.to, payload: { kind: 'unavailable' } }));
      }
    });
    socket.on('close', () => {
      app.hub.remove(uid, socket);
      db.query('UPDATE users SET last_seen = now() WHERE id = $1', [uid]).catch(() => {});
    });
  });
}
