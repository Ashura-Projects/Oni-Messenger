// Réglages du serveur (variables d'environnement ; valeurs par défaut pour le développement et les tests).
export const config = {
  port: Number(process.env.PORT || 3000),
  databaseUrl: process.env.DATABASE_URL || 'postgres://oni@localhost:5432/oni',
  jwtSecret: process.env.JWT_SECRET || 'dev-secret-a-changer',
  mediaDir: process.env.MEDIA_DIR || './data/media',
  apkDir: process.env.APK_DIR || './data/apk',
  publicUrl: process.env.PUBLIC_URL || 'http://localhost:3000',
  turnSecret: process.env.TURN_SECRET || 'dev-turn',
  turnHost: process.env.TURN_HOST || 'localhost',
  maxUploadMb: Number(process.env.MAX_UPLOAD_MB || 25),
  // Comptes uniques : l'API du site Ashura (login, me, logout). Vide = comptes locaux (tests hors ligne).
  siteApiUrl: (process.env.SITE_API_URL || '').replace(/\/+$/, ''),
  siteTimeoutMs: Number(process.env.SITE_TIMEOUT_MS || 12000),
  storyHours: 24,
  maxGroupMembers: 256,
  afterReadDelaySeconds: 5,
  allowedTtl: [30, 60, 300, 3600, 86400, 604800],
};
