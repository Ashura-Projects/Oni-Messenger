import Fastify from 'fastify';
import cors from '@fastify/cors';
import multipart from '@fastify/multipart';
import websocket from '@fastify/websocket';
import fstatic from '@fastify/static';
import path from 'node:path';
import { mkdir, readFile } from 'node:fs/promises';
import { config } from './config.js';
import { requireAuth } from './auth.js';
import { Hub } from './hub.js';
import { formatMessage } from './routes/messages.js';
import users from './routes/users.js';
import contacts from './routes/contacts.js';
import chats from './routes/chats.js';
import messages from './routes/messages.js';
import media, { removeMedia } from './routes/media.js';
import social from './routes/social.js';
import realtime from './routes/realtime.js';
import { pushConfigured, sendPush } from './push.js';

// Construit le serveur (utilisé par index.js et par les tests).
export async function buildApp(db, opts = {}) {
  const app = Fastify({ logger: opts.logger ?? false, bodyLimit: 1024 * 1024 * 2 });
  app.decorate('db', db);
  app.decorate('hub', new Hub(db));
  app.decorate('formatMessage', formatMessage);
  app.decorate('push', null);
  // Notification simple vers une personne (j'aime, commentaire…). Sans Firebase, ne fait rien.
  app.decorate('pushEvent', async (userId, data) => {
    if (!(await pushConfigured())) return 0;
    return sendPush(db, [userId], { data });
  });
  // Nouveau message vers les personnes qui n'ont pas l'application ouverte.
  app.decorate('pushMessage', async (userIds, msg) => {
    if (!(await pushConfigured())) return 0;
    const { rows } = await db.query(
      `SELECT u.display_name AS sender, c.kind, c.title FROM chats c JOIN users u ON u.id = $2 WHERE c.id = $1`,
      [msg.chatId, msg.senderId]
    );
    const r = rows[0];
    if (!r) return 0;
    const title = r.kind === 'group' ? r.title || 'Groupe' : r.sender || 'Nouveau message';
    const body = msg.kind === 'image' ? 'Photo' : msg.kind === 'voice' ? 'Message vocal' : 'Nouveau message';
    return sendPush(db, userIds, {
      data: { type: 'message', chatId: msg.chatId, title, body },
    });
  });
  app.decorate('removeMedia', removeMedia);
  await app.register(cors, { origin: true });
  await app.register(multipart, { limits: { fileSize: config.maxUploadMb * 1024 * 1024 } });
  await app.register(websocket);
  await mkdir(config.mediaDir, { recursive: true });
  await mkdir(config.apkDir, { recursive: true });
  await app.register(fstatic, { root: path.resolve(config.mediaDir), prefix: '/media/', decorateReply: false });
  await app.register(fstatic, { root: path.resolve(config.apkDir), prefix: '/apk/', decorateReply: false });
  requireAuth(app);
  // État du serveur, et si les notifications poussées (clé Firebase) sont actives.
  app.get('/health', { config: { public: true } }, async () => ({ ok: true, name: 'oni-messenger', push: await pushConfigured() }));
  // Dernière version de l'application (mise à jour depuis le VPS) : apk/latest.json écrit par GitHub Actions.
  app.get('/api/app/version', { config: { public: true } }, async () => {
    try {
      return JSON.parse(await readFile(path.join(config.apkDir, 'latest.json'), 'utf8'));
    } catch {
      return { versionCode: 0 };
    }
  });
  for (const r of [users, contacts, chats, messages, media, social, realtime]) await app.register(r);
  return app;
}
