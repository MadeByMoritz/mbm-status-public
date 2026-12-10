#!/usr/bin/env bash
# =============================================================================
#  mbm-status – Client aktualisieren (Made by Moritz)
#
#    sudo bash update.sh          (oder kurz: sudo mbm-status-agent-update)
#    update.sh --auto             so läuft es wöchentlich per Timer: nur wenn es etwas Neues gibt
#
#  Holt SHA256SUMS und die Signatur aus github.com/MadeByMoritz/mbm-status-public, prüft die Signatur mit dem
#  Release-Schlüssel (der installierte Agent bzw. openssl), lädt dann Skripte und Agent, prüft jede SHA-256-Summe
#  und installiert ohne Rückfragen. Ungültige Signatur oder Summe: es wird nichts geändert.
#  Panel-Adresse, Dienste und Schlüssel bleiben, der Server behält seinen Eintrag im Panel samt Verlauf.
# =============================================================================
# shellcheck disable=SC1111  # deutsche Anführungszeichen sind gewollt
set -Eeuo pipefail
REPO_RAW="${MBM_STATUS_RAW:-https://raw.githubusercontent.com/MadeByMoritz/mbm-status-public/main}"
BIN=/usr/local/bin/mbm-status-agent
OPT=/opt/mbm-status-agent
RELEASE_PUB='-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEA9ZQpoxBAvlMZXqmLNHqwJQW3i1tnd5SWTYmtvPdb9cw=
-----END PUBLIC KEY-----'
AUTO=0; [[ "${1:-}" == "--auto" ]] && { AUTO=1; shift; }
if [[ $EUID -ne 0 ]]; then exec sudo -E bash "${BASH_SOURCE[0]}" "$@"; fi
[[ -f /etc/mbm-status-agent/agent.conf ]] || { echo "Noch nicht eingerichtet – zuerst: sudo bash install-client-server.sh"; exit 1; }
say() { [[ $AUTO == 1 ]] && echo "$*" || echo "  $*"; }

# Aus einem entpackten Ordner (mit bin/ und SHA256SUMS): den nehmen – das Installationsskript prüft selbst
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ $AUTO == 0 && "$SRC" != "$OPT" && -f "$SRC/install-client-server.sh" && -f "$SRC/SHA256SUMS" && -d "$SRC/bin" ]]; then
  exec bash "$SRC/install-client-server.sh" --update --quelle "$SRC" "$@"
fi

case "$(uname -m)" in x86_64|amd64) ARCH=x86_64 ;; aarch64|arm64) ARCH=aarch64 ;; *) say "Architektur $(uname -m) nicht unterstützt"; exit 1 ;; esac
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fetch() { curl -fsSL --proto '=https' --tlsv1.2 --retry 3 --retry-delay 5 -o "$TMP/$1" "$REPO_RAW/$1"; }
fetch SHA256SUMS && fetch SHA256SUMS.sig || { say "GitHub nicht erreichbar – nächstes Mal wieder"; exit 1; }

# Signatur prüfen: zuerst mit dem installierten Agent (Schlüssel eingebaut), sonst mit openssl
ok=0
if [[ -x "$BIN" ]] && "$BIN" verify "$TMP/SHA256SUMS" "$TMP/SHA256SUMS.sig" >/dev/null 2>&1; then ok=1
elif command -v openssl >/dev/null; then
  printf '%s\n' "$RELEASE_PUB" > "$TMP/release.pub"
  base64 -d "$TMP/SHA256SUMS.sig" > "$TMP/sig.bin" 2>/dev/null \
    && openssl pkeyutl -verify -pubin -inkey "$TMP/release.pub" -rawin -in "$TMP/SHA256SUMS" -sigfile "$TMP/sig.bin" >/dev/null 2>&1 && ok=1
fi
[[ $ok == 1 ]] || { say "Signatur von SHA256SUMS ungültig – kein Update, nichts geändert."; exit 1; }

if [[ $AUTO == 1 ]] && cmp -s "$TMP/SHA256SUMS" "$OPT/SHA256SUMS"; then
  echo "mbm-status-agent ist aktuell."
  exit 0
fi

mkdir -p "$TMP/bin"
for f in install-client-server.sh install-client-service.sh update.sh uninstall.sh "bin/mbm-status-agent-$ARCH"; do
  fetch "$f" || { say "$f nicht ladbar – kein Update"; exit 1; }
done
(cd "$TMP" && grep -E " (bin/mbm-status-agent-$ARCH|install-client-server.sh|install-client-service.sh|update.sh|uninstall.sh)\$" SHA256SUMS | sha256sum -c --quiet -) \
  || { say "Prüfsumme stimmt nicht (vielleicht wird gerade veröffentlicht) – kein Update, nichts geändert."; exit 1; }
say "Neue signierte Version – installiere"
bash "$TMP/install-client-server.sh" --update --quelle "$TMP" "$@"
