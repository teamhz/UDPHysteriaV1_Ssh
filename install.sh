#!/usr/bin/env bash
set -Eeuo pipefail

REPO="teamhz/UDPHysteriaV1_Ssh"
BRANCH="main"
RAW_BASE="https://raw.githubusercontent.com/${REPO}/${BRANCH}"
HYSTERIA_VERSION="v1.3.5"
INSTALL_DIR="/opt/hysteria-v1-auth"
HYSTERIA_BIN="/usr/local/bin/hysteria-v1"
AUTH_BIN="${INSTALL_DIR}/authSSH"
SERVICE_FILE="/etc/systemd/system/hysteria-v1-auth.service"
FIREWALL_SCRIPT="/usr/local/libexec/hysteria-v1-firewall"
PAM_FILE="/etc/pam.d/hysteria-auth"
MENU_BIN="/usr/local/bin/hysteria-menu"
REAL_PORT="36712"
PORT_START="10000"
PORT_END="65000"

if [[ ${EUID} -ne 0 ]]; then
    echo "Ejecuta este instalador como root."
    exit 1
fi

if [[ ! -r /etc/os-release ]]; then
    echo "No se pudo detectar el sistema operativo."
    exit 1
fi

. /etc/os-release
if [[ "${ID:-}" != "ubuntu" ]]; then
    echo "Esta version esta preparada para Ubuntu 22.04/24.04."
    exit 1
fi

case "$(uname -m)" in
    x86_64|amd64) ARCH="amd64" ;;
    *)
        echo "Esta version soporta x86_64/amd64. Arquitectura detectada: $(uname -m)"
        exit 1
        ;;
esac

read -rp "Dominio o IP del VPS: " DOMAIN
if [[ -z "${DOMAIN}" ]]; then
    echo "El dominio/IP no puede estar vacio."
    exit 1
fi

read -rp "Puerto real [${REAL_PORT}]: " INPUT_PORT
REAL_PORT="${INPUT_PORT:-${REAL_PORT}}"
if ! [[ "${REAL_PORT}" =~ ^[0-9]+$ ]] || (( REAL_PORT < 1 || REAL_PORT > 65535 )); then
    echo "Puerto invalido."
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates curl openssl iptables \
    build-essential libpam0g-dev golang-go

install -d -m 0755 "${INSTALL_DIR}" /usr/local/libexec

DOWNLOAD_URL="https://github.com/apernet/hysteria/releases/download/${HYSTERIA_VERSION}/hysteria-linux-${ARCH}"
echo "Descargando Hysteria ${HYSTERIA_VERSION} desde el repositorio oficial..."
curl -fL --retry 3 --connect-timeout 15 "${DOWNLOAD_URL}" -o "${HYSTERIA_BIN}.tmp"
install -m 0755 "${HYSTERIA_BIN}.tmp" "${HYSTERIA_BIN}"
rm -f "${HYSTERIA_BIN}.tmp"

if ! "${HYSTERIA_BIN}" -v 2>&1 | grep -q "1.3.5"; then
    echo "El binario descargado no parece ser Hysteria v1.3.5."
    exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR=""
if [[ -f "${SCRIPT_DIR}/auth/main.go" && -f "${SCRIPT_DIR}/auth/go.mod" ]]; then
    AUTH_SRC_DIR="${SCRIPT_DIR}/auth"
else
    BUILD_DIR="$(mktemp -d)"
    trap '[[ -n "${BUILD_DIR:-}" ]] && rm -rf "${BUILD_DIR}"' EXIT
    mkdir -p "${BUILD_DIR}/auth"
    echo "Descargando fuente del autenticador PAM..."
    curl -fL --retry 3 "${RAW_BASE}/auth/main.go" -o "${BUILD_DIR}/auth/main.go"
    curl -fL --retry 3 "${RAW_BASE}/auth/go.mod" -o "${BUILD_DIR}/auth/go.mod"
    AUTH_SRC_DIR="${BUILD_DIR}/auth"
fi

echo "Compilando autenticador PAM propio..."
pushd "${AUTH_SRC_DIR}" >/dev/null
CGO_ENABLED=1 go mod tidy
CGO_ENABLED=1 go build -trimpath -ldflags="-s -w" -o "${AUTH_BIN}.tmp" .
popd >/dev/null
install -m 0755 "${AUTH_BIN}.tmp" "${AUTH_BIN}"
rm -f "${AUTH_BIN}.tmp"

cat > "${PAM_FILE}" <<'PAMEOF'
#%PAM-1.0
@include common-auth
@include common-account
PAMEOF
chmod 0644 "${PAM_FILE}"

