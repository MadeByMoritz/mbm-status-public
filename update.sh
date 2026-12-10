#!/usr/bin/env bash
# =============================================================================
#  mbm-status – Client aktualisieren (Made by Moritz)
#
#    sudo bash update.sh          (oder kurz: sudo mbm-status-agent-update)
#
#  Holt die neuesten Skripte und den neuesten Agent aus github.com/MadeByMoritz/mbm-status-public,
#  prüft die SHA-256-Summe und installiert ohne Rückfragen. Panel-Adresse, Dienste und Schlüssel bleiben,
#  der Server behält seinen Eintrag im Panel samt Verlauf.
#  Liegt dieses Skript in einem entpackten Ordner mit bin/, wird dieser Ordner genommen.
# =============================================================================
# shellcheck disable=SC1111  # deutsche Anführungszeichen sind gewollt
set -Eeuo pipefail
REPO_RAW="${MBM_STATUS_RAW:-https://raw.githubusercontent.com/MadeByMoritz/mbm-status-public/main}"
if [[ $EUID -ne 0 ]]; then exec sudo -E bash "${BASH_SOURCE[0]}" "$@"; fi
[[ -f /etc/mbm-status-agent/agent.conf ]] || { echo "Noch nicht eingerichtet – zuerst: sudo bash install-client-server.sh"; exit 1; }
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SRC/install-client-server.sh" && -d "$SRC/bin" ]]; then
  exec bash "$SRC/install-client-server.sh" --update "$@"
fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
echo "==> Neueste Version von github.com/MadeByMoritz/mbm-status-public"
curl -fsSL --proto '=https' --tlsv1.2 --retry 3 -o "$TMP/install-client-server.sh" "$REPO_RAW/install-client-server.sh"
bash -n "$TMP/install-client-server.sh"
bash "$TMP/install-client-server.sh" --update "$@"
