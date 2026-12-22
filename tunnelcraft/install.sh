#!/usr/bin/env bash
set -Eeuo pipefail

BASE_URL="https://mirrors.mgl.xyz/tunnelcraft"
SERVICE_NAME="tunnelcraft"
INSTALL_DIR="/usr/local/bin"
CONFIG_DIR="/etc/tunnelcraft"
DATA_DIR="/var/lib/tunnelcraft"
UNIT_FILE="/etc/systemd/system/tunnelcraft.service"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run this installer as root (for example: sudo bash install.sh)." >&2
  exit 1
fi

for command in curl sha256sum tar python3 systemctl wg; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "Missing required command: $command" >&2
    exit 1
  }
done

case "$(uname -m)" in
  x86_64|amd64) arch="amd64" ;;
  aarch64|arm64) arch="arm64" ;;
  *)
    echo "Unsupported architecture: $(uname -m). Supported: x86_64, aarch64." >&2
    exit 1
    ;;
esac

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

curl --fail --silent --show-error --location "$BASE_URL/latest.json" -o "$tmp/latest.json"
readarray -t metadata < <(python3 - "$tmp/latest.json" "$arch" <<'PY'
import json, re, sys
with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)
version = data.get("version", "")
base = data.get("base_url", "")
asset = data.get("assets", {}).get(sys.argv[2], "")
if not re.fullmatch(r"v[0-9A-Za-z.+-]+", version):
    raise SystemExit("Invalid version in mirror metadata")
if not base.startswith("https://mirrors.mgl.xyz/tunnelcraft/"):
    raise SystemExit("Unexpected binary base URL")
if asset != f"tunnelcraft_linux_{sys.argv[2]}.tar.gz":
    raise SystemExit("Unexpected binary asset name")
print(version)
print(base.rstrip("/"))
print(asset)
PY
)
version="${metadata[0]}"
version_url="${metadata[1]}"
archive="${metadata[2]}"

curl --fail --silent --show-error --location "$version_url/$archive" -o "$tmp/$archive"
curl --fail --silent --show-error --location "$version_url/$archive.sha256" -o "$tmp/$archive.sha256"
(cd "$tmp" && sha256sum --check "$archive.sha256")
tar -tzf "$tmp/$archive" | grep -qx 'tunnelcraft' || {
  echo "Unexpected archive contents." >&2
  exit 1
}
tar -xzf "$tmp/$archive" -C "$tmp"

install -d -o root -g root -m 0755 "$INSTALL_DIR" "$CONFIG_DIR" /etc/wireguard
install -d -o root -g root -m 0700 "$DATA_DIR"
install -m 0755 "$tmp/tunnelcraft" "$INSTALL_DIR/tunnelcraft"

if [[ ! -f "$CONFIG_DIR/tunnelcraft.env" ]]; then
  umask 077
  printf 'LISTEN_ADDR=:8080\nDATABASE_PATH=%s/tunnelcraft.db\nAPI_TOKEN=%s\nWG_INTERFACE=wg0\nWG_ENDPOINT=\nWG_DNS=1.1.1.1\nWG_ALLOWED_IPS=0.0.0.0/0, ::/0\n' \
    "$DATA_DIR" "$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')" > "$CONFIG_DIR/tunnelcraft.env"
fi
chown root:root "$CONFIG_DIR/tunnelcraft.env"
chmod 0600 "$CONFIG_DIR/tunnelcraft.env"
for setting in 'WG_INTERFACE=wg0' 'WG_ENDPOINT=' 'WG_DNS=1.1.1.1' 'WG_ALLOWED_IPS=0.0.0.0/0, ::/0'; do
  key="${setting%%=*}"
  if ! grep -q "^$key=" "$CONFIG_DIR/tunnelcraft.env"; then
    printf '%s\\n' "$setting" >> "$CONFIG_DIR/tunnelcraft.env"
  fi
done

cat > "$UNIT_FILE" <<'UNIT'
[Unit]
Description=TunnelCraft WireGuard Management Panel
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=/etc/tunnelcraft/tunnelcraft.env
ExecStart=/usr/local/bin/tunnelcraft
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
LockPersonality=true
RestrictSUIDSGID=true
RestrictRealtime=true
CapabilityBoundingSet=CAP_NET_ADMIN
AmbientCapabilities=CAP_NET_ADMIN
ReadWritePaths=/var/lib/tunnelcraft /etc/wireguard

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now "$SERVICE_NAME"
echo "TunnelCraft $version installed."
echo "Service: systemctl status tunnelcraft"
echo "Configuration: $CONFIG_DIR/tunnelcraft.env"
echo "Data: $DATA_DIR"
echo "The API token is stored in $CONFIG_DIR/tunnelcraft.env (root-readable only)."
