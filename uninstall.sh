#!/usr/bin/env bash
# =============================================================================
#  mbm-status – Client entfernen (Made by Moritz)
#
#    sudo bash /opt/mbm-status-agent/uninstall.sh [--ja]
#
#  Stoppt den Agent und entfernt Dienst, Programm, Befehle, Einstellungen, Schlüssel und Benutzer.
#  Den Eintrag im Panel danach unter „Server und Dienste“ löschen (sonst bleibt er als „meldet sich nicht“).
# =============================================================================
# shellcheck disable=SC1111  # deutsche Anführungszeichen sind gewollt
set -Euo pipefail
if [[ $EUID -ne 0 ]]; then exec sudo bash "${BASH_SOURCE[0]}" "$@"; fi
if [[ "${1:-}" != "--ja" ]]; then
  read -rp "  mbm-status-agent wirklich entfernen? [j/N] " a </dev/tty || a=""
  [[ "$a" =~ ^[jJyY] ]] || { echo "  Abgebrochen."; exit 0; }
fi
systemctl disable --now mbm-status-agent mbm-status-agent-update.timer >/dev/null 2>&1 || true
rm -f /etc/systemd/system/mbm-status-agent.service /etc/systemd/system/mbm-status-agent-update.service /etc/systemd/system/mbm-status-agent-update.timer
systemctl daemon-reload
rm -f /usr/local/bin/mbm-status-agent /usr/local/bin/mbm-status-agent-dienste /usr/local/bin/mbm-status-agent-update
rm -rf /etc/mbm-status-agent /var/lib/mbm-status-agent /var/lib/private/mbm-status-agent /opt/mbm-status-agent
id mbm-status-agent >/dev/null 2>&1 && userdel mbm-status-agent 2>/dev/null || true
echo "  ✔ mbm-status-agent entfernt. Im Panel unter „Server und Dienste“ den Eintrag löschen."
