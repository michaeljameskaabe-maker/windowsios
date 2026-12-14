#!/bin/bash
# Keep the free-Apple-ID-signed apps from expiring (free provisioning profiles last 7 days):
#   - WindowsiOS ($WINIOS_BUNDLE_ID), built from this repo
#   - StikDebug  ($STIKDEBUG_BUNDLE_ID), the on-phone JIT enabler, built from $STIKDEBUG_DIR
#
# Run by the LaunchAgent ~/Library/LaunchAgents/local.windowsios.refresh.plist every 3 hours.
# For each app, each run:
#   1. Reads the expiry of the profile last installed on the phone (state file). If more than
#      REFRESH_DAYS days remain, nothing to do for that app.
#   2. Checks the iPhone is reachable (cable or Wi-Fi pairing) - otherwise tries next time.
#   3. Checks the app is NOT running - reinstalling WindowsiOS would kill the Windows VM without a
#      clean shutdown - otherwise tries next time.
#   4. Sets aside the Mac's cached profile for that app (Xcode reuses a cached profile until it
#      expires, so without this it never fetches a new one early), rebuilds with
#      -allowProvisioningUpdates (Xcode fetches a fresh 7-day profile), installs over
#      the existing app (its Documents folder - Windows disk, StikDebug pairing file - is kept),
#      verifies the new expiry, records it, and posts a macOS notification.
# Warns by notification when < 2 days remain and it still hasn't been able to refresh.
#
# Manual use:  scripts/refresh_signing.sh            (normal check)
#              FORCE=1 scripts/refresh_signing.sh    (refresh both now regardless of expiry)
#              DRY_RUN=1 scripts/refresh_signing.sh  (report what it would do, change nothing)
#              ONLY=stikdebug|windowsios             (limit to one app)
set -u
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Personal values (UDID, team, bundle IDs) come from the gitignored local.env; see local.env.example.
[ -f "$ROOT/local.env" ] && . "$ROOT/local.env"
UDID="${WINIOS_UDID:?set WINIOS_UDID in local.env}"
TEAM="${WINIOS_TEAM_ID:?set WINIOS_TEAM_ID in local.env}"
REFRESH_DAYS="${REFRESH_DAYS:-3}"
STATE_DIR="$HOME/Library/Application Support/WindowsiOS-refresh"
LOG="$HOME/Library/Logs/WindowsiOS-refresh.log"
STIK="${STIKDEBUG_DIR:-$HOME/Developer/StikDebug}"
mkdir -p "$STATE_DIR" "$(dirname "$LOG")"

