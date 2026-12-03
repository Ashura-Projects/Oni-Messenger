import { USERNAME_RE, hashPassword, checkPassword, signToken, publicUser } from '../auth.js';
import { siteEnabled, siteLogin, siteMe, siteLogout, localUserForSite, SITE_REGISTER_HINT } from '../siteaccount.js';

// Profil (nom, avatar) rafraîchi depuis le site au plus une fois toutes les 10 minutes.
const SYNC_MS = 10 * 60 * 1000;

// Comptes : connexion par le compte du site, profil, recherche, profil public.
export default async function users(app) {
  const db = app.db;

  app.post('/api/register', { config: { public: true } }, async (req, reply) => {
    // Comptes uniques : l'inscription se fait sur le site, Oni-Messenger s'y connecte ensuite.
    if (siteEnabled()) {
      return reply.code(403).send({ error: SITE_REGISTER_HINT, registerUrl: 'https://ashura-project.com/inscription' });
    }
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
    const body = req.body || {};
    // L'application envoie « username » ; l'API du site attend « login ».
    const login = String(body.login ?? body.username ?? '').trim();
    const password = String(body.password ?? '');

    if (!siteEnabled()) {
      const { rows } = await db.query('SELECT * FROM users WHERE username = $1', [login.toLowerCase()]);
      if (!rows.length || !(await checkPassword(password, rows[0].password_hash))) {
        return reply.code(401).send({ error: 'Pseudo ou mot de passe incorrect.' });
      }
      return { token: signToken(rows[0].id), user: publicUser(rows[0]) };
    }

    if (login === '' || password === '') {
      return reply.code(400).send({ error: 'Identifiant et mot de passe requis.' });
    }
    // Le mot de passe n'est jamais conservé ici : il part au site, qui renvoie un jeton d'API.
    const r = await siteLogin(login, password, String(req.headers['user-agent'] || '').slice(0, 190));
    const data = r.data || {};
    if (r.status !== 200 || !data.token || !data.user) {
      if (r.status === 401 || r.status === 403) {
        return reply.code(401).send({ error: data.error || 'Identifiant ou mot de passe incorrect.' });
      }
      return reply.code(503).send({ error: data.error || "Le site Ashura ne répond pas. Réessayez dans un instant." });
    }
    const local = await localUserForSite(db, data.user, String(data.token));
    return { token: signToken(local.id), user: publicUser(local) };
  });

  app.post('/api/logout', async (req) => {
    const { rows } = await db.query('SELECT site_token FROM users WHERE id = $1', [req.userId]);
    const token = rows[0]?.site_token || '';
    if (token && siteEnabled()) await siteLogout(token);
    await db.query("UPDATE users SET site_token = '' WHERE id = $1", [req.userId]);
    return { ok: true };
  });

  app.get('/api/me', async (req, reply) => {
    const { rows } = await db.query('SELECT * FROM users WHERE id = $1', [req.userId]);
    const u = rows[0];
    if (!u) return reply.code(401).send({ error: 'Compte introuvable.' });

    // Compte du site : nom et avatar suivent ceux du site. Une session révoquée côté site ferme la nôtre.
    if (siteEnabled() && u.site_token) {
      const age = u.site_synced_at ? Date.now() - new Date(u.site_synced_at).getTime() : Infinity;
      if (age > SYNC_MS) {
        const r = await siteMe(u.site_token);
        if (r.status === 200 && r.data?.user) {
          const { rows: upd } = await db.query(
            `UPDATE users
                SET email = $2,
                    avatar_url = CASE WHEN $3 <> '' THEN $3 ELSE avatar_url END,
                    site_synced_at = now()
              WHERE id = $1
              RETURNING *`,
            [u.id, String(r.data.user.email || ''), String(r.data.user.avatar || '')]
          );
          return { user: publicUser(upd[0]) };
        }
        if (r.status === 401 || r.status === 403) {
          await db.query("UPDATE users SET site_token = '' WHERE id = $1", [u.id]);
          return reply.code(401).send({ error: 'Votre session Ashura a expiré : reconnectez-vous.' });
        }
        // Site momentanément injoignable : on garde la session en cours.
      }
    }

    return { user: publicUser(u) };
  });

  app.patch('/api/me', async (req) => {
    const b = req.body || {};
    const fields = { displayName: 'display_name', bio: 'bio', avatarUrl: 'avatar_url', publicKey: 'public_key' };
    for (const [k, col] of Object.entries(fields)) {
      if (typeof b[k] === 'string') {
        await db.query(`UPDATE users SET ${col} = $1 WHERE id = $2`, [b[k].slice(0, k === 'bio' ? 300 : 2000), req.userId]);
      }
    }
    // Le mot de passe est celui du compte du site : on ne le change pas ici.
    if (!siteEnabled() && typeof b.password === 'string' && b.password.length >= 8) {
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
