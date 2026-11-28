import { publicUser } from '../auth.js';
import { config } from '../config.js';

// Discussions : à deux (direct) ou en groupe (public : tout le monde peut le trouver et le rejoindre ;
// privé : sur invitation d'un administrateur). Le créateur est propriétaire.
export async function member(db, chatId, userId) {
  const { rows } = await db.query('SELECT role FROM chat_members WHERE chat_id = $1 AND user_id = $2', [chatId, userId]);
  return rows[0]?.role || null;
}

export async function chatInfo(db, chatId, viewerId) {
  const c = await db.query('SELECT * FROM chats WHERE id = $1', [chatId]);
  if (!c.rowCount) return null;
  const chat = c.rows[0];
  const m = await db.query(
    `SELECT u.*, cm.role FROM chat_members cm JOIN users u ON u.id = cm.user_id WHERE cm.chat_id = $1
     ORDER BY cm.joined_at LIMIT $2`,
    [chatId, config.maxGroupMembers]
  );
  const members = m.rows.map((u) => ({ ...publicUser(u), role: u.role }));
  const other = chat.kind === 'direct' ? members.find((x) => x.id !== viewerId) : null;
  return {
    id: chat.id,
    kind: chat.kind,
    title: chat.kind === 'direct' ? other?.displayName || 'Discussion' : chat.title,
    description: chat.description,
    avatarUrl: chat.kind === 'direct' ? other?.avatarUrl || '' : chat.avatar_url,
    isPublic: chat.is_public,
    ownerId: chat.owner_id,
    members,
    memberCount: members.length,
    otherUser: other,
  };
}

