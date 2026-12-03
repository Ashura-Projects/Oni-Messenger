#!/usr/bin/env bash
# Installation / mise à jour d'Oni-Messenger sur le VPS (lancé par GitHub Actions, en root).
# Sans Docker (plus léger sur un petit VPS) : Node.js, PostgreSQL et coturn installés directement,
# l'API tourne en service systemd « oni-api », Caddy fait le HTTPS devant.
set -euo pipefail
IP="${1:?ip}"
DOMAIN="$(echo "$IP" | tr . -).sslip.io"
ROOT=/opt/oni
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
mkdir -p "$ROOT/data/media" "$ROOT/data/apk"

# 0. Docker n'est plus utilisé (il avait coupé le réseau du VPS) : arrêté s'il est là.
if systemctl list-unit-files | grep -q '^docker.service'; then
  systemctl disable --now docker.socket docker.service containerd.service 2>/dev/null || true
fi

# 1. Paquets
NEED=""
command -v node >/dev/null 2>&1 || NEED="$NEED nodejs"
command -v psql >/dev/null 2>&1 || NEED="$NEED postgresql"
command -v turnserver >/dev/null 2>&1 || NEED="$NEED coturn"
command -v caddy >/dev/null 2>&1 || NEED="$NEED caddy"
command -v keytool >/dev/null 2>&1 || NEED="$NEED openjdk-17-jre-headless"
if [ -n "$NEED" ]; then
  apt-get update -q
  apt-get install -y -q $NEED
fi

# 2. Secrets (une seule fois)
if [ ! -f "$ROOT/.env" ]; then
  umask 077
  {
    echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)"
    echo "JWT_SECRET=$(openssl rand -hex 48)"
    echo "TURN_SECRET=$(openssl rand -hex 32)"
  } > "$ROOT/.env"
fi
set -a; . "$ROOT/.env"; set +a

# 3. Base PostgreSQL
systemctl enable --now postgresql
su postgres -c "psql -tAc \"SELECT 1 FROM pg_roles WHERE rolname='oni'\"" | grep -q 1 \
  || su postgres -c "psql -c \"CREATE ROLE oni LOGIN PASSWORD '$POSTGRES_PASSWORD'\""
su postgres -c "psql -tAc \"SELECT 1 FROM pg_database WHERE datname='oni'\"" | grep -q 1 \
  || su postgres -c "createdb -O oni oni"

# 4. Clé de signature de l'application (une seule fois) : chaque mise à jour doit être signée par la même clé
if [ ! -f "$ROOT/keystore.jks" ]; then
  umask 077
  openssl rand -hex 20 > "$ROOT/keystore.pass"
  keytool -genkeypair -keystore "$ROOT/keystore.jks" -alias oni -keyalg RSA -keysize 2048 -validity 20000 \
    -storepass "$(cat "$ROOT/keystore.pass")" -keypass "$(cat "$ROOT/keystore.pass")" \
    -dname "CN=Oni-Messenger, O=Ashura" >/dev/null
fi

# 5. API (préparée par GitHub Actions avec ses dépendances) en service systemd
rm -rf "$ROOT/api.new" && cp -r "$ROOT/src/server" "$ROOT/api.new"
rm -rf "$ROOT/api" && mv "$ROOT/api.new" "$ROOT/api"
cat > /etc/systemd/system/oni-api.service <<UNIT
[Unit]
Description=Oni-Messenger API
After=network.target postgresql.service

