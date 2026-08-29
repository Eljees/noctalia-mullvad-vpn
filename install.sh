#!/usr/bin/env bash
# Install (or uninstall) the Mullvad VPN plugin for Noctalia shell (v5+).
#
#   ./install.sh              install / update, then try to enable it
#   ./install.sh --no-enable  install / update only
#   ./install.sh --uninstall  remove it
#   ./install.sh --help
#
# The plugin is copied to Noctalia's local plugin directory:
#   $NOCTALIA_DATA_HOME/noctalia/plugins  (if set)
#   $XDG_DATA_HOME/noctalia/plugins       (if set)
#   ~/.local/share/noctalia/plugins       (default)

set -euo pipefail

PLUGIN_ID="thefuzz/mullvad-vpn"
PLUGIN_DIR_NAME="mullvad-vpn"

# ── pretty output ────────────────────────────────────────────────────────────
if [ -t 1 ]; then
  B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; D=$'\033[2m'; N=$'\033[0m'
else
  B=''; G=''; Y=''; R=''; D=''; N=''
fi
info() { printf '%s==>%s %s\n' "$G" "$N" "$*"; }
warn() { printf '%s!! %s%s\n' "$Y" "$*" "$N" >&2; }
die()  { printf '%serror:%s %s\n' "$R" "$N" "$*" >&2; exit 1; }

usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

# ── args ────────────────────────────────────────────────────────────────────
ACTION=install
DO_ENABLE=1
for arg in "$@"; do
  case "$arg" in
    --uninstall) ACTION=uninstall ;;
    --no-enable) DO_ENABLE=0 ;;
    -h|--help)   usage ;;
    *) die "unknown option: $arg (try --help)" ;;
  esac
done

# ── resolve paths ──────────────────────────────────────────────────────────
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SRC="$SCRIPT_DIR/$PLUGIN_DIR_NAME"

if [ -n "${NOCTALIA_DATA_HOME:-}" ]; then
  DATA_BASE="$NOCTALIA_DATA_HOME/noctalia"
elif [ -n "${XDG_DATA_HOME:-}" ]; then
  DATA_BASE="$XDG_DATA_HOME/noctalia"
else
  DATA_BASE="$HOME/.local/share/noctalia"
fi
PLUGINS_DIR="$DATA_BASE/plugins"
DEST="$PLUGINS_DIR/$PLUGIN_DIR_NAME"

have() { command -v "$1" >/dev/null 2>&1; }

# ── uninstall ──────────────────────────────────────────────────────────────
if [ "$ACTION" = uninstall ]; then
  if have noctalia; then
    noctalia msg plugins disable "$PLUGIN_ID" >/dev/null 2>&1 || true
  fi
  if [ -d "$DEST" ]; then
    rm -rf "$DEST"
    info "removed $DEST"
  else
    warn "nothing to remove at $DEST"
  fi
  exit 0
fi

# ── install ────────────────────────────────────────────────────────────────
[ -f "$SRC/plugin.toml" ] || die "plugin source not found at $SRC"

have noctalia || warn "the 'noctalia' binary is not on PATH — is Noctalia shell installed?"
have mullvad  || warn "the 'mullvad' CLI is not on PATH — install the Mullvad VPN app; the plugin needs it at runtime."

info "installing $PLUGIN_ID -> $DEST"
mkdir -p "$PLUGINS_DIR"
rm -rf "$DEST"
cp -r "$SRC" "$DEST"

if have noctalia; then
  if noctalia plugins lint "$DEST" >/tmp/mullvad-vpn-lint.$$ 2>&1; then
    info "lint: $(tail -n1 /tmp/mullvad-vpn-lint.$$ | sed 's/^ *//')"
  else
    warn "noctalia plugins lint reported problems:"; cat /tmp/mullvad-vpn-lint.$$ >&2
  fi
  rm -f /tmp/mullvad-vpn-lint.$$

  if [ "$DO_ENABLE" -eq 1 ]; then
    if noctalia msg plugins enable "$PLUGIN_ID" >/dev/null 2>&1; then
      info "enabled on the running Noctalia instance"
    else
      warn "could not enable automatically (no running instance?) — enable it in Settings -> Plugins,"
      warn "or run:  noctalia msg plugins enable $PLUGIN_ID"
    fi
  fi
fi

cat <<EOF

${B}Installed.${N} Next:
  ${D}1.${N} Add the ${B}Mullvad VPN${N} widget in Settings -> Bar (or open the panel with
     ${D}noctalia msg panel-toggle $PLUGIN_ID:panel${N})
  ${D}2.${N} Log the daemon in so the relay list populates:
     ${D}mullvad account login <your-account-number>${N}

Update later by re-running this script. Remove with ${D}./install.sh --uninstall${N}.
EOF
