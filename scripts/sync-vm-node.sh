#!/bin/bash
# Sync the dedicated VM-only xray (127.0.0.1:10909) to the node currently
# selected in v2rayN. This is needed because the dedicated xray uses a
# snapshot of v2rayN's outbound; switching nodes in v2rayN does NOT update it.
#
# Run on the HOST as the desktop user (not with sudo). System-daemon mode
# will prompt for sudo itself.
#
# Usage:
#   scripts/sync-vm-node.sh
#   MODE=user scripts/sync-vm-node.sh
#   MODE=system scripts/sync-vm-node.sh
#   FORCE=1 EXPECTED_LOC=any scripts/sync-vm-node.sh
#
# It does NOT change v2rayN's own 10808 split-routing config.

set -euo pipefail

MODE="${MODE:-auto}"
EXPECTED_LOC="${EXPECTED_LOC:-TW}"
FORCE="${FORCE:-0}"
PROXY_TAG="${PROXY_TAG:-proxy}"
DOH_URL="${DOH_URL:-https://1.1.1.1/dns-query}"

V2RAYN_CONFIG="${V2RAYN_CONFIG:-$HOME/Library/Application Support/v2rayN/binConfigs/config.json}"
XRAY_BIN="${XRAY_BIN:-$HOME/Library/Application Support/v2rayN/bin/xray/xray}"
USER_CFG="${USER_CFG:-$HOME/Library/Application Support/claude-vm/xray-global.json}"
USER_AGENT="${USER_AGENT:-$HOME/Library/LaunchAgents/local.claude-vm-xray-global.plist}"
SYS_CFG="${SYS_CFG:-/usr/local/etc/claude-vm-xray-global.json}"
SYS_PLIST="${SYS_PLIST:-/Library/LaunchDaemons/local.claude-vm-xray-global.plist}"
SYS_BIN="${SYS_BIN:-/usr/local/bin/xray-claude-vm}"
LABEL=local.claude-vm-xray-global
VM_USER="${VM_USER:-claude}"
VM_HOST="${VM_HOST:-192.168.64.2}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519_claude_vm}"

if [ "$(id -u)" -eq 0 ]; then
  echo "ERROR: run as the desktop user, not with sudo; system mode will prompt for sudo itself." >&2
  exit 1
fi
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq is required" >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { echo "ERROR: curl is required" >&2; exit 1; }

if [ ! -f "$V2RAYN_CONFIG" ]; then
  V2RAYN_CONFIG=$(find "$HOME/Library/Application Support/v2rayN" -maxdepth 4 -name config.json 2>/dev/null | head -1 || true)
fi
if [ ! -f "$V2RAYN_CONFIG" ]; then
  echo "ERROR: v2rayN config not found; set V2RAYN_CONFIG=..." >&2
  exit 1
fi
if [ ! -x "$XRAY_BIN" ]; then
  echo "ERROR: xray binary not found; set XRAY_BIN=..." >&2
  exit 1
fi

echo "== current v2rayN node =="
node_trace=$(curl -x http://127.0.0.1:10808 -sS --max-time 20 \
  https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
node_ip=$(printf '%s\n' "$node_trace" | awk -F= '/^ip=/{print $2}')
node_loc=$(printf '%s\n' "$node_trace" | awk -F= '/^loc=/{print $2}')
echo "v2rayN 10808: ip=${node_ip:-?} loc=${node_loc:-?}"

if [ "$EXPECTED_LOC" != "any" ] && [ "${node_loc:-}" != "$EXPECTED_LOC" ]; then
  echo "ERROR: selected v2rayN node loc=${node_loc:-?}, expected $EXPECTED_LOC." >&2
  echo "Switch to a $EXPECTED_LOC node first, or use FORCE=1 EXPECTED_LOC=any." >&2
  if [ "$FORCE" != "1" ]; then
    exit 1
  fi
  echo "WARN: FORCE=1, continuing with loc=${node_loc:-?}" >&2
fi

echo "== DoH reachability via selected node =="
doh_code=$(curl -x http://127.0.0.1:10808 -sS -o /dev/null -w '%{http_code}' \
  --max-time 20 "$DOH_URL" 2>/dev/null || true)
echo "DoH $DOH_URL: HTTP ${doh_code:-?}"
if [ "${doh_code:-000}" = "000" ]; then
  echo "ERROR: selected node cannot reach $DOH_URL; VM DNS via DoH would fail." >&2
  if [ "$FORCE" != "1" ]; then
    exit 1
  fi
  echo "WARN: FORCE=1, continuing despite DoH failure" >&2
fi

# Detect the active deployment mode.
if [ "$MODE" = "auto" ]; then
  if ps aux | grep -F "xray-claude-vm run" | grep -v grep >/dev/null 2>&1; then
    MODE=system
  elif ps aux | grep -F "xray run -c $USER_CFG" | grep -v grep >/dev/null 2>&1; then
    MODE=user
  elif [ -f "$SYS_PLIST" ] && [ -f "$SYS_CFG" ]; then
    MODE=system
  else
    MODE=user
  fi
fi
case "$MODE" in
  user|system) ;;
  *) echo "ERROR: MODE must be auto/user/system" >&2; exit 1 ;;
esac
echo "== mode: $MODE =="

