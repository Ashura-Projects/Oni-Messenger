import pg from 'pg';
import { readFile } from 'node:fs/promises';

// Connexion à PostgreSQL et création du schéma.
export async function openDb(url) {
  const pool = new pg.Pool({ connectionString: url, max: 10 });
  const sql = await readFile(new URL('./schema.sql', import.meta.url), 'utf8');
  await pool.query(sql);
  return pool;
}
