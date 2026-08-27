#!/usr/bin/env bash
set -u

SERVICE="hysteria-v1-auth"
CONFIG="/opt/hysteria-v1-auth/config.json"
ENVFILE="/opt/hysteria-v1-auth/menu.env"
SOURCE_ENV="/opt/hysteria-v1-auth/source.env"
FIREWALL_HELPER="/usr/local/libexec/hysteria-v1-firewall"
REPO="teamhz/UDPHysteriaV1_Ssh"
BRANCH="main"

REDIRECT_RANGE="10000:65000"
REAL_PORT="36712"

[ -f "$ENVFILE" ] && source "$ENVFILE"
[ -f "$SOURCE_ENV" ] && source "$SOURCE_ENV"
RAW_BASE="https://raw.githubusercontent.com/${REPO}/${BRANCH}"

R="\e[1;31m"
G="\e[1;32m"
Y="\e[1;33m"
C="\e[1;36m"
W="\e[1;37m"
N="\e[0m"

pause_menu() {
  echo
  read -rp "Enter para continuar..."
}

require_root() {
  if [ "$(id -u)" -ne 0 ]; then
    echo "Este menu debe ejecutarse como root."
    exit 1
  fi
}

check_install() {
  if [ ! -f "$CONFIG" ]; then
    echo -e "${R}No se encontro:${N} $CONFIG"
    echo "Primero instala Hysteria v1 PAM."
    exit 1
  fi
}

get_obfs() {
  grep -oP '"obfs"\s*:\s*"\K[^"]+' "$CONFIG" 2>/dev/null || true
}

get_port() {
  grep -oP '"listen"\s*:\s*":\K[0-9]+' "$CONFIG" 2>/dev/null || true
}

service_status() {
  if systemctl is-active --quiet "$SERVICE"; then
    echo -e "${G}[ON]${N}"
  else
    echo -e "${R}[OFF]${N}"
  fi
}

header() {
  clear
  local OBFS PORT STATUS
  OBFS="$(get_obfs)"
  PORT="$(get_port)"
  STATUS="$(service_status)"

  [ -n "$PORT" ] && REAL_PORT="$PORT"

  echo -e "${R}============================================================${N}"
  echo -e "                  ${Y}ADMINISTRADOR UDP-HYSTERIA${N}"
  echo -e "${R}============================================================${N}"
  echo
  echo -e "${W}VERSION:${N} ${C}HYSTERIA V1${N}"
  echo -e "${W}PORT:${N} ${G}${REAL_PORT}${N}"
  echo -e "${W}REDIRECT:${N} ${C}${REDIRECT_RANGE} > ${REAL_PORT}${N}"
  echo -e "${W}OBFS:${N} ${G}${OBFS:-N/D}${N}"
  echo -e "${W}ESTADO:${N} ${STATUS}"
  echo
  echo -e "${R}------------------------------------------------------------${N}"
  echo -e "${W}[1]${N} Reconfigurar UDP-HYSTERIA"
  echo -e "${W}[2]${N} Modificar OBFS"
  echo
  echo -e "${W}[3]${N} Estado del servicio"
  echo -e "${W}[4]${N} Reiniciar servicio"
  echo -e "${W}[5]${N} Iniciar/Parar servicio"
  echo
  echo -e "${W}[6]${N} Log UDP-HYSTERIA"
  echo -e "${W}[7]${N} Log UDP-HYSTERIA en tiempo real"
  echo
  echo -e "${W}[8]${N} Reinstalar"
  echo -e "${W}[9]${N} Desinstalar"
  echo -e "${W}[0]${N} Salir"
  echo -e "${R}============================================================${N}"
  echo
}

remove_specific_rule() {
  local range="$1" port="$2"
  while iptables -w -t nat -C PREROUTING -p udp --dport "$range" -j REDIRECT --to-ports "$port" 2>/dev/null; do
    iptables -w -t nat -D PREROUTING -p udp --dport "$range" -j REDIRECT --to-ports "$port"
  done
}

write_firewall_helper() {
  mkdir -p "$(dirname "$FIREWALL_HELPER")"

  cat > "$FIREWALL_HELPER" <<FWEOF
#!/usr/bin/env bash
set -euo pipefail
ACTION="\${1:-}"
RANGE="$REDIRECT_RANGE"
PORT="$REAL_PORT"

apply_rules() {
  iptables -w -t nat -C PREROUTING -p udp --dport "\$RANGE" -j REDIRECT --to-ports "\$PORT" 2>/dev/null || \
  iptables -w -t nat -A PREROUTING -p udp --dport "\$RANGE" -j REDIRECT --to-ports "\$PORT"
}

remove_rules() {
  while iptables -w -t nat -C PREROUTING -p udp --dport "\$RANGE" -j REDIRECT --to-ports "\$PORT" 2>/dev/null; do
    iptables -w -t nat -D PREROUTING -p udp --dport "\$RANGE" -j REDIRECT --to-ports "\$PORT"
  done
}

case "\$ACTION" in
  start) apply_rules ;;
  stop) remove_rules ;;
  restart) remove_rules; apply_rules ;;
  *) echo "Uso: \$0 {start|stop|restart}"; exit 1 ;;
