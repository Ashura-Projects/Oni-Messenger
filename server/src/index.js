import { config } from './config.js';
import { openDb } from './db.js';
import { buildApp } from './app.js';
import { cleanup } from './cleanup.js';

const db = await openDb(config.databaseUrl);
const app = await buildApp(db, { logger: true });
setInterval(() => cleanup(app).catch((e) => app.log.error(e)), 15000);
await app.listen({ port: config.port, host: '0.0.0.0' });