old_trace=$(curl -x http://127.0.0.1:10909 -sS --max-time 10 \
  https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
old_ip=$(printf '%s\n' "$old_trace" | awk -F= '/^ip=/{print $2}')
echo "dedicated 10909 before: ip=${old_ip:-?}"

TMPDIR=$(mktemp -d -t claude-vm-xray-sync)
TMP="$TMPDIR/config.json"
trap 'rm -rf "$TMPDIR"' EXIT

jq --arg t "$PROXY_TAG" '{
  log: {loglevel: "warning"},
  inbounds: [{
    tag: "vm-in", listen: "127.0.0.1", port: 10909, protocol: "mixed",
    settings: {auth: "noauth", udp: true},
    sniffing: {enabled: true, destOverride: ["http", "tls"]}
  }],
  outbounds: [.outbounds[] | select(.tag == $t)],
  routing: {domainStrategy: "AsIs", rules: []}
}' "$V2RAYN_CONFIG" > "$TMP"
chmod 600 "$TMP"

n_out=$(jq '.outbounds | length' "$TMP")
if [ "$n_out" -ne 1 ]; then
  echo "ERROR: expected exactly one outbound tag=$PROXY_TAG, got $n_out" >&2
  exit 1
fi

TEST_BIN="$XRAY_BIN"
if [ "$MODE" = "system" ] && [ -x "$SYS_BIN" ]; then
  TEST_BIN="$SYS_BIN"
fi
"$TEST_BIN" run -test -c "$TMP" >/dev/null

stamp=$(date +%Y%m%d-%H%M%S)

if [ "$MODE" = "system" ]; then
  if ps aux | grep -F "xray run -c $USER_CFG" | grep -v grep >/dev/null 2>&1; then
    echo "stopping user-level xray to free 10909"
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
    pkill -f "xray run -c $USER_CFG" 2>/dev/null || true
    sleep 1
  fi
  if [ -f "$USER_AGENT" ]; then
    echo "WARN: user LaunchAgent still exists: $USER_AGENT" >&2
    echo "      move it away to avoid a port conflict at next login (see record 7.4)." >&2
  fi

  if sudo test -f "$SYS_CFG"; then
    sudo cp -p "$SYS_CFG" "$SYS_CFG.bak-$stamp"
    echo "backup: $SYS_CFG.bak-$stamp"
  fi
  sudo install -m 0600 -o root -g wheel "$TMP" "$SYS_CFG"

  if sudo launchctl print "system/$LABEL" >/dev/null 2>&1; then
    sudo launchctl kickstart -k "system/$LABEL"
  else
    sudo launchctl bootstrap system "$SYS_PLIST"
    sudo launchctl enable "system/$LABEL"
    sudo launchctl kickstart -k "system/$LABEL"
  fi
else
  mkdir -p "$(dirname "$USER_CFG")"
  if [ -f "$USER_CFG" ]; then
    cp -p "$USER_CFG" "$USER_CFG.bak-$stamp"
    echo "backup: $USER_CFG.bak-$stamp"
  fi
  install -m 0600 "$TMP" "$USER_CFG"

  if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
    launchctl kickstart -k "gui/$(id -u)/$LABEL"
  elif [ -f "$USER_AGENT" ]; then
    launchctl bootstrap "gui/$(id -u)" "$USER_AGENT"
  else
    echo "ERROR: user LaunchAgent not loaded and plist not found: $USER_AGENT" >&2
    exit 1
  fi
fi

sleep 2
new_trace=$(curl -x http://127.0.0.1:10909 -sS --max-time 20 \
  https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
new_ip=$(printf '%s\n' "$new_trace" | awk -F= '/^ip=/{print $2}')
new_loc=$(printf '%s\n' "$new_trace" | awk -F= '/^loc=/{print $2}')
echo "dedicated 10909 after: ip=${new_ip:-?} loc=${new_loc:-?}"

if [ "$EXPECTED_LOC" != "any" ] && [ "${new_loc:-}" != "$EXPECTED_LOC" ]; then
  echo "ERROR: dedicated 10909 loc=${new_loc:-?}, expected $EXPECTED_LOC" >&2
  echo "Check the selected node and the backup printed above." >&2
  exit 1
fi

if [ -n "${old_ip:-}" ] && [ -n "${new_ip:-}" ] && [ "$old_ip" = "$new_ip" ]; then
  echo "NOTE: public IP unchanged after sync ($new_ip)"
else
  echo "NOTE: public IP before=${old_ip:-?} after=${new_ip:-?}"
fi

echo "== VM check =="
if ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new \
  "$VM_USER@$VM_HOST" 'echo ok' >/dev/null 2>&1; then
  vm_trace=""
  for _ in 1 2 3; do
    vm_trace=$(ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=5 \
      "$VM_USER@$VM_HOST" "curl --noproxy '*' -sS --max-time 20 https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)
    [ -n "$vm_trace" ] && break
    sleep 2
  done
  vm_ip=$(printf '%s\n' "$vm_trace" | awk -F= '/^ip=/{print $2}')
  vm_loc=$(printf '%s\n' "$vm_trace" | awk -F= '/^loc=/{print $2}')
  echo "VM egress: ip=${vm_ip:-?} loc=${vm_loc:-?}"
  if [ -z "${vm_loc:-}" ]; then
    echo "WARN: VM egress empty; VM may still be booting or TUN/DNS not ready." >&2
    echo "      Try: ssh -t -i $SSH_KEY $VM_USER@$VM_HOST 'sudo launchctl kickstart -k system/local.sing-box'" >&2
  elif [ "$EXPECTED_LOC" != "any" ] && [ "${vm_loc:-}" != "$EXPECTED_LOC" ]; then
    echo "WARN: VM egress is not $EXPECTED_LOC; run scripts/verify-vm-egress.sh" >&2
  fi
else
  echo "WARN: VM unreachable; start UTM and run scripts/verify-vm-egress.sh to verify" >&2
fi

echo "Done."
