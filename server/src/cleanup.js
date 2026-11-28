// Ménage régulier : messages éphémères expirés (et leurs fichiers), stories de plus de 24 h.
export async function cleanup(app) {
  const db = app.db;
  const m = await db.query('DELETE FROM messages WHERE expires_at IS NOT NULL AND expires_at <= now() RETURNING id, chat_id, media_url');
  for (const r of m.rows) {
    await app.removeMedia(r.media_url);
    await app.hub.sendToChat(r.chat_id, { type: 'message.deleted', chatId: r.chat_id, id: Number(r.id) });
  }
  const s = await db.query('DELETE FROM stories WHERE expires_at <= now() RETURNING media_url');
  for (const r of s.rows) await app.removeMedia(r.media_url);
  return { messages: m.rowCount, stories: s.rowCount };
}
