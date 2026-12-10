#!/usr/bin/env bash
# =============================================================================
#  mbm-status – Client einrichten (Made by Moritz)
#
#    sudo bash install-client-server.sh     ganzen Server überwachen (Uptime, CPU, RAM, Platte)
#    sudo bash install-client-service.sh    zusätzlich einen systemd-Dienst überwachen
#
#  Fragt nur nach der Adresse des Status-Panels (IP oder Domain) – und beim Dienst nach dessen Namen.
#  Danach meldet sich der Server alle 30 Sekunden mit Hostname und eigenem Schlüssel beim Panel.
#  IP-Wechsel, Neustarts, neu gestartete Dienste: nichts zu tun, alles richtet sich selbst wieder ein.
#
#  Optionen (alle optional):
#    --panel ADRESSE      Adresse ohne Rückfrage (IP, IP:Port, Domain oder http(s)://…)
#    --dienst NAME        Dienst ohne Rückfrage (mehrfach möglich), z. B. --dienst moritzsoft-website
#    --update             nichts fragen, Einstellungen behalten, nur Agent und Skripte erneuern
#    --ohne-auto-update   kein wöchentliches Auto-Update (Standard: an)
#    --ja                 keine Rückfragen (für Automatisierung)
#
#  Was passiert:
#    1. Agent (mbm-status-agent, eine Datei, ca. 2 MB, braucht ca. 3 MB RAM) nach /usr/local/bin –
#       aus bin/ neben diesem Skript oder aus github.com/MadeByMoritz/mbm-status-public –
#       nur wenn die Signatur von SHA256SUMS (Ed25519-Release-Schlüssel) und die SHA-256-Summe stimmen
#    2. Systembenutzer „mbm-status-agent“ (falls systemctl für ihn funktioniert, sonst root ohne Rechte)
#    3. /etc/mbm-status-agent/agent.conf mit Panel-Adresse und Diensten
#    4. systemd-Dienst „mbm-status-agent“ (gehärtet, startet bei jedem Boot, startet sich bei Fehlern neu)
#    5. Befehle: mbm-status-agent-dienste, mbm-status-agent-update; wöchentliches Auto-Update (nur signiert)
#    6. Test: erste Meldung muss vom Panel angenommen werden
# =============================================================================
# shellcheck disable=SC1111  # deutsche Anführungszeichen sind gewollt
set -Eeuo pipefail

MODE="service"
REPO_RAW="${MBM_STATUS_RAW:-https://raw.githubusercontent.com/MadeByMoritz/mbm-status-public/main}"
AGENT_PORT=8471
ETC=/etc/mbm-status-agent
CONF=$ETC/agent.conf
BIN=/usr/local/bin/mbm-status-agent
OPT=/opt/mbm-status-agent
UNIT=/etc/systemd/system/mbm-status-agent.service
USER_NAME=mbm-status-agent

if [[ -t 1 ]]; then B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; N=$'\033[0m'; else B=; G=; Y=; R=; N=; fi
log()  { echo "${B}==>${N} $*"; }
ok()   { echo "  ${G}✔${N} $*"; }
warn() { echo "  ${Y}!${N} $*"; }
die()  { echo "  ${R}✘ $*${N}" >&2; exit 1; }
trap 'die "Abbruch in Zeile $LINENO (siehe Ausgabe oben)."' ERR

PANEL_ARG=""; SERVICES_ARG=(); UPDATE=0; YES=0; QUELLE=""; AUTO_ARG=""

# Öffentlicher Release-Schlüssel (Ed25519). Der private Teil liegt nur bei Moritz.
RELEASE_PUB='-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEA9ZQpoxBAvlMZXqmLNHqwJQW3i1tnd5SWTYmtvPdb9cw=
-----END PUBLIC KEY-----'

while (($#)); do
  case "$1" in
    --panel) PANEL_ARG="${2:?--panel braucht eine Adresse}"; shift 2 ;;
    --dienst|--service) SERVICES_ARG+=("${2:?--dienst braucht einen Namen}"); shift 2 ;;
    --server) MODE=server; shift ;;
    --update) UPDATE=1; YES=1; shift ;;
    --quelle) QUELLE="${2:?--quelle braucht einen Ordner}"; shift 2 ;;
    --ohne-auto-update) AUTO_ARG=0; shift ;;
    --mit-auto-update) AUTO_ARG=1; shift ;;
    --ja|--yes|-y) YES=1; shift ;;
    -h|--help) sed -n 3,26p "$0" 2>/dev/null || true; exit 0 ;;
    *) die "Unbekannte Option: $1" ;;
  esac
