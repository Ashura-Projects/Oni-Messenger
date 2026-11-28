// Temps réel : les connexions WebSocket ouvertes de chaque utilisateur ; envoi d'événements.
export class Hub {
  constructor(db) {
    this.db = db;
    this.sockets = new Map(); // userId -> Set<socket>
  }

  add(userId, socket) {
    if (!this.sockets.has(userId)) this.sockets.set(userId, new Set());
    this.sockets.get(userId).add(socket);
  }

  remove(userId, socket) {
    const set = this.sockets.get(userId);
    if (!set) return;
    set.delete(socket);
    if (set.size === 0) this.sockets.delete(userId);
  }

  online(userId) {
    return this.sockets.has(userId);
  }

  send(userId, event) {
    const set = this.sockets.get(userId);
    if (!set) return false;
    const data = JSON.stringify(event);
    for (const s of set) {
      try {
        s.send(data);
      } catch {
        /* connexion fermée : retirée à la fermeture */
      }
    }
    return true;
  }

  async sendToChat(chatId, event, exceptUserId = null) {
    const { rows } = await this.db.query('SELECT user_id FROM chat_members WHERE chat_id = $1', [chatId]);
    for (const r of rows) if (r.user_id !== exceptUserId) this.send(r.user_id, event);
    return rows.map((r) => r.user_id);
  }
}
