import { publicUser } from '../auth.js';

// Contacts : ajout par pseudo (recherche, code QR ou lien d'invitation, tous donnent le pseudo).
export default async function contacts(app) {
  const db = app.db;

  app.get('/api/contacts', async (req) => {
    const { rows } = await db.query(
      `SELECT u.* FROM contacts c JOIN users u ON u.id = c.contact_id WHERE c.user_id = $1 ORDER BY u.display_name`,
      [req.userId]
    );
    return { contacts: rows.map((u) => ({ ...publicUser(u), online: app.hub.online(u.id) })) };
  });

  app.post('/api/contacts', async (req, reply) => {
    let name = String(req.body?.username || '').trim().toLowerCase();
    const m = name.match(/(?:add\/|u\/|@)([a-z0-9_.]{3,24})\/?$/);
    if (m) name = m[1];
    const { rows } = await db.query('SELECT * FROM users WHERE username = $1 OR id::text = $1', [name]);
    if (!rows.length) return reply.code(404).send({ error: 'Aucun utilisateur avec ce pseudo.' });
    if (rows[0].id === req.userId) return reply.code(400).send({ error: 'C\'est vous !' });
    await db.query('INSERT INTO contacts (user_id, contact_id) VALUES ($1, $2) ON CONFLICT DO NOTHING', [
      req.userId,
      rows[0].id,
    ]);
    app.hub.send(rows[0].id, { type: 'contact.added', by: req.userId });
    return { contact: publicUser(rows[0]) };
  });

  app.delete('/api/contacts/:id', async (req) => {
    await db.query('DELETE FROM contacts WHERE user_id = $1 AND contact_id = $2', [req.userId, req.params.id]);
    return { ok: true };
  });
}
