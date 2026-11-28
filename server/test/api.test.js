import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { setup, register, api } from './helpers.js';
import { cleanup } from '../src/cleanup.js';
import { turnCredentials } from '../src/routes/realtime.js';

let app, db, a, b, c;

before(async () => {
  ({ app, db } = await setup());
  a = await register(app, 'ashura');
  b = await register(app, 'bob_le_lutin');
  c = await register(app, 'carla');
});
after(async () => {
  await app.close();
  await db.end();
});

test('comptes : pseudo unique, connexion, mot de passe jamais renvoyé', async () => {
  const dup = await app.inject({ method: 'POST', url: '/api/register', payload: { username: 'Ashura', password: 'xxxxxxxx1' } });
  assert.equal(dup.statusCode, 409);
  const bad = await app.inject({ method: 'POST', url: '/api/login', payload: { username: 'ashura', password: 'faux-mdp' } });
  assert.equal(bad.statusCode, 401);
  const ok = await app.inject({ method: 'POST', url: '/api/login', payload: { username: 'ASHURA', password: 'motdepasse1' } });
  assert.equal(ok.statusCode, 200);
  assert.equal(ok.json().user.password_hash, undefined);
  const me = await api(app, a, 'GET', '/api/me');
  assert.equal(me.body.user.username, 'ashura');
  assert.equal((await app.inject({ method: 'GET', url: '/api/me' })).statusCode, 401, 'sans jeton : refusé');
});

test('contacts : par pseudo, par lien ou QR (onimessenger://add/pseudo)', async () => {
  assert.equal((await api(app, a, 'POST', '/api/contacts', { username: 'bob_le_lutin' })).status, 200);
  assert.equal((await api(app, a, 'POST', '/api/contacts', { username: 'onimessenger://add/carla' })).status, 200);
  const list = await api(app, a, 'GET', '/api/contacts');
  assert.deepEqual(list.body.contacts.map((x) => x.username).sort(), ['bob_le_lutin', 'carla']);
  const s = await api(app, a, 'GET', '/api/users/search?q=bob');
  assert.equal(s.body.users[0].username, 'bob_le_lutin');
});

test('discussion à deux, message, lu, éphémère après lecture et minuterie', async () => {
  const d = await api(app, a, 'POST', '/api/chats/direct', { userId: b.user.id });
  const again = await api(app, b, 'POST', '/api/chats/direct', { userId: a.user.id });
  assert.equal(d.body.chat.id, again.body.chat.id, 'une seule discussion pour deux personnes');
  const id = d.body.chat.id;
  const m1 = await api(app, a, 'POST', `/api/chats/${id}/messages`, { kind: 'text', body: 'chiffré...', e2e: true });
  assert.equal(m1.status, 200);
  const m2 = await api(app, a, 'POST', `/api/chats/${id}/messages`, { kind: 'text', body: 'secret', ephemeral: 'after_read' });
  const m3 = await api(app, a, 'POST', `/api/chats/${id}/messages`, { kind: 'text', body: 'bientôt parti', ephemeral: 'timer', ttlSeconds: 30 });
  assert.ok(m3.body.message.expiresAt, 'minuterie : date d\'expiration');
  assert.equal((await api(app, a, 'POST', `/api/chats/${id}/messages`, { body: 'x', ephemeral: 'timer', ttlSeconds: 7 })).status, 400);
  let list = await api(app, b, 'GET', '/api/chats');
  assert.equal(list.body.chats[0].unread, 3);
  assert.equal(list.body.chats[0].title, 'ASHURA', 'titre = l\'autre personne');
  await api(app, b, 'POST', `/api/chats/${id}/read`, { lastId: m3.body.message.id });
  list = await api(app, b, 'GET', '/api/chats');
  assert.equal(list.body.chats[0].unread, 0);
  // « après lecture » : expire quelques secondes après lecture ; on force l'heure pour le test
  const r = await db.query('SELECT expires_at FROM messages WHERE id = $1', [m2.body.message.id]);
  assert.ok(r.rows[0].expires_at, 'lu par tous : expiration programmée');
  await db.query("UPDATE messages SET expires_at = now() - interval '1 second' WHERE id IN ($1, $2)", [m2.body.message.id, m3.body.message.id]);
  const n = await cleanup(app);
  assert.equal(n.messages, 2);
  const msgs = await api(app, b, 'GET', `/api/chats/${id}/messages`);
  assert.deepEqual(msgs.body.messages.map((x) => x.id), [m1.body.message.id], 'seul le message gardé reste');
  assert.equal((await api(app, c, 'GET', `/api/chats/${id}/messages`)).status, 403, 'les autres ne lisent pas');
});

