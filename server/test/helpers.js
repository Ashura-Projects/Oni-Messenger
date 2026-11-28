import { openDb } from '../src/db.js';
import { buildApp } from '../src/app.js';

// Base de test vidée avant chaque fichier (DATABASE_URL pointe vers une base jetable).
export async function setup() {
  const db = await openDb(process.env.DATABASE_URL || 'postgres://oni@localhost:5433/oni_test');
  await db.query('TRUNCATE users, chats, messages, posts, stories CASCADE');
  const app = await buildApp(db);
  await app.ready();
  return { app, db };
}

export async function register(app, username, password = 'motdepasse1') {
  const r = await app.inject({ method: 'POST', url: '/api/register', payload: { username, displayName: username.toUpperCase(), password, publicKey: `pk-${username}` } });
  const body = r.json();
  if (r.statusCode !== 200) throw new Error(JSON.stringify(body));
  return { token: body.token, user: body.user, h: { authorization: `Bearer ${body.token}` } };
}

export async function api(app, who, method, url, payload) {
  const r = await app.inject({ method, url, payload, headers: who.h });
  return { status: r.statusCode, body: r.body ? r.json() : null };
}
