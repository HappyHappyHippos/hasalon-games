#!/bin/bash
# First-boot setup for the hasalon box. Run once by cloud-init; safe to re-run
# by hand (`sudo hasalon-bootstrap`) — every step checks before it acts, and a
# re-run is also how you pick up a changed public IP.
#
# Everything it does, in order: swap (small boxes only), firewall, Docker,
# per-environment secrets, Caddy, and the timer that keeps both branches
# deployed. Progress goes to /var/log/hasalon-bootstrap.log.
set -euxo pipefail
exec >>/var/log/hasalon-bootstrap.log 2>&1
export DEBIAN_FRONTEND=noninteractive

# --- swap ---------------------------------------------------------------------
# The client build (vite) wants more than the 1 GB the AMD micro shape has.
mem_kb=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
if [ "$mem_kb" -lt 4000000 ] && ! swapon --show | grep -q /swapfile; then
  fallocate -l 4G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q /swapfile /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# --- firewall -----------------------------------------------------------------
# Oracle's Ubuntu images ship iptables rules that REJECT everything but SSH,
# independently of the VCN security list. Both have to allow a port. Saved
# before Docker is installed, so Docker's own chains never get persisted.
for rule in "tcp 80" "tcp 443" "udp 443" "tcp 8443" "udp 8443"; do
  set -- $rule
  iptables -C INPUT -p "$1" --dport "$2" -j ACCEPT 2>/dev/null \
    || iptables -I INPUT 1 -p "$1" --dport "$2" -j ACCEPT
done
if command -v netfilter-persistent >/dev/null; then
  netfilter-persistent save
fi

# --- packages -----------------------------------------------------------------
# A fresh Ubuntu box runs unattended-upgrades at first boot and holds the dpkg
# lock while it does; wait for it rather than failing.
apt-get -o DPkg::Lock::Timeout=900 update -q
apt-get -o DPkg::Lock::Timeout=900 install -y -q docker.io docker-buildx git curl openssl
systemctl enable --now docker

# --- per-environment settings ---------------------------------------------------
# ADMIN_TOKEN unlocks /admin. Add CF_TURN_KEY_ID / CF_TURN_KEY_TOKEN here for
# voice relay, then `sudo docker rm -f hasalon-main && sudo hasalon-deploy`.
mkdir -p /etc/hasalon /var/lib/hasalon
for env in main dev; do
  if [ ! -f "/etc/hasalon/$env.env" ]; then
    printf 'NODE_ENV=production\nADMIN_TOKEN=%s\n' "$(openssl rand -hex 16)" > "/etc/hasalon/$env.env"
    chmod 600 "/etc/hasalon/$env.env"
  fi
done

# --- Caddy ----------------------------------------------------------------------
# Instance metadata only knows the private address, so ask the outside world.
ip=$(curl -fsS --retry 10 --retry-delay 3 https://checkip.amazonaws.com | tr -d '[:space:]')
dashed=$(echo "$ip" | tr . -)
cat > /etc/hasalon/caddy.env.new <<EOF
PUBLIC_IP=$ip
PROD_HOST=$dashed.sslip.io
DEV_HOST=dev.$dashed.sslip.io
EOF
if ! cmp -s /etc/hasalon/caddy.env.new /etc/hasalon/caddy.env; then
  mv /etc/hasalon/caddy.env.new /etc/hasalon/caddy.env
  docker rm -f caddy 2>/dev/null || true
else
  rm /etc/hasalon/caddy.env.new
fi
# Host networking so Caddy reaches the apps on 127.0.0.1 and sees real client
# addresses. caddy_data holds the certificates; losing it means re-requesting
# from Let's Encrypt, which is rate-limited.
if ! docker inspect caddy >/dev/null 2>&1; then
  docker run -d --name caddy --restart unless-stopped --network host \
    --env-file /etc/hasalon/caddy.env \
    -v /etc/hasalon/Caddyfile:/etc/caddy/Caddyfile:ro \
    -v caddy_data:/data -v caddy_config:/config \
    caddy:2.11
fi

# --- deploy timer -----------------------------------------------------------------
cat > /etc/systemd/system/hasalon-deploy.service <<'EOF'
[Unit]
Description=Build and restart hasalon environments whose branch moved
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
Environment=HOME=/root
ExecStart=/usr/local/bin/hasalon-deploy
EOF

cat > /etc/systemd/system/hasalon-deploy.timer <<'EOF'
[Unit]
Description=Check GitHub for new hasalon commits every minute

[Timer]
OnBootSec=20s
OnUnitInactiveSec=60s

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now hasalon-deploy.timer
# OnUnitInactiveSec only counts from a previous run, so start the first one.
systemctl start --no-block hasalon-deploy.service
echo "bootstrap done: https://$dashed.sslip.io (dev: https://dev.$dashed.sslip.io)"