test('groupes publics et privés', async () => {
  const pub = await api(app, a, 'POST', '/api/chats/group', { title: 'Les Onis', isPublic: true, memberIds: [b.user.id] });
  const priv = await api(app, a, 'POST', '/api/chats/group', { title: 'Secret', isPublic: false });
  const found = await api(app, c, 'GET', '/api/groups/public?q=oni');
  assert.equal(found.body.groups.length, 1, 'le groupe privé n\'apparaît pas');
  assert.equal((await api(app, c, 'POST', `/api/chats/${pub.body.chat.id}/members`, {})).status, 200, 'rejoindre un groupe public');
  assert.equal((await api(app, c, 'POST', `/api/chats/${priv.body.chat.id}/members`, {})).status, 403, 'groupe privé : invitation');
  assert.equal((await api(app, a, 'POST', `/api/chats/${priv.body.chat.id}/members`, { userIds: [c.user.id] })).status, 200);
  const info = await api(app, c, 'GET', `/api/chats/${priv.body.chat.id}`);
  assert.equal(info.body.chat.memberCount, 2);
  assert.equal((await api(app, c, 'PATCH', `/api/chats/${priv.body.chat.id}`, { title: 'X' })).status, 403);
  assert.equal((await api(app, c, 'DELETE', `/api/chats/${priv.body.chat.id}/members/${c.user.id}`)).status, 200, 'quitter');
});

test('publications et stories (public / contacts), stories 24 h', async () => {
  await api(app, b, 'POST', '/api/posts', { text: 'Bonjour tout le monde', visibility: 'public' });
  await api(app, b, 'POST', '/api/posts', { text: 'Pour mes contacts', visibility: 'contacts' });
  // a suit b ; b n'a pas a en contact → a ne voit que le public de b
  let feed = await api(app, a, 'GET', '/api/feed');
  assert.deepEqual(feed.body.posts.map((p) => p.text), ['Bonjour tout le monde']);
  await api(app, b, 'POST', '/api/contacts', { username: 'ashura' });
  feed = await api(app, a, 'GET', '/api/feed');
  assert.equal(feed.body.posts.length, 2, 'devenu contact de b : il voit tout');
  const prof = await api(app, c, 'GET', `/api/users/${b.user.id}/posts`);
  assert.equal(prof.body.posts.length, 1);
  const st = await api(app, b, 'POST', '/api/stories', { text: 'Ma story', visibility: 'contacts' });
  let s = await api(app, a, 'GET', '/api/stories');
  assert.equal(s.body.groups[0].stories[0].text, 'Ma story');
  assert.equal((await api(app, c, 'GET', '/api/stories')).body.groups.length, 0, 'story réservée aux contacts');
  await api(app, a, 'POST', `/api/stories/${st.body.id}/view`);
  const v = await api(app, b, 'GET', `/api/stories/${st.body.id}/views`);
  assert.equal(v.body.viewers[0].username, 'ashura');
  await db.query("UPDATE stories SET expires_at = now() - interval '1 minute'");
  await cleanup(app);
  s = await api(app, a, 'GET', '/api/stories');
  assert.equal(s.body.groups.length, 0, 'story partie après 24 h');
});

test('médias et appels (identifiants TURN)', async () => {
  const boundary = 'XYZ';
  const payload = `--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="p.jpg"\r\nContent-Type: image/jpeg\r\n\r\nJPEGDATA\r\n--${boundary}--\r\n`;
  const up = await app.inject({ method: 'POST', url: '/api/media', payload, headers: { ...a.h, 'content-type': `multipart/form-data; boundary=${boundary}` } });
  assert.equal(up.statusCode, 200);
  const url = up.json().url;
  assert.match(url, /^\/media\/[0-9a-f-]+\.jpg$/);
  const get = await app.inject({ method: 'GET', url });
  assert.equal(get.body, 'JPEGDATA');
  const t = turnCredentials(a.user.id);
  assert.ok(t.iceServers.length >= 2, 'STUN et TURN proposés');
  const turn = t.iceServers.find((s) => String(s.urls).includes('turn:'));
  assert.ok(turn && turn.credential, 'le relais TURN a des identifiants');
  assert.ok(t.iceServers.some((s) => String(s.urls).includes('stun:')));
});

test('version de l\'application (mise à jour depuis le VPS)', async () => {
  const { writeFile, mkdir } = await import('node:fs/promises');
  const { config } = await import('../src/config.js');
  await mkdir(config.apkDir, { recursive: true });
  await writeFile(`${config.apkDir}/latest.json`, JSON.stringify({ versionCode: 7, versionName: '1.0.7', url: '/apk/oni-7.apk' }));
  await writeFile(`${config.apkDir}/oni-7.apk`, 'APK');
  const r = await app.inject({ method: 'GET', url: '/api/app/version' });
  assert.equal(r.json().versionCode, 7);
  assert.equal((await app.inject({ method: 'GET', url: '/apk/oni-7.apk' })).body, 'APK', 'téléchargement sans connexion');
});
