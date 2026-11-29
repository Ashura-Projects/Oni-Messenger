import { createSign } from 'node:crypto';
import { readFile } from 'node:fs/promises';

// Notifications poussées par Firebase Cloud Messaging (FCM HTTP v1) : elles réveillent le téléphone
// même quand l'application est fermée. Sans clé de service configurée, tout ce module est inactif et
// le serveur garde son fonctionnement habituel (application ouverte uniquement).
//
// FIREBASE_SERVICE_ACCOUNT = contenu JSON complet du compte de service, ou chemin d'un fichier .json.

let account; // undefined = pas encore lu, null = absent
let token; // { value, expiresAt }

async function loadAccount() {
  if (account !== undefined) return account;
  account = null;
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT;
  if (raw && raw.trim()) {
    try {
      const text = raw.trim().startsWith('{') ? raw : await readFile(raw.trim(), 'utf8');
      const json = JSON.parse(text);
      if (json.client_email && json.private_key && json.project_id) account = json;
    } catch {
      account = null;
    }
  }
  return account;
}

export async function pushConfigured() {
  return (await loadAccount()) != null;
}

async function accessToken() {
  if (token && token.expiresAt > Date.now() + 60000) return token.value;
  const cred = await loadAccount();
  if (!cred) return null;
  const now = Math.floor(Date.now() / 1000);
  const header = Buffer.from(JSON.stringify({ alg: 'RS256', typ: 'JWT' })).toString('base64url');
  const claims = Buffer.from(
    JSON.stringify({
      iss: cred.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    })
  ).toString('base64url');
  const signature = createSign('RSA-SHA256').update(`${header}.${claims}`).sign(cred.private_key, 'base64url');
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: `${header}.${claims}.${signature}`,
    }),
  });
  const json = await res.json().catch(() => ({}));
  if (!json.access_token) throw new Error(json.error_description || 'Jeton Firebase refusé.');
  token = { value: json.access_token, expiresAt: Date.now() + (Number(json.expires_in || 3600) - 300) * 1000 };
  return token.value;
}

/**
 * Envoie une notification aux téléphones de `userIds`.
 * `data` doit être entièrement composé de chaînes (contrainte FCM) ; c'est l'application qui affiche
 * la notification, ce qui lui permet de garder sa sonnerie d'appel et sa photo d'appelant.
 */
export async function sendPush(db, userIds, { data = {}, high = false } = {}) {
  const list = [...new Set(userIds.filter(Boolean))];
  if (!list.length) return 0;
  if (!(await loadAccount())) return 0;
  const { rows } = await db.query('SELECT token FROM push_tokens WHERE user_id = ANY($1::uuid[])', [list]);
  if (!rows.length) return 0;
  let sent = 0;
  let auth;
  try {
    auth = await accessToken();
  } catch {
    return 0;
  }
  if (!auth) return 0;
  const payload = Object.fromEntries(Object.entries(data).map(([k, v]) => [k, String(v ?? '')]));
  await Promise.all(
    rows.map(async (r) => {
      try {
        const res = await fetch(`https://fcm.googleapis.com/v1/projects/${(await loadAccount()).project_id}/messages:send`, {
          method: 'POST',
          headers: { authorization: `Bearer ${auth}`, 'content-type': 'application/json' },
          body: JSON.stringify({
            message: {
              token: r.token,
              data: payload,
              android: { priority: high ? 'high' : 'normal', ttl: '120s' },
            },
          }),
        });
        if (res.ok) {
          sent++;
          return;
        }
        // Jeton mort (application désinstallée, données effacées) : on le retire.
        const body = await res.json().catch(() => ({}));
        const code = body?.error?.details?.find((d) => d.errorCode)?.errorCode || body?.error?.status;
        if (res.status === 404 || code === 'UNREGISTERED' || code === 'INVALID_ARGUMENT') {
          await db.query('DELETE FROM push_tokens WHERE token = $1', [r.token]).catch(() => {});
        }
      } catch {
        /* réseau : la notification sera simplement manquée */
      }
    })
  );
  return sent;
}