OBFS="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16 || true)"
if [[ ${#OBFS} -lt 16 ]]; then
    OBFS="$(openssl rand -hex 8)"
fi

openssl genrsa -out "${INSTALL_DIR}/ca.key" 2048
openssl req -new -x509 -days 3650 \
    -key "${INSTALL_DIR}/ca.key" \
    -subj "/C=US/O=HysteriaV1/CN=HysteriaV1 Root CA" \
    -out "${INSTALL_DIR}/ca.crt"

openssl req -newkey rsa:2048 -nodes \
    -keyout "${INSTALL_DIR}/server.key" \
    -subj "/C=US/O=HysteriaV1/CN=${DOMAIN}" \
    -out "${INSTALL_DIR}/server.csr"

if [[ "${DOMAIN}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    SAN_ENTRY="IP:${DOMAIN}"
else
    SAN_ENTRY="DNS:${DOMAIN}"
fi

openssl x509 -req -days 3650 \
    -in "${INSTALL_DIR}/server.csr" \
    -CA "${INSTALL_DIR}/ca.crt" \
    -CAkey "${INSTALL_DIR}/ca.key" \
    -CAcreateserial \
    -extfile <(printf 'subjectAltName=%s\n' "${SAN_ENTRY}") \
    -out "${INSTALL_DIR}/server.crt"

chmod 0600 "${INSTALL_DIR}/ca.key" "${INSTALL_DIR}/server.key"
chmod 0644 "${INSTALL_DIR}/ca.crt" "${INSTALL_DIR}/server.crt"

cat > "${INSTALL_DIR}/config.json" <<JSONEOF
{
  "listen": ":${REAL_PORT}",
  "cert": "${INSTALL_DIR}/server.crt",
  "key": "${INSTALL_DIR}/server.key",
  "protocol": "udp",
  "up": "100 Mbps",
  "up_mbps": 100,
  "down": "100 Mbps",
  "down_mbps": 100,
  "disable_udp": false,
  "obfs": "${OBFS}",
  "auth": {
    "mode": "external",
    "config": {
      "cmd": "${AUTH_BIN}"
    }
  }
}
JSONEOF
chmod 0600 "${INSTALL_DIR}/config.json"

cat > "${FIREWALL_SCRIPT}" <<FWEOF
#!/usr/bin/env bash
set -euo pipefail
ACTION="\${1:-}"
RULE=(-t nat -p udp --dport ${PORT_START}:${PORT_END} -j REDIRECT --to-ports ${REAL_PORT})
case "\${ACTION}" in
  start)
    if ! iptables -w -t nat -C PREROUTING -p udp --dport ${PORT_START}:${PORT_END} -j REDIRECT --to-ports ${REAL_PORT} 2>/dev/null; then
      iptables -w -t nat -A PREROUTING "\${RULE[@]:2}"
    fi
    ;;
  stop)
    while iptables -w -t nat -C PREROUTING -p udp --dport ${PORT_START}:${PORT_END} -j REDIRECT --to-ports ${REAL_PORT} 2>/dev/null; do
      iptables -w -t nat -D PREROUTING -p udp --dport ${PORT_START}:${PORT_END} -j REDIRECT --to-ports ${REAL_PORT}
    done
    ;;
  *)
    echo "uso: \$0 start|stop" >&2
    exit 2
    ;;
esac
FWEOF
chmod 0755 "${FIREWALL_SCRIPT}"

cat > "${SERVICE_FILE}" <<SERVICEEOF
[Unit]
Description=Hysteria v1 with local PAM authentication
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
Group=root
WorkingDirectory=${INSTALL_DIR}
ExecStartPre=${FIREWALL_SCRIPT} start
ExecStart=${HYSTERIA_BIN} -config ${INSTALL_DIR}/config.json server
ExecStopPost=${FIREWALL_SCRIPT} stop
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
SERVICEEOF

cat > "${INSTALL_DIR}/menu.env" <<MENUEOF
REDIRECT_RANGE="${PORT_START}:${PORT_END}"
REAL_PORT="${REAL_PORT}"
MENUEOF

cat > "${INSTALL_DIR}/source.env" <<SOURCEEOF
REPO="${REPO}"
BRANCH="${BRANCH}"
SOURCEEOF

curl -fL --retry 3 "${RAW_BASE}/hysteria-menu.sh" -o "${MENU_BIN}.tmp"
install -m 0755 "${MENU_BIN}.tmp" "${MENU_BIN}"
rm -f "${MENU_BIN}.tmp"

systemctl daemon-reload
systemctl enable --now hysteria-v1-auth.service

cat > "${INSTALL_DIR}/data.txt" <<DATAEOF
Host: ${DOMAIN}
Puerto real UDP: ${REAL_PORT}
Rango UDP: ${PORT_START}-${PORT_END}
OBFS: ${OBFS}
Auth: usuario:contraseña de Linux/PAM
CA cliente: ${INSTALL_DIR}/ca.crt
Menu: hysteria-menu
DATAEOF
chmod 0600 "${INSTALL_DIR}/data.txt"

echo
echo "=============================================="
echo " Hysteria v1 + PAM instalado"
echo "=============================================="
cat "${INSTALL_DIR}/data.txt"
echo
echo "Estado:"
systemctl --no-pager --full status hysteria-v1-auth.service || true
echo
echo "IMPORTANTE: abre UDP ${PORT_START}:${PORT_END} en UFW/firewall del proveedor si esta bloqueado."
echo "El autenticador NO contiene fecha de expiracion, licencia ni consulta remota de autorizacion."
echo "PAM si respeta el estado/expiracion individual de cada usuario Linux."
echo
echo "Administrador: hysteria-menu"
