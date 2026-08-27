#!/usr/bin/env bash
set -Eeuo pipefail

if [[ ${EUID} -ne 0 ]]; then
  echo "Ejecuta como root."
  exit 1
fi

systemctl disable --now hysteria-v1-auth.service 2>/dev/null || true
/usr/local/libexec/hysteria-v1-firewall stop 2>/dev/null || true
rm -f /etc/systemd/system/hysteria-v1-auth.service
rm -f /usr/local/libexec/hysteria-v1-firewall
rm -f /usr/local/bin/hysteria-v1
rm -f /usr/local/bin/hysteria-menu
rm -f /etc/pam.d/hysteria-auth
rm -rf /opt/hysteria-v1-auth
systemctl daemon-reload

echo "Hysteria v1 PAM eliminado. No se eliminaron usuarios Linux."
