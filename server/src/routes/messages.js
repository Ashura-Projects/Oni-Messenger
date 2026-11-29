import { config } from '../config.js';
import { member } from './chats.js';

// Messages : texte, photo, vocal ; chiffrés de bout en bout (e2e : le serveur ne garde qu'un texte illisible),
// gardés ou éphémères (minuterie, ou « après lecture » : effacés quelques secondes après que tous l'ont lu).
export function formatMessage(m) {
  return {
    id: Number(m.id),
    chatId: m.chat_id,
    senderId: m.sender_id,
    kind: m.kind,
    body: m.body,
    mediaUrl: m.media_url,
    e2e: m.e2e,
    ephemeral: m.ephemeral,
    ttlSeconds: m.ttl_seconds,
    expiresAt: m.expires_at,
    createdAt: m.created_at,
  };
}

export default async function messages(app) {
  const db = app.db;

  app.get('/api/chats/:id/messages', async (req, reply) => {
    if (!(await member(db, req.params.id, req.userId))) return reply.code(403).send({ error: 'Accès refusé.' });
    const after = Number(req.query.after || 0);
    const before = Number(req.query.before || 0);
    const limit = Math.min(200, Number(req.query.limit || 60));
    const { rows } = await db.query(
      `SELECT * FROM messages WHERE chat_id = $1 AND (expires_at IS NULL OR expires_at > now())
        AND id > $2 ${before ? 'AND id < $4' : ''} ORDER BY id ${after ? 'ASC' : 'DESC'} LIMIT $3`,
      before ? [req.params.id, after, limit, before] : [req.params.id, after, limit]
    );
    const list = rows.map(formatMessage);
    if (!after) list.reverse();
    const reads = await db.query('SELECT user_id, last_read_id FROM chat_members WHERE chat_id = $1', [req.params.id]);
    return { messages: list, reads: Object.fromEntries(reads.rows.map((r) => [r.user_id, Number(r.last_read_id)])) };
  });

  app.post('/api/chats/:id/messages', async (req, reply) => {
    if (!(await member(db, req.params.id, req.userId))) return reply.code(403).send({ error: 'Accès refusé.' });
    const b = req.body || {};
    const kind = ['text', 'image', 'voice'].includes(b.kind) ? b.kind : 'text';
    const body = String(b.body || '');
    if (!body && !b.mediaUrl) return reply.code(400).send({ error: 'Message vide.' });
    if (body.length > 200000) return reply.code(400).send({ error: 'Message trop long.' });
    let ephemeral = ['timer', 'after_read'].includes(b.ephemeral) ? b.ephemeral : 'none';
    let ttl = Number(b.ttlSeconds || 0);
    if (ephemeral === 'timer' && !config.allowedTtl.includes(ttl)) return reply.code(400).send({ error: 'Durée invalide.' });
    if (ephemeral !== 'timer') ttl = 0;
    const { rows } = await db.query(
      `INSERT INTO messages (chat_id, sender_id, kind, body, media_url, e2e, ephemeral, ttl_seconds, expires_at)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, CASE WHEN $8::int > 0 THEN now() + make_interval(secs => $8::int) END) RETURNING *`,
      [req.params.id, req.userId, kind, body, String(b.mediaUrl || ''), !!b.e2e, ephemeral, ttl]
    );
    const msg = formatMessage(rows[0]);
    await db.query('UPDATE chat_members SET last_read_id = $1 WHERE chat_id = $2 AND user_id = $3', [msg.id, req.params.id, req.userId]);
    const members = await app.hub.sendToChat(req.params.id, { type: 'message.new', message: msg });
    // Notification téléphone pour les personnes qui n'ont pas l'application ouverte (Firebase).
    await app.pushMessage(members.filter((u) => u !== req.userId && !app.hub.online(u)), msg);
    return { message: msg };
  });

  // Lu jusqu'au message `lastId` ; les messages « après lecture » lus par tous partent quelques secondes après.
  app.post('/api/chats/:id/read', async (req, reply) => {
    if (!(await member(db, req.params.id, req.userId))) return reply.code(403).send({ error: 'Accès refusé.' });
    const lastId = Number(req.body?.lastId || 0);
    await db.query('UPDATE chat_members SET last_read_id = GREATEST(last_read_id, $1) WHERE chat_id = $2 AND user_id = $3', [lastId, req.params.id, req.userId]);
    await db.query(
      `UPDATE messages m SET expires_at = now() + make_interval(secs => $3::int)
       WHERE m.chat_id = $1 AND m.ephemeral = 'after_read' AND m.expires_at IS NULL AND m.id <= $2
         AND NOT EXISTS (SELECT 1 FROM chat_members cm WHERE cm.chat_id = m.chat_id AND cm.user_id <> m.sender_id
                         AND cm.last_read_id < m.id)`,
      [req.params.id, lastId, config.afterReadDelaySeconds]
    );
    await app.hub.sendToChat(req.params.id, { type: 'message.read', chatId: req.params.id, userId: req.userId, lastId }, req.userId);
    return { ok: true };
  });

  app.delete('/api/messages/:id', async (req, reply) => {
    const { rows } = await db.query('DELETE FROM messages WHERE id = $1 AND sender_id = $2 RETURNING chat_id, media_url', [Number(req.params.id), req.userId]);
    if (!rows.length) return reply.code(404).send({ error: 'Message introuvable.' });
    await app.removeMedia(rows[0].media_url);
    await app.hub.sendToChat(rows[0].chat_id, { type: 'message.deleted', chatId: rows[0].chat_id, id: Number(req.params.id) });
    return { ok: true };
  });
}
