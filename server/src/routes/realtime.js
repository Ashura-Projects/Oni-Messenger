import { createHmac } from 'node:crypto';
import dgram from 'node:dgram';
import net from 'node:net';
import os from 'node:os';
import { config } from '../config.js';
import { verifyToken } from '../auth.js';
import { member } from './chats.js';
import { pushConfigured, sendPush } from '../push.js';

// Temps réel (WebSocket /ws?token=…) : « en train d'écrire », signalisation des appels audio (offre, réponse,
// candidats ICE, raccrocher, relayés tels quels entre les deux utilisateurs), présence.
// Identifiants TURN temporaires pour traverser les box et réseaux mobiles (coturn, secret partagé).
export function turnCredentials(userId) {
  const expiry = Math.floor(Date.now() / 1000) + 12 * 3600;
  const username = `${expiry}:${userId}`;
  const credential = createHmac('sha1', config.turnSecret).update(username).digest('base64');
  return {
    iceServers: [
      // STUN public : suffit quand les deux téléphones peuvent se joindre directement
      // (même réseau, box ouverte). Ne dépend pas de notre serveur.
      { urls: ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'] },
      { urls: [`stun:${config.turnHost}:3478`] },
      {
        urls: [`turn:${config.turnHost}:3478?transport=udp`, `turn:${config.turnHost}:3478?transport=tcp`],
        username,
        credential,
      },
    ],
  };
}

// Le relais d'appels répond-il sur la machine ? (diagnostic public, aucune donnée sensible)
async function probeTcp(host, port = 3478) {
  return new Promise((resolve) => {
    const sock = net.connect({ host, port });
    const timer = setTimeout(() => {
      sock.destroy();
      resolve('timeout');
    }, 1500);
    sock.on('connect', () => {
      clearTimeout(timer);
      sock.destroy();
      resolve('open');
    });
    sock.on('error', (err) => {
      clearTimeout(timer);
      resolve(err.code || 'error');
    });
  });
}

async function probeUdp(host, port = 3478) {
  return new Promise((resolve) => {
    const sock = dgram.createSocket('udp4');
    const tx = Buffer.alloc(12);
    for (let i = 0; i < 12; i++) tx[i] = Math.floor(Math.random() * 256);
    const packet = Buffer.concat([Buffer.from([0x00, 0x01, 0x00, 0x00]), Buffer.from([0x21, 0x12, 0xa4, 0x42]), tx]);
    const timer = setTimeout(() => {
      sock.close();
      resolve('timeout');
    }, 1500);
    sock.on('message', () => {
      clearTimeout(timer);
      sock.close();
      resolve('open');
    });
    sock.on('error', () => {
      clearTimeout(timer);
      try {
        sock.close();
      } catch {
        /* déjà fermé */
      }
      resolve('error');
    });
    sock.send(packet, port, host);
  });
}

async function turnStatus() {
  // Adresses de la machine : distingue une IP publique posée sur la carte (IONOS dédié) d'une IP
  // publique NATée vers une IP privée (IONOS Cloud) — dans ce cas coturn doit connaître les deux.
  const addresses = [];
  for (const [name, list] of Object.entries(os.networkInterfaces())) {
    for (const a of list || []) if (!a.internal) addresses.push(`${name}=${a.address}`);
  }
  const [loopTcp, loopUdp, pubTcp, pubUdp] = await Promise.all([
    probeTcp('127.0.0.1'),
    probeUdp('127.0.0.1'),
    probeTcp(config.turnHost),
    probeUdp(config.turnHost),
  ]);
  return {
    turnHost: config.turnHost,
    port: 3478,
    loopback: { tcp: loopTcp, udp: loopUdp },
    depuisLeServeur: { tcp: pubTcp, udp: pubUdp },
    adresses: addresses.slice(0, 6),
    relayPorts: '49201-65000/udp',
  };
}

/// L'appelé a l'application fermée : on garde l'invitation et on réveille son téléphone (Firebase).
/// Il reçoit l'offre dès qu'il se connecte, puis redemande une offre fraîche à l'appelant.
async function inviteOffline(app, from, to, payload) {
  if (!(await pushConfigured())) return false;
  const db = app.db;
  const { rows } = await db.query('SELECT display_name, username, avatar_url FROM users WHERE id = $1', [from]);
  const u = rows[0];
  if (!u) return false;
  await db.query('DELETE FROM call_invites WHERE from_user = $1 AND to_user = $2', [from, to]);
  await db.query(
    `INSERT INTO call_invites (from_user, to_user, sdp, name, video, expires_at)
     VALUES ($1, $2, $3, $4, $5, now() + make_interval(secs => 70))`,
    [from, to, String(payload.sdp), u.display_name, !!payload.video]
  );
  const sent = await sendPush(db, [to], {
    high: true,
    data: {
      type: 'call',
      peerId: from,
      name: u.display_name,
      username: u.username,
      avatar: u.avatar_url,
      video: payload.video ? '1' : '0',
    },
  });
  if (!sent) await db.query('DELETE FROM call_invites WHERE from_user = $1 AND to_user = $2', [from, to]);
  return sent > 0;
}

export default async function realtime(app) {
  const db = app.db;

  app.get('/api/turn', async (req) => turnCredentials(req.userId));
  app.get('/api/health/turn', { config: { public: true } }, async () => turnStatus());

  app.get('/ws', { websocket: true, config: { public: true } }, (socket, req) => {
    const uid = verifyToken(String(req.query.token || ''));
    if (!uid) {
      socket.close(4001, 'auth');
      return;
    }
    app.hub.add(uid, socket);
    db.query('UPDATE users SET last_seen = now() WHERE id = $1', [uid]).catch(() => {});
    // Invitations d'appel reçues pendant que l'application était fermée : livrées dès la connexion.
    db.query(
      `DELETE FROM call_invites WHERE to_user = $1 AND expires_at > now()
       RETURNING from_user, sdp, name, video`,
      [uid]
    )
      .then(({ rows }) => {
        for (const r of rows) {
          if (!app.hub.online(r.from_user)) continue; // l'appelant a raccroché entre-temps
          try {
            socket.send(
              JSON.stringify({
                type: 'call',
                from: r.from_user,
                payload: { kind: 'offer', sdp: r.sdp, name: r.name, video: r.video, resumed: true },
              })
            );
          } catch {
            /* connexion déjà fermée */
          }
        }
      })
      .catch(() => {});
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
        const to = String(ev.to);
        const ok = app.hub.send(to, { type: 'call', from: uid, payload: ev.payload });
        if (ok) {
          if (ev.payload.kind === 'hangup' || ev.payload.kind === 'busy') {
            db.query('DELETE FROM call_invites WHERE from_user = $1 AND to_user = $2', [uid, to]).catch(() => {});
          }
        } else if (ev.payload.kind === 'offer') {
          // Application fermée chez l'appelé : notification poussée, l'appel reste en sonnerie.
          const pushed = await inviteOffline(app, uid, to, ev.payload).catch(() => false);
          if (!pushed) socket.send(JSON.stringify({ type: 'call', from: to, payload: { kind: 'unavailable' } }));
        } else if (ev.payload.kind === 'hangup') {
          db.query('DELETE FROM call_invites WHERE from_user = $1 AND to_user = $2', [uid, to]).catch(() => {});
        }
      }
    });
    socket.on('close', () => {
      app.hub.remove(uid, socket);
      db.query('UPDATE users SET last_seen = now() WHERE id = $1', [uid]).catch(() => {});
    });
  });
}
