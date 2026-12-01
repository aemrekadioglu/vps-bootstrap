#!/usr/bin/env bash
# Secure baseline for a fresh Ubuntu 22.04/24.04 VPS.
#
#   sudo ./harden.sh --user deploy --pubkey "ssh-ed25519 AAAA... you@laptop" --timezone Europe/Istanbul
#
# - creates a sudo user with your SSH key
# - SSH: key-only login, no root login (only after the new user's key is in place)
# - firewall (ufw): SSH, HTTP, HTTPS
# - fail2ban for SSH, automatic security updates, swap on small servers
# - Docker Engine + Compose plugin (official repository)
set -euo pipefail

NEW_USER="deploy" PUBKEY="" TZ_NAME="UTC" SSH_PORT="22" SKIP_DOCKER=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user)      NEW_USER="$2"; shift 2 ;;
    --pubkey)    PUBKEY="$2"; shift 2 ;;
    --timezone)  TZ_NAME="$2"; shift 2 ;;
    --ssh-port)  SSH_PORT="$2"; shift 2 ;;
    --no-docker) SKIP_DOCKER=1; shift ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

[[ $EUID -eq 0 ]] || { echo "run as root (sudo)" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive

step() { echo; echo "==> $*"; }

step "Updating packages"
apt-get update -q
apt-get upgrade -yq
apt-get install -yq ca-certificates curl gnupg ufw fail2ban unattended-upgrades

step "Timezone: $TZ_NAME"
timedatectl set-timezone "$TZ_NAME" 2>/dev/null || ln -sf "/usr/share/zoneinfo/$TZ_NAME" /etc/localtime

step "User: $NEW_USER"
if ! id "$NEW_USER" >/dev/null 2>&1; then
  adduser --disabled-password --gecos "" "$NEW_USER"
fi
usermod -aG sudo "$NEW_USER"
echo "$NEW_USER ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/90-$NEW_USER"
chmod 440 "/etc/sudoers.d/90-$NEW_USER"

HOME_DIR="$(getent passwd "$NEW_USER" | cut -d: -f6)"
install -d -m 700 -o "$NEW_USER" -g "$NEW_USER" "$HOME_DIR/.ssh"
AUTH="$HOME_DIR/.ssh/authorized_keys"
touch "$AUTH"
if [[ -n "$PUBKEY" ]] && ! grep -qF "$PUBKEY" "$AUTH"; then
  echo "$PUBKEY" >> "$AUTH"
fi
# Fall back to root's keys so the provider's key keeps working for the new user.
if [[ ! -s "$AUTH" && -s /root/.ssh/authorized_keys ]]; then
  cat /root/.ssh/authorized_keys >> "$AUTH"
fi
chown "$NEW_USER:$NEW_USER" "$AUTH"
chmod 600 "$AUTH"

step "SSH hardening"
if [[ -s "$AUTH" ]]; then
  cat > /etc/ssh/sshd_config.d/99-hardening.conf <<EOF
Port $SSH_PORT
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
MaxAuthTries 3
X11Forwarding no
EOF
  sshd -t
  systemctl reload ssh 2>/dev/null || systemctl reload sshd
  echo "    key-only login enabled. Test 'ssh -p $SSH_PORT $NEW_USER@<server>' in a NEW terminal before closing this one."
else
  echo "    WARNING: no SSH key for $NEW_USER. Password login left enabled so you are not locked out."
  echo "    Re-run with --pubkey \"<your public key>\" to finish hardening."
fi

step "Firewall"
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw allow "$SSH_PORT/tcp" >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null
ufw status | sed 's/^/    /'

step "fail2ban (SSH)"
cat > /etc/fail2ban/jail.d/sshd.local <<EOF
[sshd]
enabled = true
port = $SSH_PORT
maxretry = 5
findtime = 10m
bantime = 1h
EOF
systemctl enable --now fail2ban >/dev/null
systemctl restart fail2ban

step "Automatic security updates"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

step "Swap"
MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
if [[ $MEM_MB -lt 4096 ]] && ! swapon --show | grep -q .; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile
  grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  echo "    2G swap added (RAM: ${MEM_MB} MB)"
else
  echo "    skipped (RAM: ${MEM_MB} MB or swap already present)"
fi

if [[ $SKIP_DOCKER -eq 0 ]]; then
  step "Docker"
  # Check for the engine service, not just a docker CLI (which may be a leftover or a shim).
  if ! systemctl list-unit-files docker.service --no-legend 2>/dev/null | grep -q docker.service; then
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    . /etc/os-release
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" \
      > /etc/apt/sources.list.d/docker.list
    apt-get update -q
    apt-get install -yq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
  getent group docker >/dev/null || groupadd docker
  usermod -aG docker "$NEW_USER"
  systemctl enable --now docker >/dev/null 2>&1 || true
  docker --version | sed 's/^/    /'
fi

echo
echo "Done. Log in as $NEW_USER (port $SSH_PORT) from a new terminal before closing this session."
