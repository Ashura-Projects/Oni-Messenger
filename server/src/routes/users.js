import { USERNAME_RE, hashPassword, checkPassword, signToken, publicUser } from '../auth.js';

// Comptes : inscription, connexion, profil, recherche, profil public.
export default async function users(app) {
  const db = app.db;

  app.post('/api/register', { config: { public: true } }, async (req, reply) => {
    const { username = '', displayName = '', password = '', publicKey = '' } = req.body || {};
    const u = String(username).trim().toLowerCase();
    if (!USERNAME_RE.test(u)) {
      return reply.code(400).send({ error: 'Pseudo : 3 à 24 caractères (lettres, chiffres, _ ou .).' });
    }
    if (String(password).length < 8) return reply.code(400).send({ error: 'Mot de passe : 8 caractères au moins.' });
    const exists = await db.query('SELECT 1 FROM users WHERE username = $1', [u]);
    if (exists.rowCount) return reply.code(409).send({ error: 'Ce pseudo est déjà pris.' });
    const hash = await hashPassword(String(password));
    const { rows } = await db.query(
      'INSERT INTO users (username, display_name, password_hash, public_key) VALUES ($1, $2, $3, $4) RETURNING *',
      [u, String(displayName).trim().slice(0, 40) || u, hash, String(publicKey)]
    );
    return { token: signToken(rows[0].id), user: publicUser(rows[0]) };
  });

  app.post('/api/login', { config: { public: true } }, async (req, reply) => {
    const { username = '', password = '' } = req.body || {};
    const { rows } = await db.query('SELECT * FROM users WHERE username = $1', [String(username).trim().toLowerCase()]);
    if (!rows.length || !(await checkPassword(String(password), rows[0].password_hash))) {
      return reply.code(401).send({ error: 'Pseudo ou mot de passe incorrect.' });
    }
    return { token: signToken(rows[0].id), user: publicUser(rows[0]) };
  });

  app.get('/api/me', async (req) => {
    const { rows } = await db.query('SELECT * FROM users WHERE id = $1', [req.userId]);
    return { user: publicUser(rows[0]) };
  });

  app.patch('/api/me', async (req) => {
    const b = req.body || {};
    const fields = { displayName: 'display_name', bio: 'bio', avatarUrl: 'avatar_url', publicKey: 'public_key' };
    for (const [k, col] of Object.entries(fields)) {
      if (typeof b[k] === 'string') {
        await db.query(`UPDATE users SET ${col} = $1 WHERE id = $2`, [b[k].slice(0, k === 'bio' ? 300 : 2000), req.userId]);
      }
    }
    if (typeof b.password === 'string' && b.password.length >= 8) {
      await db.query('UPDATE users SET password_hash = $1 WHERE id = $2', [await hashPassword(b.password), req.userId]);
    }
    const { rows } = await db.query('SELECT * FROM users WHERE id = $1', [req.userId]);
    return { user: publicUser(rows[0]) };
  });

  app.get('/api/users/search', async (req) => {
    const q = String(req.query.q || '').trim().toLowerCase();
    if (q.length < 2) return { users: [] };
    const { rows } = await db.query(
      `SELECT * FROM users WHERE (username LIKE $1 OR lower(display_name) LIKE $1) AND id <> $2
       ORDER BY username LIMIT 30`,
      [`%${q.replace(/[%_]/g, '')}%`, req.userId]
    );
    return { users: rows.map(publicUser) };
  });

  // Profil public : par pseudo ou par id ; nombre de publications, contact ou non.
  app.get('/api/users/:key', async (req, reply) => {
    const key = String(req.params.key);
    const byId = /^[0-9a-f-]{36}$/.test(key);
    const { rows } = await db.query(`SELECT * FROM users WHERE ${byId ? 'id' : 'username'} = $1`, [
      byId ? key : key.toLowerCase(),
    ]);
    if (!rows.length) return reply.code(404).send({ error: 'Utilisateur introuvable.' });
    const u = rows[0];
    const c = await db.query('SELECT 1 FROM contacts WHERE user_id = $1 AND contact_id = $2', [req.userId, u.id]);
    const p = await db.query('SELECT count(*)::int AS n FROM posts WHERE user_id = $1', [u.id]);
    return { user: { ...publicUser(u), isContact: c.rowCount > 0, posts: p.rows[0].n, online: app.hub.online(u.id) } };
  });

  app.post('/api/push-token', async (req) => {
    const token = String(req.body?.token || '');
    if (token) {
      await db.query('INSERT INTO push_tokens (user_id, token) VALUES ($1, $2) ON CONFLICT DO NOTHING', [req.userId, token]);
    }
    return { ok: true };
  });
}
