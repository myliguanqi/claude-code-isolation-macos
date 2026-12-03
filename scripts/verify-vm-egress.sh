#!/bin/bash
# Verify the VM's TUN-only egress through the dedicated global xray.
# Runs on the HOST. Basic checks do not need host root.
#
# Usage:
#   scripts/verify-vm-egress.sh
#   RUN_CLAUDE=1 scripts/verify-vm-egress.sh
#   RUN_FAILCLOSED=1 scripts/verify-vm-egress.sh   # stops sing-box briefly; prompts VM sudo
#
# Exit: 0 = all hard checks pass; 1 = at least one hard check failed.

set -uo pipefail

VM_USER="${VM_USER:-claude}"
VM_HOST="${VM_HOST:-192.168.64.2}"

HOST_HOME="${HOME:-}"
if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
  HOST_HOME=$(eval echo "~$SUDO_USER")
fi
SSH_KEY="${SSH_KEY:-$HOST_HOME/.ssh/id_ed25519_claude_vm}"
GATEWAY="${GATEWAY:-192.168.64.1}"
RELAY_PORT="${RELAY_PORT:-10808}"
HOST_XRAY_PORT="${HOST_XRAY_PORT:-10909}"
EXPECTED_LOC="${EXPECTED_LOC:-TW}"
EXPECTED_DNS="${EXPECTED_DNS:-1.1.1.1}"
RUN_CLAUDE="${RUN_CLAUDE:-0}"
RUN_FAILCLOSED="${RUN_FAILCLOSED:-0}"

PASS=0
FAIL=0
WARN=0

ok()   { echo "PASS  $*"; PASS=$((PASS + 1)); }
bad()  { echo "FAIL  $*"; FAIL=$((FAIL + 1)); }
warn() { echo "WARN  $*"; WARN=$((WARN + 1)); }

summary() {
  echo
  echo "---- summary: PASS=$PASS FAIL=$FAIL WARN=$WARN ----"
}

# ---------- local tools ----------
if ! command -v curl >/dev/null 2>&1; then
  echo "ERROR: curl not found" >&2
  exit 1
fi
if ! command -v ssh >/dev/null 2>&1; then
  echo "ERROR: ssh not found" >&2
  exit 1
fi
if [ ! -r "$SSH_KEY" ]; then
  echo "ERROR: SSH key not readable: $SSH_KEY" >&2
  echo "Set SSH_KEY=... or create the key from the base manual." >&2
  exit 1
fi

SSH_OPTS=(-i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new)
vm() { ssh "${SSH_OPTS[@]}" "$VM_USER@$VM_HOST" "$@"; }

# ---------- host side ----------
echo "== host: dedicated xray and relay =="

if lsof -nP -iTCP:"$HOST_XRAY_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  ok "host xray listening on 127.0.0.1:$HOST_XRAY_PORT"
else
  bad "host xray NOT listening on 127.0.0.1:$HOST_XRAY_PORT"
fi

