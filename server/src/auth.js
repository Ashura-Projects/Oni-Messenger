import bcrypt from 'bcryptjs';
import jwt from 'jsonwebtoken';
import { config } from './config.js';

export const USERNAME_RE = /^[a-z0-9_.]{3,24}$/;

export function hashPassword(p) {
  return bcrypt.hash(p, 10);
}

export function checkPassword(p, hash) {
  // Les comptes du site n'ont pas de mot de passe local : la vérification se fait sur ashura-project.com.
  if (!hash) return Promise.resolve(false);
  return bcrypt.compare(p, hash);
}

export function signToken(userId) {
  return jwt.sign({ sub: userId }, config.jwtSecret, { expiresIn: '180d' });
}

export function verifyToken(token) {
  try {
    return jwt.verify(token, config.jwtSecret).sub;
  } catch {
    return null;
  }
}

// Décorateur Fastify : request.userId ou 401.
export function requireAuth(app) {
  app.decorateRequest('userId', null);
  app.addHook('onRequest', async (req, reply) => {
    if (req.routeOptions.config?.public || req.url.startsWith('/media/') || req.url.startsWith('/apk/')) return;
    const h = req.headers.authorization || '';
    const token = h.startsWith('Bearer ') ? h.slice(7) : req.query?.token;
    const uid = token ? verifyToken(token) : null;
    if (!uid) return reply.code(401).send({ error: 'Connexion requise.' });
    req.userId = uid;
  });
}

// Profil public d'un utilisateur (jamais le mot de passe).
export function publicUser(u) {
  if (!u) return null;
  return {
    id: u.id,
    username: u.username,
    displayName: u.display_name,
    bio: u.bio,
    avatarUrl: u.avatar_url,
    publicKey: u.public_key,
    lastSeen: u.last_seen,
  };
}
