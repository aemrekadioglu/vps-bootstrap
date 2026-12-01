# vps-bootstrap

Scripts to take a fresh Ubuntu 22.04/24.04 VPS to a secure, production-ready host and put
apps online behind Nginx with free, auto-renewing HTTPS.

| Script | What it does |
|---|---|
| `harden.sh` | sudo user with your SSH key, key-only SSH, no root login, ufw firewall, fail2ban, automatic security updates, swap on small servers, Docker + Compose |
| `add-site.sh` | Nginx reverse proxy (or static site) for a domain, Let's Encrypt certificate with HTTP→HTTPS redirect, renewal dry-run |
| `backup.sh` | PostgreSQL dump + Docker volumes + app folder, with retention |
| `templates/github-deploy.yml` | GitHub Actions workflow: deploy on every push to `main` over SSH |
| `templates/uptime-kuma.yml` | Self-hosted uptime monitoring dashboard |

## 1. Secure the server

```bash
git clone https://github.com/aemrekadioglu/vps-bootstrap.git && cd vps-bootstrap
sudo ./harden.sh --user deploy --pubkey "ssh-ed25519 AAAA... you@laptop" --timezone Europe/Istanbul
```

Before closing the current session, open a **new** terminal and check that
`ssh deploy@<server>` works. Password login is only disabled when the user has an SSH key.

## 2. Run the app and put it online

```bash
# the app listens on 127.0.0.1:3000 (e.g. ports: ["127.0.0.1:3000:3000"] in docker-compose.yml)
sudo ./add-site.sh --domain app.example.com --port 3000 --email admin@example.com

# or serve a static build
sudo ./add-site.sh --domain example.com --static /var/www/example --email admin@example.com
```

The domain's DNS A record must point to the server before the certificate can be issued.
Use `--no-ssl` to set up Nginx first and add the certificate later.

## 3. Backups

```bash
sudo ./backup.sh --app-dir /opt/myapp --pg-service db --pg-user app --pg-db app --keep 7
echo "0 3 * * * root /opt/vps-bootstrap/backup.sh --app-dir /opt/myapp" | sudo tee /etc/cron.d/myapp-backup
```

Backups include the app's `.env`, so keep the backup folder private and copy it off the server
regularly.

## 4. Auto-deploy from GitHub

Copy `templates/github-deploy.yml` to `.github/workflows/deploy.yml` in the app repository and
set the `DEPLOY_HOST`, `DEPLOY_USER`, `DEPLOY_SSH_KEY` and `DEPLOY_PATH` secrets.

## Tested

Tested on a fresh Ubuntu 24.04 host with systemd:

- `harden.sh`: deploy user with sudo, key-only SSH (root and password logins refused), ufw,
  fail2ban, automatic updates, Docker from the official repository usable by the deploy user;
  safe to re-run.
- `add-site.sh`: live Nginx reverse proxy with forwarding headers; a failed certificate request
  leaves the site running over HTTP and explains what to check.
- `backup.sh`: PostgreSQL dump, Docker volumes and app files with a Compose app.

Issuing a real Let's Encrypt certificate needs a public domain and server, so the first live
run is on the client's VPS.