export default async function chats(app) {
  const db = app.db;

  app.get('/api/chats', async (req) => {
    const { rows } = await db.query(
      `SELECT c.id, cm.last_read_id,
        (SELECT row_to_json(m) FROM (SELECT id, kind, body, e2e, sender_id, created_at FROM messages
          WHERE chat_id = c.id AND (expires_at IS NULL OR expires_at > now()) ORDER BY id DESC LIMIT 1) m) AS last,
        (SELECT count(*)::int FROM messages WHERE chat_id = c.id AND id > cm.last_read_id
          AND sender_id <> $1 AND (expires_at IS NULL OR expires_at > now())) AS unread
       FROM chat_members cm JOIN chats c ON c.id = cm.chat_id WHERE cm.user_id = $1`,
      [req.userId]
    );
    const out = [];
    for (const r of rows) {
      const info = await chatInfo(db, r.id, req.userId);
      out.push({ ...info, lastMessage: r.last, unread: r.unread });
    }
    out.sort((a, b) => (b.lastMessage?.id || 0) - (a.lastMessage?.id || 0));
    return { chats: out };
  });

  app.post('/api/chats/direct', async (req, reply) => {
    const other = String(req.body?.userId || '');
    const u = await db.query('SELECT id FROM users WHERE id::text = $1', [other]);
    if (!u.rowCount || other === req.userId) return reply.code(400).send({ error: 'Destinataire invalide.' });
    const key = [req.userId, other].sort().join(':');
    let c = await db.query('SELECT id FROM chats WHERE direct_key = $1', [key]);
    if (!c.rowCount) {
      c = await db.query("INSERT INTO chats (kind, direct_key) VALUES ('direct', $1) RETURNING id", [key]);
      await db.query("INSERT INTO chat_members (chat_id, user_id) VALUES ($1, $2), ($1, $3)", [c.rows[0].id, req.userId, other]);
    }
    return { chat: await chatInfo(db, c.rows[0].id, req.userId) };
  });

  app.post('/api/chats/group', async (req, reply) => {
    const { title = '', description = '', isPublic = false, memberIds = [] } = req.body || {};
    if (!String(title).trim()) return reply.code(400).send({ error: 'Donnez un nom au groupe.' });
    const c = await db.query(
      "INSERT INTO chats (kind, title, description, is_public, owner_id) VALUES ('group', $1, $2, $3, $4) RETURNING id",
      [String(title).trim().slice(0, 60), String(description).slice(0, 300), !!isPublic, req.userId]
    );
    const id = c.rows[0].id;
    await db.query("INSERT INTO chat_members (chat_id, user_id, role) VALUES ($1, $2, 'owner')", [id, req.userId]);
    for (const m of memberIds.slice(0, config.maxGroupMembers - 1)) {
      await db.query('INSERT INTO chat_members (chat_id, user_id) SELECT $1, id FROM users WHERE id::text = $2 ON CONFLICT DO NOTHING', [id, String(m)]);
    }
    await system(app, id, 'Groupe créé.');
    return { chat: await chatInfo(db, id, req.userId) };
  });

  app.get('/api/chats/:id', async (req, reply) => {
    const info = await chatInfo(db, req.params.id, req.userId);
    if (!info) return reply.code(404).send({ error: 'Discussion introuvable.' });
    if (!info.isPublic && !(await member(db, req.params.id, req.userId))) return reply.code(403).send({ error: 'Accès refusé.' });
    return { chat: info };
  });

  app.patch('/api/chats/:id', async (req, reply) => {
    const role = await member(db, req.params.id, req.userId);
    if (!['owner', 'admin'].includes(role)) return reply.code(403).send({ error: 'Réservé aux administrateurs.' });
    const b = req.body || {};
    if (typeof b.title === 'string') await db.query('UPDATE chats SET title = $1 WHERE id = $2', [b.title.slice(0, 60), req.params.id]);
    if (typeof b.description === 'string') await db.query('UPDATE chats SET description = $1 WHERE id = $2', [b.description.slice(0, 300), req.params.id]);
    if (typeof b.avatarUrl === 'string') await db.query('UPDATE chats SET avatar_url = $1 WHERE id = $2', [b.avatarUrl, req.params.id]);
    if (typeof b.isPublic === 'boolean') await db.query('UPDATE chats SET is_public = $1 WHERE id = $2', [b.isPublic, req.params.id]);
    const info = await chatInfo(db, req.params.id, req.userId);
    await app.hub.sendToChat(req.params.id, { type: 'chat.updated', chatId: req.params.id });
    return { chat: info };
  });

  // Ajouter des membres (administrateur) ou rejoindre soi-même un groupe public.
  app.post('/api/chats/:id/members', async (req, reply) => {
    const c = await db.query("SELECT * FROM chats WHERE id = $1 AND kind = 'group'", [req.params.id]);
    if (!c.rowCount) return reply.code(404).send({ error: 'Groupe introuvable.' });
    const role = await member(db, req.params.id, req.userId);
    const ids = Array.isArray(req.body?.userIds) ? req.body.userIds.map(String) : [req.userId];
    const self = ids.length === 1 && ids[0] === req.userId;
    if (!(self && c.rows[0].is_public) && !['owner', 'admin'].includes(role)) {
      return reply.code(403).send({ error: 'Groupe privé : il faut être invité par un administrateur.' });
    }
    for (const id of ids) {
      const r = await db.query('INSERT INTO chat_members (chat_id, user_id) SELECT $1, id FROM users WHERE id::text = $2 ON CONFLICT DO NOTHING RETURNING user_id', [req.params.id, id]);
      if (r.rowCount) {
        const u = await db.query('SELECT display_name FROM users WHERE id = $1', [id]);
        await system(app, req.params.id, `${u.rows[0].display_name} a rejoint le groupe.`);
      }
    }
    await app.hub.sendToChat(req.params.id, { type: 'chat.updated', chatId: req.params.id });
    return { chat: await chatInfo(db, req.params.id, req.userId) };
  });

  // Quitter (soi-même) ou retirer un membre (administrateur).
  app.delete('/api/chats/:id/members/:uid', async (req, reply) => {
    const role = await member(db, req.params.id, req.userId);
    if (req.params.uid !== req.userId && !['owner', 'admin'].includes(role)) return reply.code(403).send({ error: 'Réservé aux administrateurs.' });
    const u = await db.query('SELECT display_name FROM users WHERE id::text = $1', [req.params.uid]);
    await app.hub.sendToChat(req.params.id, { type: 'chat.updated', chatId: req.params.id });
    await db.query('DELETE FROM chat_members WHERE chat_id = $1 AND user_id::text = $2', [req.params.id, req.params.uid]);
    if (u.rowCount) await system(app, req.params.id, `${u.rows[0].display_name} a quitté le groupe.`);
    return { ok: true };
  });

  app.patch('/api/chats/:id/members/:uid', async (req, reply) => {
    if ((await member(db, req.params.id, req.userId)) !== 'owner') return reply.code(403).send({ error: 'Réservé au propriétaire.' });
    const r = req.body?.role === 'admin' ? 'admin' : 'member';
    await db.query('UPDATE chat_members SET role = $1 WHERE chat_id = $2 AND user_id::text = $3', [r, req.params.id, req.params.uid]);
    return { chat: await chatInfo(db, req.params.id, req.userId) };
  });

  app.get('/api/groups/public', async (req) => {
    const q = `%${String(req.query.q || '').trim().toLowerCase().replace(/[%_]/g, '')}%`;
    const { rows } = await db.query(
      `SELECT c.*, (SELECT count(*)::int FROM chat_members WHERE chat_id = c.id) AS n,
        EXISTS(SELECT 1 FROM chat_members WHERE chat_id = c.id AND user_id = $2) AS joined
       FROM chats c WHERE c.kind = 'group' AND c.is_public AND lower(c.title) LIKE $1 ORDER BY n DESC LIMIT 50`,
      [q, req.userId]
    );
    return {
      groups: rows.map((c) => ({ id: c.id, title: c.title, description: c.description, avatarUrl: c.avatar_url, memberCount: c.n, joined: c.joined })),
    };
  });
}

// Message système (« X a rejoint le groupe »).
export async function system(app, chatId, text) {
  const { rows } = await app.db.query("INSERT INTO messages (chat_id, kind, body) VALUES ($1, 'system', $2) RETURNING *", [chatId, text]);
  await app.hub.sendToChat(chatId, { type: 'message.new', message: app.formatMessage(rows[0]) });
}