done
((${#SERVICES_ARG[@]})) && MODE=service

if [[ $EUID -ne 0 ]]; then
  if [[ -f "${BASH_SOURCE[0]:-}" ]]; then exec sudo -E bash "${BASH_SOURCE[0]}" "$@"; fi
  die "Bitte mit sudo starten: curl … | sudo bash"
fi
command -v systemctl >/dev/null || die "systemd wird benötigt."
command -v curl >/dev/null || { command -v apt-get >/dev/null && apt-get install -y -qq curl ca-certificates >/dev/null; } || die "curl fehlt."

# Eingaben auch bei „curl … | sudo bash“ vom Terminal lesen
TTY=/dev/tty
can_ask() { [[ $YES == 0 ]] && { [[ -t 0 ]] || { [[ -r $TTY ]] && (: <"$TTY") 2>/dev/null; }; }; }
ask() { local p="$1" v=""; if [[ -t 0 ]]; then read -rp "$p" v; else read -rp "$p" v <"$TTY"; fi; printf '%s' "$v"; }

SRC=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; fi

conf_get() { [[ -f $CONF ]] && sed -n "s/^$1=//p" "$CONF" | tail -1 | tr -d '"'"'" || true; }

# --- Panel-Adresse -----------------------------------------------------------------------------
# IP → http://IP:8471 (eigener Anschluss für Clients) · Domain → https://domain, sonst http://domain:8471
panel_urls() {
  local a="${1,,}"
  a="${a#"${a%%[![:space:]]*}"}"; a="${a%"${a##*[![:space:]]}"}"; a="${a%/}"
  if [[ "$a" =~ ^https?:// ]]; then echo "$a"; return; fi
  if [[ "$a" =~ ^\[[0-9a-f:]+\](:[0-9]+)?$ ]]; then [[ "$a" == *"]:"* ]] && echo "http://$a" || echo "http://$a:$AGENT_PORT"; return; fi
  if [[ "$a" =~ ^[0-9a-f]*:[0-9a-f:]+$ ]]; then echo "http://[$a]:$AGENT_PORT"; return; fi
  if [[ "$a" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then echo "http://$a:$AGENT_PORT"; return; fi
  if [[ "$a" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}:[0-9]{2,5}$ ]]; then echo "http://$a"; return; fi
  if [[ "$a" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}$ ]]; then echo "https://$a http://$a:$AGENT_PORT"; return; fi
  if [[ "$a" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(\.[a-z]{2,})?:[0-9]{2,5}$ ]]; then echo "http://$a"; return; fi
  return 1
}

PANEL="$(conf_get PANEL)"
if [[ -n "$PANEL_ARG" ]]; then
  PANEL="$(panel_urls "$PANEL_ARG")" || die "Das ist keine gültige Adresse: $PANEL_ARG"
elif [[ -z "$PANEL" ]]; then
  can_ask || die "Keine Panel-Adresse – mit --panel ADRESSE angeben."
  echo
  echo "  ${B}Adresse des Status-Panels${N}"
  echo "  IP-Adresse des Servers mit dem Panel (z. B. 203.0.113.10) oder Domain (z. B. status.madebymoritz.de)."
  echo "  Die Domain überlebt einen IP-Wechsel des Panels."
  while :; do
    a="$(ask "  Adresse: ")"
    PANEL="$(panel_urls "$a")" && break
    echo "  Das sieht nicht nach einer IP oder Domain aus – bitte noch einmal."
  done
elif [[ $UPDATE == 0 && -t 0 ]] && can_ask && [[ ${#SERVICES_ARG[@]} == 0 && $MODE == server ]]; then
  echo "  Panel bisher: $PANEL"
  a="$(ask "  Neue Adresse (leer = so lassen): ")"
  [[ -n "$a" ]] && { PANEL="$(panel_urls "$a")" || die "Das ist keine gültige Adresse: $a"; }
fi

# --- Dienste ----------------------------------------------------------------------------------------
read -r -a SERVICES <<<"$(conf_get SERVICES)"
norm_unit() { local u="$1"; u="${u// /}"; [[ "$u" =~ \.(service|socket|timer|target|mount|path)$ ]] || u="$u.service"; echo "$u"; }
valid_unit() { [[ "$1" =~ ^[A-Za-z0-9@._:\\-]{1,200}\.(service|socket|timer|target|mount|path)$ ]]; }
add_service() {
  local u; u="$(norm_unit "$1")"
  valid_unit "$u" || { warn "Ungültiger Dienstname: $1"; return 1; }
  local load; load="$(systemctl show -p LoadState --value -- "$u" 2>/dev/null || true)"
  if [[ "$load" != "loaded" ]]; then
    warn "$u gibt es auf diesem Server (noch) nicht – er wird trotzdem überwacht und als „nicht gefunden“ gemeldet."
  fi
  for x in "${SERVICES[@]}"; do [[ "$x" == "$u" ]] && { ok "$u wird schon überwacht"; return 0; }; done
  SERVICES+=("$u"); ok "Dienst $u hinzugefügt"
}
if [[ $MODE == service && $UPDATE == 0 ]]; then
  if ((${#SERVICES_ARG[@]})); then
    for s in "${SERVICES_ARG[@]}"; do add_service "$s" || true; done
  else
    can_ask || die "Kein Dienst angegeben – mit --dienst NAME angeben."
    echo
    echo "  ${B}Welcher systemd-Dienst soll überwacht werden?${N}"
    echo "  Name wie bei „systemctl status NAME“, z. B. moritzsoft-website. Mehrere mit Leerzeichen."
    mapfile -t cand < <(systemctl list-units --type=service --state=running --no-legend --plain 2>/dev/null | awk '{print $1}' \
      | grep -vE '^(systemd-|dbus|getty@|serial-getty|user@|cron|rsyslog|polkit|ssh|unattended|networkd|ModemManager|multipathd|snapd|udisks|packagekit|accounts-daemon|irqbalance|qemu-guest|chrony|ntp|containerd|mbm-status)' | head -15 || true)
    ((${#cand[@]})) && echo "  Laufende Dienste hier: ${cand[*]//.service/}"
    while :; do
      a="$(ask "  Dienst: ")"
      [[ -n "$a" ]] || continue
      okc=0; for s in $a; do add_service "$s" && okc=1; done
      [[ $okc == 1 ]] && break
    done
  fi
fi

echo
echo "  ${B}mbm-status-agent${N} → $PANEL"
echo "  Hostname: $(cat /proc/sys/kernel/hostname) · überwacht: Server${SERVICES:+ + ${SERVICES[*]}}"
echo

# --- 1. Agent ------------------------------------------------------------------------------------------
log "Agent"
case "$(uname -m)" in
  x86_64|amd64) ARCH=x86_64 ;;
  aarch64|arm64) ARCH=aarch64 ;;
  *) die "Diese Architektur wird nicht unterstützt: $(uname -m) (nur x86_64 und aarch64)" ;;
esac
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
FILES=(install-client-server.sh install-client-service.sh update.sh uninstall.sh)
fetch() { curl -fsSL --proto '=https' --tlsv1.2 --retry 3 --retry-delay 2 -o "$2" "$REPO_RAW/$1"; }
if [[ -z "$QUELLE" && -n "$SRC" && -f "$SRC/bin/mbm-status-agent-$ARCH" && -f "$SRC/SHA256SUMS" ]]; then QUELLE="$SRC"; fi
mkdir -p "$TMP/bin"
if [[ -n "$QUELLE" ]]; then
  cp "$QUELLE/SHA256SUMS" "$QUELLE/SHA256SUMS.sig" "$TMP/" 2>/dev/null || die "SHA256SUMS(.sig) fehlt in $QUELLE"
  cp "$QUELLE/bin/mbm-status-agent-$ARCH" "$TMP/bin/"
  for f in "${FILES[@]}"; do [[ -f "$QUELLE/$f" ]] && cp "$QUELLE/$f" "$TMP/"; done
  ok "aus $QUELLE"
else
  fetch SHA256SUMS "$TMP/SHA256SUMS" && fetch SHA256SUMS.sig "$TMP/SHA256SUMS.sig" || die "Prüfsummen nicht ladbar ($REPO_RAW)"
  fetch "bin/mbm-status-agent-$ARCH" "$TMP/bin/mbm-status-agent-$ARCH" || die "Download fehlgeschlagen ($REPO_RAW)"
  for f in "${FILES[@]}"; do fetch "$f" "$TMP/$f" || warn "$f nicht ladbar"; done
  ok "von github.com/MadeByMoritz/mbm-status-public"
fi
# 1. Signatur von SHA256SUMS mit dem Release-Schlüssel prüfen (openssl, sonst der schon installierte Agent)
SIGOK=0
if command -v openssl >/dev/null; then
  printf '%s\n' "$RELEASE_PUB" > "$TMP/release.pub"
  base64 -d "$TMP/SHA256SUMS.sig" > "$TMP/sig.bin" 2>/dev/null \
    && openssl pkeyutl -verify -pubin -inkey "$TMP/release.pub" -rawin -in "$TMP/SHA256SUMS" -sigfile "$TMP/sig.bin" >/dev/null 2>&1 && SIGOK=1
  [[ $SIGOK == 1 ]] || die "Signatur von SHA256SUMS ist ungültig – nichts installiert."
elif [[ -x "$BIN" ]] && "$BIN" verify "$TMP/SHA256SUMS" "$TMP/SHA256SUMS.sig" >/dev/null 2>&1; then
  SIGOK=1
elif [[ -x "$BIN" ]]; then
  die "Signatur von SHA256SUMS ist ungültig – nichts installiert."
else
  warn "openssl fehlt – Signatur nicht prüfbar, nur SHA-256 (apt install openssl für volle Prüfung)"
fi
# 2. SHA-256 jeder Datei
(cd "$TMP" && grep -E " (bin/mbm-status-agent-$ARCH|install-client-server.sh|install-client-service.sh|update.sh|uninstall.sh)\$" SHA256SUMS | sha256sum -c --quiet --ignore-missing -) \
  || die "Prüfsumme stimmt nicht – nichts installiert."
grep -q " bin/mbm-status-agent-$ARCH\$" "$TMP/SHA256SUMS" || die "Agent für $ARCH fehlt in SHA256SUMS."
install -m 0755 "$TMP/bin/mbm-status-agent-$ARCH" "$BIN.new" && mv -f "$BIN.new" "$BIN"
ok "$("$BIN" version) → $BIN ($([[ $SIGOK == 1 ]] && echo "Signatur und SHA-256 geprüft" || echo "SHA-256 geprüft"))"
install -d -m 0755 "$OPT"
for f in "${FILES[@]}"; do [[ -f "$TMP/$f" ]] && install -m 0755 "$TMP/$f" "$OPT/$f"; done
install -m 0644 "$TMP/SHA256SUMS" "$OPT/SHA256SUMS"   # zeigt, welche Version installiert ist (für das Auto-Update)

# --- 2. Benutzer -----------------------------------------------------------------------------------------
log "Rechte"
id "$USER_NAME" >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$USER_NAME"
# systemctl show braucht für normale Benutzer den D-Bus-Systembus. Ohne ihn läuft der Agent als root – ohne Capabilities,
# Dateisystem nur lesbar, Geheimnisse ausgeblendet.
RUN_AS="$USER_NAME"
if ! runuser -u "$USER_NAME" -- systemctl show -p ActiveState --value systemd-journald.service >/dev/null 2>&1; then
  RUN_AS=root
  warn "systemctl geht für $USER_NAME nicht (kein D-Bus) – Agent läuft als root ohne Rechte und mit schreibgeschütztem System"
else
  ok "Agent läuft als Benutzer $USER_NAME"
fi

AUTO="$(conf_get AUTO_UPDATE)"; AUTO="${AUTO:-1}"; [[ -n "$AUTO_ARG" ]] && AUTO="$AUTO_ARG"

# --- 3. Einstellungen --------------------------------------------------------------------------------------
log "Einstellungen"
install -d -m 0755 "$ETC"
cat > "$CONF.new" <<EOF
# mbm-status-agent – geschrieben von install-client-*.sh ($(date '+%d.%m.%Y %H:%M'))
# Adressen des Status-Panels (der Agent probiert sie der Reihe nach)
PANEL="$PANEL"
# Überwachte systemd-Dienste (Änderungen gelten ohne Neustart): sudo mbm-status-agent-dienste
SERVICES="${SERVICES[*]}"
# Wöchentliches Auto-Update (nur signierte Releases): 1 = an, 0 = aus
AUTO_UPDATE="$AUTO"
EOF
chmod 0644 "$CONF.new"; mv -f "$CONF.new" "$CONF"
ok "$CONF"

# Befehl zum Verwalten der Dienste
cat > /usr/local/bin/mbm-status-agent-dienste <<'EOF'
#!/usr/bin/env bash
# Überwachte systemd-Dienste: anzeigen | hinzufuegen NAME… | entfernen NAME…
set -euo pipefail
CONF=/etc/mbm-status-agent/agent.conf
[[ $EUID -eq 0 ]] || exec sudo "$0" "$@"
[[ -f $CONF ]] || { echo "Agent nicht eingerichtet: sudo bash install-client-server.sh"; exit 1; }
read -r -a S <<<"$(sed -n 's/^SERVICES=//p' "$CONF" | tail -1 | tr -d '"'"'")"
norm() { local u="$1"; [[ "$u" =~ \.(service|socket|timer|target|mount|path)$ ]] || u="$u.service"; echo "$u"; }
save() { local tmp; tmp="$(mktemp "$CONF.XXXX")"; sed "s|^SERVICES=.*|SERVICES=\"${S[*]}\"|" "$CONF" > "$tmp"; chmod 0644 "$tmp"; mv -f "$tmp" "$CONF"; }
case "${1:-anzeigen}" in
  anzeigen|list|"")
    ((${#S[@]})) || { echo "Keine Dienste – nur der Server selbst wird gemeldet."; exit 0; }
    for u in "${S[@]}"; do printf '  %-40s %s\n' "$u" "$(systemctl is-active -- "$u" 2>/dev/null || true)"; done ;;
  hinzufuegen|hinzufügen|add)
    shift; for x in "$@"; do u="$(norm "$x")"
      [[ "$u" =~ ^[A-Za-z0-9@._:\\-]{1,200}\.(service|socket|timer|target|mount|path)$ ]] || { echo "Ungültig: $x"; exit 1; }
      [[ " ${S[*]} " == *" $u "* ]] || S+=("$u"); echo "  + $u"; done; save ;;
  entfernen|remove|rm)
    shift; for x in "$@"; do u="$(norm "$x")"; N=(); for y in "${S[@]}"; do [[ "$y" == "$u" ]] || N+=("$y"); done; S=("${N[@]}"); echo "  − $u"; done; save
    echo "  Den Monitor im Panel bei Bedarf unter „Server und Dienste“ löschen." ;;
  *) echo "Benutzung: mbm-status-agent-dienste [anzeigen | hinzufuegen NAME… | entfernen NAME…]"; exit 2 ;;
esac
EOF
chmod 0755 /usr/local/bin/mbm-status-agent-dienste
cat > /usr/local/bin/mbm-status-agent-update <<EOF
#!/usr/bin/env bash
# Neueste Skripte und den Agent aus github.com/MadeByMoritz/mbm-status-public holen
exec bash $OPT/update.sh "\$@"
EOF
chmod 0755 /usr/local/bin/mbm-status-agent-update
ok "Befehle: mbm-status-agent-dienste, mbm-status-agent-update"

# --- 4. Dienst -------------------------------------------------------------------------------------------------
log "systemd-Dienst"
{
  cat <<EOF
# mbm-status-agent – geschrieben von install-client-*.sh
[Unit]
Description=mbm-status-agent (meldet Uptime und Dienste an das Status-Panel)
Documentation=https://github.com/MadeByMoritz/mbm-status-public
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
Type=simple
ExecStart=$BIN run
Environment=MBM_AGENT_CONFIG=$CONF
Restart=always
RestartSec=10
StateDirectory=mbm-status-agent
StateDirectoryMode=0700
UMask=0077
EOF
  [[ $RUN_AS != root ]] && printf 'User=%s\nGroup=%s\n' "$USER_NAME" "$USER_NAME"
  cat <<'EOF'
# Härtung: liest nur, schreibt nur seinen Schlüssel, darf nichts außer Netzwerk und systemctl show
NoNewPrivileges=yes
CapabilityBoundingSet=
AmbientCapabilities=
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
LockPersonality=yes
MemoryDenyWriteExecute=yes
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@privileged @resources
InaccessiblePaths=-/etc/shadow -/etc/gshadow -/etc/ssh -/etc/sudoers -/etc/sudoers.d -/var/lib/mbm-status -/etc/mbm-status
MemoryMax=32M
TasksMax=16
Nice=5

[Install]
WantedBy=multi-user.target
EOF
} > "$UNIT.new"
mv -f "$UNIT.new" "$UNIT"
# Schlüssel aus einer früheren Installation behalten (gleicher Eintrag im Panel)
install -d -m 0700 /var/lib/mbm-status-agent
[[ $RUN_AS != root ]] && chown -R "$USER_NAME:$USER_NAME" /var/lib/mbm-status-agent
systemctl daemon-reload
systemctl enable mbm-status-agent >/dev/null 2>&1
SINCE="$(date '+%Y-%m-%d %H:%M:%S')"
systemctl restart mbm-status-agent
ok "Dienst mbm-status-agent läuft und startet bei jedem Boot"

# Wöchentliches Auto-Update: holt nur Releases mit gültiger Signatur, sonst passiert nichts
cat > /etc/systemd/system/mbm-status-agent-update.service <<EOF
[Unit]
Description=mbm-status-agent: Auto-Update (nur signierte Releases)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/bash $OPT/update.sh --auto
Nice=10
EOF
cat > /etc/systemd/system/mbm-status-agent-update.timer <<'EOF'
[Unit]
Description=mbm-status-agent: wöchentliches Auto-Update

[Timer]
OnCalendar=Sun *-*-* 03:00:00
RandomizedDelaySec=6h
Persistent=true

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
if [[ $AUTO == 1 ]]; then
  systemctl enable --now mbm-status-agent-update.timer >/dev/null 2>&1
  ok "Auto-Update: wöchentlich, nur signierte Releases (aus: sudo bash $OPT/install-client-server.sh --update --ohne-auto-update)"
else
  systemctl disable --now mbm-status-agent-update.timer >/dev/null 2>&1 || true
  ok "Auto-Update aus (manuell: sudo mbm-status-agent-update)"
fi

# --- 5. Test -----------------------------------------------------------------------------------------------
log "Erste Meldung"
res=""
for _ in $(seq 1 30); do
  res="$(journalctl -u mbm-status-agent --since "$SINCE" -o cat --no-pager 2>/dev/null | grep -E 'Meldungen gehen an|Angemeldet bei|nicht erreichbar|abgelehnt|fehlt|Uhrzeit' | tail -1 || true)"
  [[ -n "$res" ]] && break
  sleep 1
done
systemctl is-active --quiet mbm-status-agent || { journalctl -u mbm-status-agent -n 20 --no-pager; die "Der Dienst läuft nicht."; }
case "$res" in
  *"wartet auf Bestätigung"*)
    ok "Beim Panel angemeldet"
    echo
    echo "  ${Y}${B}Jetzt im Panel bestätigen:${N} /admin → „Server und Dienste“ → $(cat /proc/sys/kernel/hostname) → „Bestätigen“"
    echo "  ${Y}Ohne Bestätigung innerhalb von 10 Minuten werden Hostname und IP gesperrt.${N}"
    echo "  (Neue Server müssen bestätigt werden, weil diese Skripte öffentlich sind.)"
    ;;
  *"Meldungen gehen an"*) ok "${res}" ;;
  "") warn "Noch keine Antwort – Stand prüfen: journalctl -u mbm-status-agent -n 20" ;;
  *) warn "$res"
     case "$res" in
       *"keine neuen Clients"*) warn "Im Panel unter Einstellungen „Neue Clients annehmen“ einschalten – der Agent versucht es alle 30 Sekunden weiter." ;;
       *"gesperrt"*) warn "Dieser Server ist im Panel gesperrt. Freigeben: /admin → „Server und Dienste“ → „Gesperrt und freigeben“ → Hostname $(cat /proc/sys/kernel/hostname) eingeben. Der Agent versucht es alle 5 Minuten weiter." ;;
       *"nicht erreichbar"*) warn "Firewall/Port prüfen: Das Panel nimmt Meldungen auf Port $AGENT_PORT (IP) bzw. 443 (Domain) an. Der Agent versucht es alle 30 Sekunden weiter." ;;
     esac ;;
esac

cat <<TXT

  ${G}${B}Fertig.${N} $(cat /proc/sys/kernel/hostname) meldet sich alle 30 Sekunden beim Panel.
    Im Panel:   /admin → „Server und Dienste“ → neuen Server bestätigen (10 Minuten Zeit), dann Namen
                vergeben, auf eine Seite ziehen, einschalten (neue Server und Dienste sind nie automatisch öffentlich)
    Dienste:    sudo mbm-status-agent-dienste          (anzeigen | hinzufuegen NAME | entfernen NAME)
    Update:     sudo mbm-status-agent-update
    Entfernen:  sudo bash $OPT/uninstall.sh
    Zustand:    systemctl status mbm-status-agent · journalctl -u mbm-status-agent -n 20
TXT
exit 0
