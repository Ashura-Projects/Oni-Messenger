import { publicUser } from '../auth.js';
import { config } from '../config.js';

// Publications (profil) et stories (24 h). Visibilité : « public » (tout le monde) ou « contacts » (les
// personnes que l'auteur a dans ses contacts).
const VISIBLE = `(p.user_id = $1 OR p.visibility = 'public'
  OR EXISTS (SELECT 1 FROM contacts c WHERE c.user_id = p.user_id AND c.contact_id = $1))`;

function formatPost(r) {
  return {
    id: r.id,
    text: r.text,
    mediaUrl: r.media_url,
    visibility: r.visibility,
    createdAt: r.created_at,
    author: publicUser({ ...r, id: r.user_id, created_at: r.u_created }),
  };
}

export default async function social(app) {
  const db = app.db;

  app.post('/api/posts', async (req, reply) => {
    const { text = '', mediaUrl = '', visibility = 'public' } = req.body || {};
    if (!String(text).trim() && !mediaUrl) return reply.code(400).send({ error: 'Publication vide.' });
    const { rows } = await db.query(
      'INSERT INTO posts (user_id, text, media_url, visibility) VALUES ($1, $2, $3, $4) RETURNING id',
      [req.userId, String(text).slice(0, 2000), String(mediaUrl), visibility === 'contacts' ? 'contacts' : 'public']
    );
    return { id: rows[0].id };
  });

  app.delete('/api/posts/:id', async (req) => {
    const { rows } = await db.query('DELETE FROM posts WHERE id = $1 AND user_id = $2 RETURNING media_url', [req.params.id, req.userId]);
    if (rows.length) await app.removeMedia(rows[0].media_url);
    return { ok: true };
  });

  // Fil : mes publications et celles de mes contacts (et les publications publiques si explore=1).
  app.get('/api/feed', async (req) => {
    const explore = req.query.explore === '1';
    const { rows } = await db.query(
      `SELECT p.*, u.username, u.display_name, u.bio, u.avatar_url, u.public_key, u.last_seen FROM posts p
       JOIN users u ON u.id = p.user_id WHERE ${VISIBLE}
       ${explore ? "AND p.visibility = 'public'" : 'AND (p.user_id = $1 OR p.user_id IN (SELECT contact_id FROM contacts WHERE user_id = $1))'}
       ORDER BY p.created_at DESC LIMIT 100`,
      [req.userId]
    );
    return { posts: rows.map(formatPost) };
  });

  app.get('/api/users/:id/posts', async (req) => {
    const { rows } = await db.query(
      `SELECT p.*, u.username, u.display_name, u.bio, u.avatar_url, u.public_key, u.last_seen FROM posts p
       JOIN users u ON u.id = p.user_id WHERE p.user_id::text = $2 AND ${VISIBLE} ORDER BY p.created_at DESC LIMIT 200`,
      [req.userId, req.params.id]
    );
    return { posts: rows.map(formatPost) };
  });

  app.post('/api/stories', async (req, reply) => {
    const { text = '', mediaUrl = '', visibility = 'public' } = req.body || {};
    if (!String(text).trim() && !mediaUrl) return reply.code(400).send({ error: 'Story vide.' });
    const { rows } = await db.query(
      `INSERT INTO stories (user_id, text, media_url, visibility, expires_at)
       VALUES ($1, $2, $3, $4, now() + make_interval(hours => $5::int)) RETURNING id`,
      [req.userId, String(text).slice(0, 500), String(mediaUrl), visibility === 'contacts' ? 'contacts' : 'public', config.storyHours]
    );
    return { id: rows[0].id };
  });

  // Stories visibles : les miennes, celles de mes contacts, puis les publiques ; regroupées par auteur.
  app.get('/api/stories', async (req) => {
    const { rows } = await db.query(
      `SELECT p.*, u.username, u.display_name, u.bio, u.avatar_url, u.public_key, u.last_seen,
        EXISTS(SELECT 1 FROM story_views v WHERE v.story_id = p.id AND v.user_id = $1) AS seen,
        (p.user_id = $1) AS mine,
        (p.user_id IN (SELECT contact_id FROM contacts WHERE user_id = $1)) AS contact
       FROM stories p JOIN users u ON u.id = p.user_id WHERE p.expires_at > now() AND ${VISIBLE}
       ORDER BY mine DESC, contact DESC, p.created_at ASC LIMIT 300`,
      [req.userId]
    );
    const groups = new Map();
    for (const r of rows) {
      if (!groups.has(r.user_id)) groups.set(r.user_id, { author: formatPost(r).author, mine: r.mine, contact: r.contact, stories: [] });
      groups.get(r.user_id).stories.push({ id: r.id, text: r.text, mediaUrl: r.media_url, visibility: r.visibility, createdAt: r.created_at, expiresAt: r.expires_at, seen: r.seen });
    }
    return { groups: [...groups.values()] };
  });

  app.post('/api/stories/:id/view', async (req) => {
    await db.query('INSERT INTO story_views (story_id, user_id) VALUES ($1, $2) ON CONFLICT DO NOTHING', [req.params.id, req.userId]);
    return { ok: true };
  });

  app.get('/api/stories/:id/views', async (req) => {
    const { rows } = await db.query(
      `SELECT u.* FROM story_views v JOIN users u ON u.id = v.user_id JOIN stories s ON s.id = v.story_id
       WHERE v.story_id = $1 AND s.user_id = $2`,
      [req.params.id, req.userId]
    );
    return { viewers: rows.map(publicUser) };
  });

  app.delete('/api/stories/:id', async (req) => {
    const { rows } = await db.query('DELETE FROM stories WHERE id = $1 AND user_id = $2 RETURNING media_url', [req.params.id, req.userId]);
    if (rows.length) await app.removeMedia(rows[0].media_url);
    return { ok: true };
  });
}
