#!/usr/bin/env bash
# Installation / mise à jour d'Oni-Messenger sur le VPS (lancé par GitHub Actions, en root).
set -euo pipefail
IP="${1:?ip}"
DOMAIN="$(echo "$IP" | tr . -).sslip.io"
ROOT=/opt/oni
mkdir -p "$ROOT/data/media" "$ROOT/data/postgres" "$ROOT/data/apk"
export DEBIAN_FRONTEND=noninteractive

# 1. Docker
if ! command -v docker >/dev/null 2>&1; then
  apt-get update -q
  apt-get install -y -q docker.io docker-compose-v2 || apt-get install -y -q docker.io docker-compose
  systemctl enable --now docker
fi
if docker compose version >/dev/null 2>&1; then DC="docker compose"; else DC="docker-compose"; fi

# 2. Secrets (une seule fois)
if [ ! -f "$ROOT/.env" ]; then
  umask 077
  {
    echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)"
    echo "JWT_SECRET=$(openssl rand -hex 48)"
    echo "TURN_SECRET=$(openssl rand -hex 32)"
  } > "$ROOT/.env"
fi
sed -i '/^PUBLIC_IP=/d;/^DOMAIN=/d' "$ROOT/.env"
echo "PUBLIC_IP=$IP" >> "$ROOT/.env"
echo "DOMAIN=$DOMAIN" >> "$ROOT/.env"

# 2b. Clé de signature de l'application (une seule fois) : chaque mise à jour doit être signée par la même clé
if [ ! -f "$ROOT/keystore.jks" ]; then
  command -v keytool >/dev/null 2>&1 || apt-get install -y -q openjdk-17-jre-headless
  umask 077
  openssl rand -hex 20 > "$ROOT/keystore.pass"
  keytool -genkeypair -keystore "$ROOT/keystore.jks" -alias oni -keyalg RSA -keysize 2048 -validity 20000 \
    -storepass "$(cat "$ROOT/keystore.pass")" -keypass "$(cat "$ROOT/keystore.pass")" \
    -dname "CN=Oni-Messenger, O=Ashura" >/dev/null
fi

# 3. Caddy (HTTPS automatique) devant l'API
if ! command -v caddy >/dev/null 2>&1; then
  apt-get update -q && apt-get install -y -q caddy
fi
CF=/etc/caddy/Caddyfile
SITE="$DOMAIN {
	encode gzip
	reverse_proxy 127.0.0.1:3000
}"
if [ -f "$CF" ] && ! grep -q "$DOMAIN" "$CF"; then
  cp "$CF" "$CF.avant-oni.$(date +%s)"
  if grep -q "/usr/share/caddy" "$CF" && ! grep -qE '^[a-z0-9].*\{' <(grep -v '^:80' "$CF" | grep -v '^#'); then
    echo "$SITE" > "$CF"   # configuration d'origine (page par défaut) : remplacée
  else
    printf '\n%s\n' "$SITE" >> "$CF"   # autres sites présents : on ajoute le nôtre
  fi
elif [ ! -f "$CF" ]; then
  mkdir -p /etc/caddy && echo "$SITE" > "$CF"
fi
systemctl enable caddy >/dev/null 2>&1 || true
systemctl reload caddy || systemctl restart caddy

# 4. Pare-feu local (ufw), si actif
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 80/tcp; ufw allow 443/tcp; ufw allow 3478; ufw allow 49152:49200/udp
fi

# 5. Lancement
cd "$ROOT/src/deploy"
$DC --env-file "$ROOT/.env" up -d --build --remove-orphans
docker image prune -f >/dev/null 2>&1 || true
for i in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:3000/health >/dev/null; then echo "API OK"; break; fi
  sleep 2
done
curl -fsS http://127.0.0.1:3000/health
echo "Oni-Messenger en ligne : https://$DOMAIN"
