#!/bin/bash
# Roll the VM back from TUN mode to explicit HTTP/HTTPS proxy mode.
# Run INSIDE the VM as root:  sudo bash scripts/rollback-vm-egress.sh
#
# It does NOT restore Chrome; restart Chrome/Terminal afterwards.
# It does NOT change the host relay; run scripts/rollback-host-relay.sh on the host
# if you also want the original split-routing path back.

set -euo pipefail

GATEWAY="${GATEWAY:-192.168.64.1}"
RELAY_PORT="${RELAY_PORT:-10808}"
VM_USER="${SUDO_USER:-claude}"
VM_HOME=$(eval echo "~$VM_USER")

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run as root: sudo bash $0" >&2
  exit 1
fi

echo "== stop and disable sing-box =="
launchctl bootout system/local.sing-box 2>/dev/null || true
launchctl disable system/local.sing-box 2>/dev/null || true
echo "sing-box stopped/disabled (plist kept; re-enable with: launchctl enable system/local.sing-box)"

echo "== restore system proxy and DNS =="
networksetup -setwebproxy "Ethernet" "$GATEWAY" "$RELAY_PORT"
networksetup -setsecurewebproxy "Ethernet" "$GATEWAY" "$RELAY_PORT"
networksetup -setsocksfirewallproxystate "Ethernet" off
networksetup -setdnsservers "Ethernet" "$GATEWAY"
dscacheutil -flushcache 2>/dev/null || true

echo "== restore shell startup files from newest backups =="
for f in "$VM_HOME/.zprofile" "$VM_HOME/.zshrc"; do
  latest=$(ls -t "$f".bak-* 2>/dev/null | head -1 || true)
  if [ -n "$latest" ]; then
    cp -p "$latest" "$f"
    echo "restored $f from $latest"
  else
    echo "WARN: no backup found for $f; proxy env was not restored" >&2
  fi
done

echo "== current state =="
scutil --proxy || true
networksetup -getwebproxy "Ethernet" || true
networksetup -getdnsservers "Ethernet" || true

echo
echo "Done. Notes:"
echo "- Restart Chrome/Terminal/Claude sessions to drop the old (TUN) environment."
echo "- Host relay must point to 10808 for the original split path:"
echo "    sudo bash scripts/rollback-host-relay.sh"
echo "- If you want sing-box back: launchctl enable system/local.sing-box;"
echo "    launchctl bootstrap system /Library/LaunchDaemons/local.sing-box.plist"
