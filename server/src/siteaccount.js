import { config } from './config.js';

// Comptes uniques Ashura : Oni-Messenger ne crée plus de comptes à lui, il s'appuie sur l'API du site
// (`POST /api/login`, `GET /api/me`, `POST /api/logout`). Le jeton renvoyé par le site est conservé
// côté serveur pour rafraîchir le profil ; l'application, elle, reçoit un jeton Oni (JWT).

export const SITE_REGISTER_HINT =
  "Les comptes sont uniques : créez le vôtre sur ashura-project.com/inscription, puis connectez-vous ici avec le même identifiant.";

/** Les comptes du site sont-ils branchés ? (SITE_API_URL renseignée) */
export function siteEnabled() {
  return config.siteApiUrl !== '';
}

/** Appel JSON à l'API du site ; renvoie { status, data } sans jamais lever d'exception. */
async function siteRequest(method, path, { token = '', body } = {}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), config.siteTimeoutMs);
  try {
    const res = await fetch(config.siteApiUrl + path, {
      method,
      headers: {
        accept: 'application/json',
        ...(body ? { 'content-type': 'application/json' } : {}),
        ...(token ? { authorization: `Bearer ${token}` } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
      signal: controller.signal,
    });
    const text = await res.text();
    let data = {};
    try {
      data = text ? JSON.parse(text) : {};
    } catch {
      data = {};
    }
    return { status: res.status, data };
  } catch {
    return { status: 0, data: { error: "Le site Ashura ne répond pas. Réessayez dans un instant." } };
  } finally {
    clearTimeout(timer);
  }
}

/** Connexion avec un compte du site ; renvoie { status, data: { token, user } }. */
export function siteLogin(login, password, device) {
  return siteRequest('POST', '/api/login', { body: { login, password, device } });
}

/** Profil à jour du compte connecté (nom, avatar) ; 401 si la session du site a expiré. */
export function siteMe(token) {
  return siteRequest('GET', '/api/me', { token });
}

/** Ferme la session côté site (le jeton y est supprimé). */
export function siteLogout(token) {
  return siteRequest('POST', '/api/logout', { token });
}

// Pseudo local : minuscules, lettres/chiffres/_/. et 24 caractères au plus (règles de la table `users`).
function localUsername(raw, siteId) {
  let u = String(raw || '')
    .toLowerCase()
    .replace(/[^a-z0-9_.]/g, '_')
    .replace(/_{2,}/g, '_')
    .slice(0, 24);
  if (u.length < 3) u = `ashura_${siteId}`.slice(0, 24);
  return u;
}

/**
 * Ligne locale correspondant à un compte du site (les discussions, messages et contacts gardent des
 * identifiants internes). Créée au premier login, mise à jour ensuite ; l'ancien compte local du même
 * pseudo est repris s'il existe pour ne rien perdre.
 */
export async function localUserForSite(db, siteUser, token) {
  const siteId = Number(siteUser?.id);
  if (!Number.isFinite(siteId)) throw new Error('Compte du site invalide.');
  const username = String(siteUser.username || '');
  const email = String(siteUser.email || '');
  const avatar = String(siteUser.avatar || '');

  const linked = await db.query('SELECT * FROM users WHERE site_user_id = $1', [siteId]);
  if (linked.rowCount) {
    const { rows } = await db.query(
      `UPDATE users
          SET site_token = $2, email = $3,
              avatar_url = CASE WHEN $4 <> '' THEN $4 ELSE avatar_url END,
              site_synced_at = now()
        WHERE id = $1
        RETURNING *`,
      [linked.rows[0].id, token, email, avatar]
    );
    return rows[0];
  }

  const wanted = localUsername(username, siteId);

  // Reprise d'un compte local antérieur (même pseudo, jamais rattaché à un compte du site).
  const same = await db.query('SELECT * FROM users WHERE username = $1 AND site_user_id IS NULL', [wanted]);
  if (same.rowCount) {
    const { rows } = await db.query(
      `UPDATE users
          SET site_user_id = $2, site_token = $3, email = $4,
              avatar_url = CASE WHEN $5 <> '' THEN $5 ELSE avatar_url END,
              password_hash = '', site_synced_at = now()
        WHERE id = $1
        RETURNING *`,
      [same.rows[0].id, siteId, token, email, avatar]
    );
    return rows[0];
  }

  try {
    const { rows } = await db.query(
      `INSERT INTO users (username, display_name, password_hash, email, avatar_url, site_user_id, site_token, site_synced_at)
       VALUES ($1, $2, '', $3, $4, $5, $6, now())
       RETURNING *`,
      [wanted, (username || wanted).slice(0, 40), email, avatar, siteId, token]
    );
    return rows[0];
  } catch {
    // Pseudo déjà pris par une autre personne : on suffixe avec l'identifiant du site.
    const fallback = `${wanted.slice(0, 14)}_${siteId}`.slice(0, 24);
    const { rows } = await db.query(
      `INSERT INTO users (username, display_name, password_hash, email, avatar_url, site_user_id, site_token, site_synced_at)
       VALUES ($1, $2, '', $3, $4, $5, $6, now())
       RETURNING *`,
      [fallback, (username || fallback).slice(0, 40), email, avatar, siteId, token]
    );
    return rows[0];
  }
}
