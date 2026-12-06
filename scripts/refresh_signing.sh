#!/bin/bash
# Keep the free-Apple-ID-signed WindowsiOS app from expiring (free provisioning profiles last 7 days).
#
# Run by the LaunchAgent ~/Library/LaunchAgents/local.windowsios.refresh.plist every 3 hours.
# Each run:
#   1. Reads the expiry of the profile last installed on the phone (state file below). If more than
#      REFRESH_DAYS days remain, it exits (nothing to do).
#   2. Checks the iPhone is reachable (cable or Wi-Fi pairing) - otherwise exits and tries next time.
#   3. Checks the app is NOT running - reinstalling would kill the Windows VM without a clean
#      shutdown - otherwise exits and tries next time.
#   4. Rebuilds with -allowProvisioningUpdates (Xcode fetches a fresh 7-day profile), installs over
#      the existing app (its Documents folder - the Windows disk - is kept), verifies the new expiry,
#      records it, and posts a macOS notification.
# Warns by notification when < 2 days remain and it still hasn't been able to refresh.
#
# Manual use:  scripts/refresh_signing.sh            (normal check)
#              FORCE=1 scripts/refresh_signing.sh    (refresh now regardless of expiry)
#              DRY_RUN=1 scripts/refresh_signing.sh  (report what it would do, change nothing)
set -u
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UDID="YOUR-IPHONE-UDID"
BUNDLE_ID="com.example.windowsios"
REFRESH_DAYS="${REFRESH_DAYS:-3}"
STATE="$HOME/Library/Application Support/WindowsiOS-refresh/installed_profile_expiry"
LOG="$HOME/Library/Logs/WindowsiOS-refresh.log"
APP="$ROOT/build/DerivedData/Build/Products/Release-iphoneos/WindowsiOS.app"
mkdir -p "$(dirname "$STATE")" "$(dirname "$LOG")"

log()    { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; echo "$*"; }
notify() { osascript -e "display notification \"$1\" with title \"WindowsiOS signing\"" >/dev/null 2>&1 || true; }
profile_expiry_epoch() {  # $1 = .app ; prints the embedded profile's ExpirationDate as epoch seconds
    local raw
    raw=$(security cms -D -i "$1/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw -o - - 2>/dev/null) || return 1
    date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$raw" +%s 2>/dev/null
}

now=$(date +%s)
exp=$(cat "$STATE" 2>/dev/null || echo 0)
left=$(( (exp - now) / 3600 ))
if [ -z "${FORCE:-}" ] && [ "$exp" -gt $(( now + REFRESH_DAYS * 86400 )) ]; then
    exit 0   # plenty of time left; stay quiet
fi
log "check: installed profile expires $(date -r "$exp" '+%a %b %d %H:%M' 2>/dev/null || echo unknown) (${left}h left)"
[ "$exp" -gt 0 ] && [ "$exp" -lt $(( now + 2 * 86400 )) ] && \
    notify "App signing expires in ${left}h. Connect the iPhone and close the Windows app so it can refresh."

# 2) phone reachable?
if ! xcrun devicectl list devices 2>/dev/null | grep "$UDID" | grep -qiE "connected|available"; then
    log "skip: iPhone not reachable (plug it in or keep it on the same Wi-Fi)"; exit 0
fi
# 3) app not running?
if xcrun devicectl device info processes --device "$UDID" 2>/dev/null | grep -q "WindowsiOS.app/WindowsiOS"; then
    log "skip: Windows app is running on the phone (shut Windows down and close the app to allow refresh)"; exit 0
fi
if [ -n "${DRY_RUN:-}" ]; then log "dry run: would rebuild and reinstall now"; exit 0; fi

# 4) rebuild (fresh profile), install, verify
log "refresh: building"
if ! xcodebuild -project "$ROOT/ios/WindowsiOS.xcodeproj" -scheme WindowsiOS -configuration Release \
        -destination "id=$UDID" -derivedDataPath "$ROOT/build/DerivedData" -allowProvisioningUpdates \
        build >> "$LOG" 2>&1; then
    log "FAILED: xcodebuild (see above; is your Apple ID still signed in to Xcode?)"
    notify "Refresh failed: build error. See ~/Library/Logs/WindowsiOS-refresh.log"; exit 1
fi
newexp=$(profile_expiry_epoch "$APP") || { log "FAILED: could not read new profile expiry"; exit 1; }
if [ "$newexp" -le $(( now + 5 * 86400 )) ]; then
    log "FAILED: built profile expires $(date -r "$newexp") - not a fresh profile"; notify "Refresh failed: no fresh profile"; exit 1
fi
if ! xcrun devicectl device install app --device "$UDID" "$APP" >> "$LOG" 2>&1; then
    log "FAILED: install"; notify "Refresh failed: install error. See the log."; exit 1
fi
echo "$newexp" > "$STATE"
log "OK: reinstalled; signing now valid until $(date -r "$newexp" '+%a %b %d %H:%M')"
notify "Refreshed. App signing valid until $(date -r "$newexp" '+%a %b %d %H:%M')."
