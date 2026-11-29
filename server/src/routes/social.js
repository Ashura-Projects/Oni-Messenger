import { publicUser } from '../auth.js';
import { config } from '../config.js';

// Publications (profil) et stories (24 h). Visibilité : « public » (tout le monde) ou « contacts » (les
// personnes que l'auteur a dans ses contacts).
const VISIBLE = `(p.user_id = $1 OR p.visibility = 'public'
  OR EXISTS (SELECT 1 FROM contacts c WHERE c.user_id = p.user_id AND c.contact_id = $1))`;

// Nombre de « j'aime », mon « j'aime », nombre de commentaires (userId = $1).
const COUNTS = `(SELECT count(*)::int FROM post_likes l WHERE l.post_id = p.id) AS likes,
  EXISTS (SELECT 1 FROM post_likes l WHERE l.post_id = p.id AND l.user_id = $1) AS liked,
  (SELECT count(*)::int FROM post_comments c WHERE c.post_id = p.id) AS comments`;

function formatComment(r) {
  return {
    id: r.id,
    text: r.text,
    createdAt: r.created_at,
    author: publicUser({ ...r, id: r.user_id, created_at: r.u_created }),
  };
}

/// Publication visible par cet utilisateur, ou undefined.
async function visiblePost(db, postId, userId) {
  const { rows } = await db.query(`SELECT p.* FROM posts p WHERE p.id = $2 AND ${VISIBLE}`, [userId, postId]);
  return rows[0];
}

function formatPost(r) {
  return {
    id: r.id,
    text: r.text,
    mediaUrl: r.media_url,
    visibility: r.visibility,
    createdAt: r.created_at,
    likes: r.likes ?? 0,
    liked: r.liked ?? false,
    comments: r.comments ?? 0,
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
      `SELECT p.*, u.username, u.display_name, u.bio, u.avatar_url, u.public_key, u.last_seen, ${COUNTS} FROM posts p
       JOIN users u ON u.id = p.user_id WHERE ${VISIBLE}
       ${explore ? "AND p.visibility = 'public'" : 'AND (p.user_id = $1 OR p.user_id IN (SELECT contact_id FROM contacts WHERE user_id = $1))'}
       ORDER BY p.created_at DESC LIMIT 100`,
      [req.userId]
    );
    return { posts: rows.map(formatPost) };
  });

  app.get('/api/users/:id/posts', async (req) => {
    const { rows } = await db.query(
      `SELECT p.*, u.username, u.display_name, u.bio, u.avatar_url, u.public_key, u.last_seen, ${COUNTS} FROM posts p
       JOIN users u ON u.id = p.user_id WHERE p.user_id::text = $2 AND ${VISIBLE} ORDER BY p.created_at DESC LIMIT 200`,
      [req.userId, req.params.id]
    );
    return { posts: rows.map(formatPost) };
  });

  // « J'aime » : appuyer à nouveau le retire.
  app.post('/api/posts/:id/like', async (req, reply) => {
    const post = await visiblePost(db, req.params.id, req.userId);
    if (!post) return reply.code(404).send({ error: 'Publication introuvable.' });
    const del = await db.query('DELETE FROM post_likes WHERE post_id = $1 AND user_id = $2 RETURNING 1', [post.id, req.userId]);
    let liked = false;
    if (!del.rowCount) {
      await db.query('INSERT INTO post_likes (post_id, user_id) VALUES ($1, $2) ON CONFLICT DO NOTHING', [post.id, req.userId]);
      liked = true;
    }
    const count = await db.query('SELECT count(*)::int AS n FROM post_likes WHERE post_id = $1', [post.id]);
    if (liked && post.user_id !== req.userId) {
      await app.pushEvent(post.user_id, { type: 'like', postId: post.id, title: 'Oni-Messenger', body: 'Quelqu\'un a aimé votre publication.' });
    }
    return { liked, likes: count.rows[0].n };
  });

  app.get('/api/posts/:id/comments', async (req, reply) => {
    const post = await visiblePost(db, req.params.id, req.userId);
    if (!post) return reply.code(404).send({ error: 'Publication introuvable.' });
    const { rows } = await db.query(
      `SELECT c.*, u.username, u.display_name, u.bio, u.avatar_url, u.public_key, u.last_seen, u.created_at AS u_created
       FROM post_comments c JOIN users u ON u.id = c.user_id WHERE c.post_id = $1 ORDER BY c.created_at ASC LIMIT 500`,
      [post.id]
    );
    return { comments: rows.map(formatComment) };
  });

  app.post('/api/posts/:id/comments', async (req, reply) => {
    const post = await visiblePost(db, req.params.id, req.userId);
    if (!post) return reply.code(404).send({ error: 'Publication introuvable.' });
    const text = String(req.body?.text || '').trim().slice(0, 1000);
    if (!text) return reply.code(400).send({ error: 'Commentaire vide.' });
    const { rows } = await db.query(
      'INSERT INTO post_comments (post_id, user_id, text) VALUES ($1, $2, $3) RETURNING *',
      [post.id, req.userId, text]
    );
    const me = await db.query('SELECT * FROM users WHERE id = $1', [req.userId]);
    if (post.user_id !== req.userId) {
      const who = me.rows[0]?.display_name || 'Quelqu\'un';
      await app.pushEvent(post.user_id, {
        type: 'comment',
        postId: post.id,
        title: 'Nouveau commentaire',
        body: `${who} : ${text.length > 80 ? `${text.slice(0, 80)}…` : text}`,
      });
    }
    return { comment: formatComment({ ...me.rows[0], ...rows[0] }) };
  });

  app.delete('/api/comments/:id', async (req) => {
    await db.query(
      `DELETE FROM post_comments c USING posts p
       WHERE c.id = $1 AND p.id = c.post_id AND (c.user_id = $2 OR p.user_id = $2)`,
      [req.params.id, req.userId]
    );
    return { ok: true };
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
