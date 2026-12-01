#!/usr/bin/env bash
# Puts an app that listens on a local port behind Nginx with a free, auto-renewing
# Let's Encrypt certificate.
#
#   sudo ./add-site.sh --domain app.example.com --port 3000 --email admin@example.com
#
# Options:
#   --static /var/www/site   serve a static folder instead of proxying to a port
#   --no-ssl                 HTTP only (e.g. while DNS is not ready yet)
set -euo pipefail

DOMAIN="" PORT="" EMAIL="" STATIC_DIR="" SSL=1
NGINX_DIR="${NGINX_DIR:-/etc/nginx}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2 ;;
    --port)   PORT="$2"; shift 2 ;;
    --email)  EMAIL="$2"; shift 2 ;;
    --static) STATIC_DIR="$2"; shift 2 ;;
    --no-ssl) SSL=0; shift ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$DOMAIN" ]] || { echo "--domain is required" >&2; exit 1; }
[[ -n "$PORT" || -n "$STATIC_DIR" ]] || { echo "--port or --static is required" >&2; exit 1; }
[[ $SSL -eq 0 || -n "$EMAIL" ]] || { echo "--email is required for SSL" >&2; exit 1; }

if [[ "${RENDER_ONLY:-0}" != "1" ]]; then
  [[ $EUID -eq 0 ]] || { echo "run as root (sudo)" >&2; exit 1; }
  command -v nginx >/dev/null || { apt-get update -q && apt-get install -yq nginx; }
  if [[ $SSL -eq 1 ]] && ! command -v certbot >/dev/null; then
    apt-get install -yq certbot python3-certbot-nginx
  fi
fi

mkdir -p "$NGINX_DIR/sites-available" "$NGINX_DIR/sites-enabled"
CONF="$NGINX_DIR/sites-available/$DOMAIN.conf"

if [[ -n "$STATIC_DIR" ]]; then
  LOCATION="    root $STATIC_DIR;
    index index.html;
    location / {
        try_files \$uri \$uri/ /index.html;
    }"
else
  LOCATION="    location / {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \"upgrade\";
        proxy_read_timeout 300s;
    }"
fi

cat > "$CONF" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;

    client_max_body_size 50m;

    add_header X-Content-Type-Options nosniff always;
    add_header X-Frame-Options SAMEORIGIN always;
    add_header Referrer-Policy strict-origin-when-cross-origin always;

$LOCATION
}
EOF
ln -sf "$CONF" "$NGINX_DIR/sites-enabled/$DOMAIN.conf"
echo "nginx config: $CONF"

[[ "${RENDER_ONLY:-0}" == "1" ]] && exit 0

rm -f "$NGINX_DIR/sites-enabled/default"
nginx -t
systemctl reload nginx

if [[ $SSL -eq 1 ]]; then
  if ! certbot --nginx -d "$DOMAIN" -m "$EMAIL" --agree-tos --no-eff-email --redirect -n; then
    echo >&2
    echo "Certificate could not be issued. The site is still served over plain HTTP." >&2
    echo "Check that: the DNS A record of $DOMAIN points to this server, port 80 is reachable" >&2
    echo "from the internet (provider firewall too), and the email address is real." >&2
    echo "Then re-run this command." >&2
    exit 1
  fi
  certbot renew --dry-run
  echo "HTTPS ready: https://$DOMAIN (auto-renewal tested)"
else
  echo "HTTP ready: http://$DOMAIN"
fi
