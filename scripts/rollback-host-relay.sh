#!/bin/bash
# Roll the host relay back to v2rayN's split-routing xray on 127.0.0.1:10808.
# Run on the HOST as root:  sudo bash scripts/rollback-host-relay.sh
#
# This only changes the relay. If the VM is still in TUN mode, its traffic will
# follow the split-routing path (domestic direct) again. Run the VM rollback
# (or stop sing-box) as well if you want a complete rollback.

set -euo pipefail

RELAY="${RELAY:-/usr/local/sbin/claude-vm-proxy-relay.py}"
LABEL="${LABEL:-local.claude-vm-proxy-relay}"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run as root: sudo bash $0" >&2
  exit 1
fi

if [ ! -f "$RELAY" ]; then
  echo "ERROR: relay not found: $RELAY" >&2
  exit 1
fi

latest=$(ls -t "$RELAY".bak-* 2>/dev/null | head -1 || true)
if [ -n "$latest" ]; then
  cp -p "$latest" "$RELAY"
  echo "restored relay from $latest"
else
  sed -i '' 's/^UPSTREAM_PORT = 10909$/UPSTREAM_PORT = 10808/' "$RELAY"
  echo "no backup found; patched UPSTREAM_PORT 10909 -> 10808"
fi

if ! grep -q '^UPSTREAM_PORT = 10808$' "$RELAY"; then
  echo "ERROR: relay does not have UPSTREAM_PORT = 10808 after rollback" >&2
  grep -n '^UPSTREAM_PORT' "$RELAY" || true
  exit 1
fi

launchctl kickstart -k "system/$LABEL"
sleep 2

echo "== relay setting =="
grep -n '^UPSTREAM_PORT' "$RELAY"
echo "== listeners on 10808 =="
lsof -nP -iTCP:10808 -sTCP:LISTEN | head -5 || true
echo
echo "Done. The VM must be out of TUN mode (or sing-box stopped) for this to be the final path."