esac
FWEOF

  chmod +x "$FIREWALL_HELPER"
}

reconfigure_hysteria() {
  local CURRENT_PORT NEW_PORT NEW_RANGE OLD_PORT OLD_RANGE
  CURRENT_PORT="$(get_port)"
  [ -n "$CURRENT_PORT" ] && REAL_PORT="$CURRENT_PORT"
  OLD_PORT="$REAL_PORT"
  OLD_RANGE="$REDIRECT_RANGE"

  echo -e "${Y}Reconfigurar UDP-Hysteria${N}"
  read -rp "Nuevo puerto real [${REAL_PORT}]: " NEW_PORT
  read -rp "Nuevo rango redirect [${REDIRECT_RANGE}]: " NEW_RANGE

  NEW_PORT="${NEW_PORT:-$REAL_PORT}"
  NEW_RANGE="${NEW_RANGE:-$REDIRECT_RANGE}"

  if [[ ! "$NEW_PORT" =~ ^[0-9]+$ ]] || [ "$NEW_PORT" -lt 1 ] || [ "$NEW_PORT" -gt 65535 ]; then
    echo "Puerto invalido."
    pause_menu
    return
  fi

  if [[ ! "$NEW_RANGE" =~ ^[0-9]+:[0-9]+$ ]]; then
    echo "Rango invalido. Usa formato 10000:65000"
    pause_menu
    return
  fi

  remove_specific_rule "$OLD_RANGE" "$OLD_PORT"

  REAL_PORT="$NEW_PORT"
  REDIRECT_RANGE="$NEW_RANGE"

  sed -i -E 's/"listen"[[:space:]]*:[[:space:]]*":[0-9]+"/"listen": ":'"$REAL_PORT"'"/' "$CONFIG"

  cat > "$ENVFILE" <<MENUEOF
REDIRECT_RANGE="$REDIRECT_RANGE"
REAL_PORT="$REAL_PORT"
MENUEOF

  write_firewall_helper
  "$FIREWALL_HELPER" start || true
  systemctl restart "$SERVICE"

  echo "Reconfiguracion aplicada."
  pause_menu
}

change_obfs() {
  local CURRENT NEW_OBFS
  CURRENT="$(get_obfs)"
  echo -e "OBFS actual: ${G}${CURRENT:-N/D}${N}"
  read -rp "Nuevo OBFS: " NEW_OBFS

  if [ -z "$NEW_OBFS" ]; then
    echo "Cancelado."
    pause_menu
    return
  fi

  sed -i -E 's/"obfs"[[:space:]]*:[[:space:]]*"[^"]+"/"obfs": "'"$NEW_OBFS"'"/' "$CONFIG"
  systemctl restart "$SERVICE"

  echo "OBFS actualizado y servicio reiniciado."
  pause_menu
}

show_status() {
  systemctl status "$SERVICE" --no-pager
  pause_menu
}

restart_service() {
  systemctl restart "$SERVICE"
  echo "Servicio reiniciado."
  pause_menu
}

toggle_service() {
  if systemctl is-active --quiet "$SERVICE"; then
    systemctl stop "$SERVICE"
    echo "Servicio detenido."
  else
    systemctl start "$SERVICE"
    echo "Servicio iniciado."
  fi
  pause_menu
}

show_log() {
  journalctl -u "$SERVICE" -n 100 --no-pager
  pause_menu
}

show_log_live() {
  echo "Ctrl+C para salir del log."
  journalctl -u "$SERVICE" -f
}

reinstall_service() {
  echo "Descargando instalador actualizado desde GitHub..."
  local tmp
  tmp="$(mktemp)"
  if curl -fL --retry 3 "${RAW_BASE}/install.sh" -o "$tmp"; then
    chmod +x "$tmp"
    bash "$tmp"
  else
    echo "No se pudo descargar install.sh."
  fi
  rm -f "$tmp"
  pause_menu
}

uninstall_service() {
  local ans tmp
  read -rp "¿Seguro que deseas desinstalar? [s/N]: " ans
  case "$ans" in
    s|S|y|Y)
      tmp="$(mktemp)"
      if curl -fL --retry 3 "${RAW_BASE}/uninstall.sh" -o "$tmp"; then
        chmod +x "$tmp"
        bash "$tmp"
        rm -f "$tmp"
        exit 0
      else
        echo "No se pudo descargar uninstall.sh."
        rm -f "$tmp"
      fi
      ;;
    *)
      echo "Cancelado."
      ;;
  esac
  pause_menu
}

require_root
check_install

while true; do
  header
  read -rp "Ingresa una opcion: " opt
  case "$opt" in
    1) reconfigure_hysteria ;;
    2) change_obfs ;;
    3) show_status ;;
    4) restart_service ;;
    5) toggle_service ;;
    6) show_log ;;
    7) show_log_live ;;
    8) reinstall_service ;;
    9) uninstall_service ;;
    0) exit 0 ;;
    *) echo "Opcion invalida"; pause_menu ;;
  esac
done