[Service]
WorkingDirectory=$ROOT/api
Environment=PORT=3000
Environment=DATABASE_URL=postgres://oni:$POSTGRES_PASSWORD@127.0.0.1:5432/oni
Environment=JWT_SECRET=$JWT_SECRET
Environment=TURN_SECRET=$TURN_SECRET
Environment=TURN_HOST=$IP
Environment=PUBLIC_URL=https://$DOMAIN
# Comptes uniques : la connexion se fait avec le compte du site Ashura.
Environment=SITE_API_URL=${SITE_API_URL:-https://ashura-project.com}
Environment=MEDIA_DIR=$ROOT/data/media
Environment=APK_DIR=$ROOT/data/apk
$([ -f "$ROOT/firebase.json" ] && echo "Environment=FIREBASE_SERVICE_ACCOUNT=$ROOT/firebase.json")
ExecStart=/usr/bin/node src/index.js
Restart=always
RestartSec=3
MemoryMax=600M

[Install]
WantedBy=multi-user.target
UNIT

# 6. Relais d'appels (coturn)
# Chez IONOS Cloud, l'IP publique est NATée vers une IP privée : coturn doit connaître les deux,
# sinon il annonce une adresse de relais injoignable et les appels ne passent jamais.
PRIV_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="src") print $(i+1)}' | head -1)"
EXTERNAL_IP="external-ip=$IP"
if [ -n "$PRIV_IP" ] && [ "$PRIV_IP" != "$IP" ]; then EXTERNAL_IP="external-ip=$IP/$PRIV_IP"; fi
# Plage de ports du relais : un appel relayé occupe 2 ports, donc 49201-65000 (~15 800 ports)
# permet plusieurs milliers d'appels simultanés au lieu d'une vingtaine. Ces bornes correspondent
# exactement à ce que le pare-feu IONOS accepte (49201-65000). Les ports éphémères du système sont
# ramenés sous 49201 pour ne jamais recouvrir la plage (sinon coturn ne peut plus réserver un port
# déjà pris par une connexion sortante).
echo 'net.ipv4.ip_local_port_range = 32768 49200' > /etc/sysctl.d/99-oni-coturn.conf
sysctl -q -p /etc/sysctl.d/99-oni-coturn.conf

cat > /etc/turnserver.conf <<TURN
listening-port=3478
min-port=49201
max-port=65000
use-auth-secret
static-auth-secret=$TURN_SECRET
realm=$DOMAIN
$EXTERNAL_IP
fingerprint
no-cli
no-tls
no-dtls
TURN
sed -i 's/^#\?TURNSERVER_ENABLED=.*/TURNSERVER_ENABLED=1/' /etc/default/coturn 2>/dev/null || true

# 7. Caddy (HTTPS automatique) devant l'API
CF=/etc/caddy/Caddyfile
SITE="$DOMAIN {
	encode gzip
	reverse_proxy 127.0.0.1:3000
}"
if [ -f "$CF" ] && ! grep -q "$DOMAIN" "$CF"; then
  cp "$CF" "$CF.avant-oni.$(date +%s)"
  if grep -q "/usr/share/caddy" "$CF"; then echo "$SITE" > "$CF"; else printf '\n%s\n' "$SITE" >> "$CF"; fi
elif [ ! -f "$CF" ]; then
  mkdir -p /etc/caddy && echo "$SITE" > "$CF"
fi

# 8. Pare-feu local (ufw), s'il est actif
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 22/tcp; ufw allow 80/tcp; ufw allow 443/tcp; ufw allow 3478; ufw allow 49201:65000/udp
fi

systemctl daemon-reload
systemctl enable --now oni-api coturn caddy
systemctl restart oni-api coturn
systemctl reload caddy || systemctl restart caddy
for i in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:3000/health >/dev/null 2>&1; then break; fi
  sleep 2
done
curl -fsS http://127.0.0.1:3000/health
echo

# 9. Diagnostic du relais d'appels : sans coturn sur 3478, les appels ne passent pas sur les
#    réseaux mobiles (qui exigent un relais) ; on retente une fois et on laisse une trace.
if ! ss -lntu 2>/dev/null | grep -q ':3478 '; then
  echo "coturn n'écoute pas sur 3478 : redémarrage" >&2
  journalctl -u coturn -n 20 --no-pager >&2 || true
  systemctl restart coturn || true
  sleep 3
fi
systemctl is-active coturn || true
ss -lntu 2>/dev/null | grep -E ':(3478) ' >&2 || echo "ATTENTION : coturn ne répond pas sur 3478/tcp+udp (pare-feu IONOS ?)" >&2
echo "Relais d'appels : ports UDP 49201-65000 à ouvrir dans le pare-feu IONOS (en plus de 3478)." >&2

echo "Oni-Messenger en ligne : https://$DOMAIN"