log()    { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; echo "$*"; }
notify() { osascript -e "display notification \"$1\" with title \"WindowsiOS signing\"" >/dev/null 2>&1 || true; }
profile_expiry_epoch() {  # $1 = .app ; prints the embedded profile's ExpirationDate as epoch seconds
    local raw
    raw=$(security cms -D -i "$1/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw -o - - 2>/dev/null) || return 1
    date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$raw" +%s 2>/dev/null
}
PROFILE_DIRS=("$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles")
# Move the cached profiles whose application-identifier is exactly TEAM.<bundle id> into $2,
# so the next -allowProvisioningUpdates build has to fetch a new one. Prints how many it moved.
stash_profiles() {  # $1 = bundle id, $2 = stash dir
    local d f appid n=0
    mkdir -p "$2"
    for d in "${PROFILE_DIRS[@]}"; do
        [ -d "$d" ] || continue
        for f in "$d"/*.mobileprovision "$d"/*.provisionprofile; do
            [ -f "$f" ] || continue
            appid=$(security cms -D -i "$f" 2>/dev/null | plutil -extract Entitlements.application-identifier raw -o - - 2>/dev/null) || continue
            [ "$appid" = "$TEAM.$1" ] || continue
            mkdir -p "$2/$(basename "$d")" && mv "$f" "$2/$(basename "$d")/" && n=$((n + 1))
        done
    done
    echo "$n"
}
# Put stashed profiles back (after a failed build), never overwriting a profile Xcode just fetched.
restore_profiles() {  # $1 = stash dir
    local d f
    for d in "${PROFILE_DIRS[@]}"; do
        [ -d "$1/$(basename "$d")" ] || continue
        mkdir -p "$d"
        for f in "$1/$(basename "$d")"/*; do [ -f "$f" ] && mv -n "$f" "$d/"; done
    done
    rm -rf "$1"
}
phone_reachable() { xcrun devicectl list devices 2>/dev/null | grep "$UDID" | grep -qiE "connected|available"; }
app_running()     { xcrun devicectl device info processes --device "$UDID" 2>/dev/null | grep -q "$1"; }

build_windowsios() {
    xcodebuild -project "$ROOT/ios/WindowsiOS.xcodeproj" -scheme WindowsiOS -configuration Release \
        -destination "id=$UDID" -derivedDataPath "$ROOT/build/DerivedData" -allowProvisioningUpdates build
}
build_stikdebug() {   # local clone; App Group entitlement removed (free teams can't register App Groups)
    xcodebuild -project "$STIK/StikDebug.xcodeproj" -scheme StikDebug -configuration Release \
        -destination "id=$UDID" -derivedDataPath "$STIK/build/DerivedData" -allowProvisioningUpdates \
        DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="${STIKDEBUG_BUNDLE_ID:?set STIKDEBUG_BUNDLE_ID in local.env}" CODE_SIGN_STYLE=Automatic build
}

# refresh <label> <state-file> <process-pattern> <build-function> <.app path> <running-hint> <bundle id>
refresh() {
    local label=$1 state="$STATE_DIR/$2" proc=$3 build=$4 app=$5 hint=$6 bundle=$7
    local now exp left newexp stash moved
    now=$(date +%s); exp=$(cat "$state" 2>/dev/null || echo 0); left=$(( (exp - now) / 3600 ))
    if [ -z "${FORCE:-}" ] && [ "$exp" -gt $(( now + REFRESH_DAYS * 86400 )) ]; then return 0; fi
    log "[$label] check: installed profile expires $(date -r "$exp" '+%a %b %d %H:%M' 2>/dev/null || echo unknown) (${left}h left)"
    [ "$exp" -gt 0 ] && [ "$exp" -lt $(( now + 2 * 86400 )) ] && \
        notify "$label signing expires in ${left}h. Connect the iPhone and close $label so it can refresh."
    if ! phone_reachable; then log "[$label] skip: iPhone not reachable (plug it in or keep it on the same Wi-Fi)"; return 0; fi
    if app_running "$proc"; then log "[$label] skip: $hint"; return 0; fi
    if [ -n "${DRY_RUN:-}" ]; then log "[$label] dry run: would rebuild and reinstall now"; return 0; fi

    stash="$STATE_DIR/stash-$label-$now"
    moved=$(stash_profiles "$bundle" "$stash")
    log "[$label] refresh: set aside $moved cached profile(s) for $bundle; building"
    if ! $build >> "$LOG" 2>&1; then
        restore_profiles "$stash"
        log "[$label] FAILED: xcodebuild (is your Apple ID still signed in to Xcode?); cached profiles restored"
        notify "$label refresh failed: build error. See ~/Library/Logs/WindowsiOS-refresh.log"; return 1
    fi
    rm -rf "$stash"
    newexp=$(profile_expiry_epoch "$app") || { log "[$label] FAILED: could not read new profile expiry"; return 1; }
    if [ "$newexp" -le $(( now + 5 * 86400 )) ] || [ "$newexp" -le "$exp" ]; then
        log "[$label] FAILED: built profile expires $(date -r "$newexp") - not a fresh profile"
        notify "$label refresh failed: no fresh profile"; return 1
    fi
    if ! xcrun devicectl device install app --device "$UDID" "$app" >> "$LOG" 2>&1; then
        log "[$label] FAILED: install"; notify "$label refresh failed: install error. See the log."; return 1
    fi
    echo "$newexp" > "$state"
    log "[$label] OK: reinstalled; signing now valid until $(date -r "$newexp" '+%a %b %d %H:%M')"
    notify "$label refreshed. Signing valid until $(date -r "$newexp" '+%a %b %d %H:%M')."
}

rc=0
if [ "${ONLY:-windowsios}" = windowsios ] || [ -z "${ONLY:-}" ]; then
    refresh "WindowsiOS" installed_profile_expiry "WindowsiOS.app/WindowsiOS" build_windowsios \
        "$ROOT/build/DerivedData/Build/Products/Release-iphoneos/WindowsiOS.app" \
        "Windows app is running on the phone (shut Windows down and close the app to allow refresh)" \
        "${WINIOS_BUNDLE_ID:?set WINIOS_BUNDLE_ID in local.env}" || rc=1
fi
if [ -d "$STIK" ] && { [ "${ONLY:-stikdebug}" = stikdebug ] || [ -z "${ONLY:-}" ]; }; then
    refresh "StikDebug" stikdebug_profile_expiry "StikDebug.app/StikDebug" build_stikdebug \
        "$STIK/build/DerivedData/Build/Products/Release-iphoneos/StikDebug.app" \
        "StikDebug is open on the phone (close it to allow refresh)" \
        "${STIKDEBUG_BUNDLE_ID:?set STIKDEBUG_BUNDLE_ID in local.env}" || rc=1
fi
exit $rc
