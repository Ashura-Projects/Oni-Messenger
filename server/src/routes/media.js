import { randomUUID } from 'node:crypto';
import { createWriteStream } from 'node:fs';
import { mkdir, unlink } from 'node:fs/promises';
import { pipeline } from 'node:stream/promises';
import path from 'node:path';
import { config } from '../config.js';

// Fichiers : photos, vocaux, avatars, stories. Noms aléatoires (impossibles à deviner) ; les médias des
// messages chiffrés sont envoyés déjà chiffrés par l'application.
const EXT = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'audio/mp4': 'm4a', 'audio/aac': 'aac', 'audio/mpeg': 'mp3', 'audio/ogg': 'ogg', 'application/octet-stream': 'bin' };

export default async function media(app) {
  await mkdir(config.mediaDir, { recursive: true });

  app.post('/api/media', async (req, reply) => {
    const file = await req.file();
    if (!file) return reply.code(400).send({ error: 'Aucun fichier.' });
    const ext = EXT[file.mimetype] || 'bin';
    const name = `${randomUUID()}.${ext}`;
    await pipeline(file.file, createWriteStream(path.join(config.mediaDir, name)));
    if (file.file.truncated) {
      await unlink(path.join(config.mediaDir, name));
      return reply.code(413).send({ error: `Fichier trop gros (${config.maxUploadMb} Mo au plus).` });
    }
    return { url: `/media/${name}` };
  });
}

// Efface le fichier d'un média qui n'est plus utilisé (message éphémère, story expirée).
export async function removeMedia(url) {
  if (!url || !url.startsWith('/media/')) return;
  try {
    await unlink(path.join(config.mediaDir, path.basename(url)));
  } catch {
    /* déjà effacé */
  }
}