host_trace=$(curl -x "http://127.0.0.1:$HOST_XRAY_PORT" -sS --max-time 20 \
  https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
if echo "$host_trace" | grep -q "^loc=$EXPECTED_LOC$"; then
  ok "host xray egress loc=$EXPECTED_LOC ($(echo "$host_trace" | grep -E '^(ip|colo)=' | tr '\n' ' '))"
else
  bad "host xray egress is not loc=$EXPECTED_LOC"
  echo "$host_trace" | sed 's/^/      /' | head -5
fi

if nc -z -G 2 "$GATEWAY" "$RELAY_PORT" >/dev/null 2>&1; then
  ok "relay reachable at $GATEWAY:$RELAY_PORT"
else
  bad "relay NOT reachable at $GATEWAY:$RELAY_PORT (is UTM/VM running?)"
fi

# ---------- VM reachability ----------
echo "== VM: reachability =="
if ! vm 'echo ok' >/dev/null 2>&1; then
  bad "VM unreachable: $VM_USER@$VM_HOST (UTM status/VM IP)"
  summary
  exit 1
fi
ok "VM reachable over SSH"

# ---------- VM: no explicit proxy ----------
echo "== VM: proxy settings =="
proxy_output=$(vm 'scutil --proxy' 2>/dev/null || true)
for key in HTTPEnable HTTPSEnable SOCKSEnable; do
  if echo "$proxy_output" | grep -Eq "$key : 0"; then
    ok "$key=0"
  else
    bad "$key is not 0"
  fi
done

login_env=$(vm "zsh -lc 'env | grep -i proxy || true'" 2>/dev/null || true)
if [ -z "$login_env" ]; then
  ok "login shell has no proxy environment variables"
else
  bad "login shell still has proxy env: $login_env"
fi

# ---------- VM: DNS ----------
echo "== VM: DNS =="
vm_dns=$(vm 'networksetup -getdnsservers "Ethernet"' 2>/dev/null || true)
if echo "$vm_dns" | grep -q "$EXPECTED_DNS"; then
  ok "VM DNS is $EXPECTED_DNS"
else
  bad "VM DNS is not $EXPECTED_DNS: $vm_dns"
fi
if vm 'dig +short +time=3 +tries=1 cloudflare.com | grep -q .' >/dev/null 2>&1; then
  ok "VM DNS resolves cloudflare.com"
else
  bad "VM DNS resolution failed"
fi

# ---------- VM: TUN ----------
echo "== VM: sing-box / TUN =="
if vm "pgrep -f '/usr/local/bin/sing-box' >/dev/null" >/dev/null 2>&1; then
  ok "sing-box process is running"
else
  bad "sing-box process is NOT running"
fi
if vm "ifconfig | grep -q '172.19.0.1'" >/dev/null 2>&1; then
  ok "TUN address 172.19.0.1 is present"
else
  bad "TUN address 172.19.0.1 is NOT present"
fi

# ---------- VM: egress via TUN ----------
echo "== VM: egress (no explicit proxy; TUN captures it) =="
vm_trace=$(vm "curl --noproxy '*' -sS --max-time 20 https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)
if echo "$vm_trace" | grep -q "^loc=$EXPECTED_LOC$"; then
  ok "VM egress loc=$EXPECTED_LOC ($(echo "$vm_trace" | grep -E '^(ip|colo)=' | tr '\n' ' '))"
else
  bad "VM egress is not loc=$EXPECTED_LOC"
  echo "$vm_trace" | sed 's/^/      /' | head -5
fi

vm_ipsb=$(vm "curl --noproxy '*' -sS --max-time 20 https://api.ip.sb/geoip" 2>/dev/null || true)
if echo "$vm_ipsb" | grep -Eq '"country_code"[[:space:]]*:[[:space:]]*"TW"'; then
  ok "api.ip.sb reports Taiwan"
else
  warn "api.ip.sb did not report TW (site/network may be flaky)"
fi

vm_ipip=$(vm "curl --noproxy '*' -sS --max-time 20 https://myip.ipip.net" 2>/dev/null || true)
if echo "$vm_ipip" | grep -qE '台湾|Taiwan'; then
  ok "myip.ipip.net reports Taiwan: $(echo "$vm_ipip" | head -1)"
else
  warn "myip.ipip.net did not report Taiwan (site can be flaky); check manually"
fi

# ---------- optional: Claude ----------
if [ "$RUN_CLAUDE" = "1" ]; then
  echo "== VM: Claude Code =="
  claude_out=$(vm "zsh -lc 'cd /tmp && claude -p \"Reply with exactly: OK\" --output-format text'" 2>/dev/null || true)
  if echo "$claude_out" | grep -q "OK"; then
    ok "claude -p returned OK (consumes a small amount of API tokens)"
  else
    bad "claude -p did not return OK"
    echo "$claude_out" | sed 's/^/      /' | head -10
  fi
fi

# ---------- fail-closed ----------
echo "== fail-closed =="
if [ "$(id -u)" -eq 0 ]; then
  if pfctl -a com.apple/100.claude-vm -sr 2>/dev/null | grep -q 'block drop in quick on .* from 192.168.64.0/24 to any'; then
    ok "pf anchor contains the fail-closed block rule"
  else
    warn "pf anchor block rule not found (verify manually)"
  fi
else
  warn "pf check skipped (run this script with sudo for the static check)"
fi

if [ "$RUN_FAILCLOSED" = "1" ]; then
  echo "WARN  RUN_FAILCLOSED=1: stopping sing-box and testing direct egress; VM network will blip; VM sudo password may be prompted."
  fc=$(ssh -t "${SSH_OPTS[@]}" "$VM_USER@$VM_HOST" '/bin/bash -s' <<'REMOTE' 2>&1
sudo -v || exit 2
sudo launchctl bootout system/local.sing-box 2>/dev/null || true
sleep 1
curl --noproxy "*" -sS --max-time 8 https://www.cloudflare.com/cdn-cgi/trace >/dev/null 2>&1
rc=$?
sudo launchctl bootstrap system /Library/LaunchDaemons/local.sing-box.plist 2>/dev/null || true
sleep 2
sudo launchctl kickstart -k system/local.sing-box 2>/dev/null || true
if [ "$rc" -ne 0 ]; then echo FAILCLOSED_OK; else echo FAILCLOSED_LEAK; fi
REMOTE
)
  if echo "$fc" | grep -q "FAILCLOSED_OK"; then
    ok "fail-closed: direct egress failed while sing-box was stopped"
  elif echo "$fc" | grep -q "FAILCLOSED_LEAK"; then
    bad "fail-closed FAILED: direct egress succeeded while sing-box was stopped"
  else
    warn "fail-closed test did not complete (sudo/ssh); verify manually"
  fi
  # Best-effort re-check after restart
  sleep 2
  if vm "pgrep -f '/usr/local/bin/sing-box' >/dev/null" >/dev/null 2>&1; then
    ok "sing-box restarted after fail-closed test"
  else
    bad "sing-box did NOT restart after fail-closed test"
  fi
fi

summary
[ "$FAIL" -eq 0 ] || exit 1
exit 0
