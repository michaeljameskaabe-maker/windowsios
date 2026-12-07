#!/bin/bash
# Mac-side JIT auto-attach for WindowsiOS: lets you boot Windows by tapping the app icon while the
# iPhone is reachable (USB or the same Wi-Fi as this Mac).
#
# Run by ~/Library/LaunchAgents/local.windowsios.autojit.plist every 15 s. Each run:
#   - exits unless the phone is reachable and the WindowsiOS app is running on it;
#   - reads Documents/boot_status.txt; exits if jit_live is already true;
#   - exits if launch_on_duo.sh or another attach is already in progress (lock file);
#   - waits until the same app process has been waiting GRACE (45) s, so StikDebug on the phone
#     gets the first chance and the Mac is only the fallback;
#   - otherwise attaches LLDB to the running app and runs scripts/_lldb_txm_jit.py (txm_jit_run),
#     which services the app's JIT handshake (BRK #0x69 probe, BRK #0xF00D allocate/bless/detach).
# The app (VMViewModel JIT watcher) notices the debugger within a second, acquires the JIT and boots.
#
# Log: ~/Library/Logs/WindowsiOS-autojit.log   Disable: launchctl bootout gui/$(id -u)/local.windowsios.autojit
set -u
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Personal values (UDID, team, bundle IDs) come from the gitignored local.env; see local.env.example.
[ -f "$ROOT/local.env" ] && . "$ROOT/local.env"
UDID="${WINIOS_UDID:?set WINIOS_UDID in local.env}"
BUNDLE_ID="${WINIOS_BUNDLE_ID:?set WINIOS_BUNDLE_ID in local.env}"
LOG="$HOME/Library/Logs/WindowsiOS-autojit.log"
LOCK="$HOME/Library/Application Support/WindowsiOS-refresh/autojit.lock"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir -p "$(dirname "$LOG")" "$(dirname "$LOCK")"
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

# Another attach (or launch_on_duo.sh) in progress?
if [ -f "$LOCK" ] && kill -0 "$(cat "$LOCK" 2>/dev/null)" 2>/dev/null; then exit 0; fi
pgrep -f "[l]aunch_on_duo.sh" >/dev/null && exit 0

# Phone reachable?
xcrun devicectl list devices --json-output "$TMP/devs.json" >/dev/null 2>&1 || exit 0
CORE_ID=$(/usr/bin/python3 -c "
import json,sys
for d in json.load(open('$TMP/devs.json'))['result']['devices']:
    if d.get('hardwareProperties',{}).get('udid')=='$UDID' and \
       d.get('connectionProperties',{}).get('tunnelState') in ('connected','connecting',None) and \
       d.get('connectionProperties',{}).get('pairingState')=='paired':
        print(d['identifier']); break" 2>/dev/null)
[ -n "$CORE_ID" ] || exit 0

# App running?
PID=$(xcrun devicectl device info processes --device "$UDID" 2>/dev/null | awk '/WindowsiOS.app\/WindowsiOS/{print $1}' | head -1)
[ -n "$PID" ] || exit 0

# Already has JIT?
xcrun devicectl device copy from --device "$UDID" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
    --source Documents/boot_status.txt --destination "$TMP/status.txt" >/dev/null 2>&1 || exit 0
grep -q "^jit_live: true" "$TMP/status.txt" && exit 0

# Give StikDebug on the phone first go: only attach once this same app process has been waiting
# for at least GRACE seconds (the app asks StikDebug ~3 s after launch; you confirm there).
GRACE="${GRACE:-45}"
SEEN="$(dirname "$LOCK")/autojit.waiting"
read -r SEEN_PID SEEN_AT < "$SEEN" 2>/dev/null || true
if [ "${SEEN_PID:-}" != "$PID" ]; then echo "$PID $(date +%s)" > "$SEEN"; exit 0; fi
[ $(( $(date +%s) - ${SEEN_AT:-0} )) -lt "$GRACE" ] && exit 0

echo $$ > "$LOCK"
log "app PID $PID is waiting for JIT; attaching via CoreDevice $CORE_ID"
OUT=$(PYTHONPATH="$ROOT/scripts" timeout 300 xcrun lldb -b \
    -o "script lldb.debugger.SetAsync(False)" \
    -o "device select $CORE_ID" \
    -o "device process attach -p $PID" \
    -o "command script import $ROOT/scripts/_lldb_txm_jit.py" \
    -o "txm_jit_run" 2>&1)
if echo "$OUT" | grep -q "\[txm-jit\] SUCCESS"; then
    log "OK: JIT enabled, debugger detached; the app boots Windows on its own"
    osascript -e 'display notification "JIT enabled on your iPhone Duo; Windows is booting." with title "WindowsiOS"' >/dev/null 2>&1 || true
else
    log "FAILED: $(echo "$OUT" | grep -E "txm-jit|error|Error" | tail -4 | tr '\n' ' ')"
fi
rm -f "$LOCK"
