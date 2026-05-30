#!/usr/bin/env bash
# End-to-end test for the "While an app runs" feature.
#
# For each app bundle ID it: seeds it as the watched app, relaunches Caffeinated,
# then verifies keep-awake turns ON when the app launches and OFF when it quits,
# by reading the real power assertions via `pmset`.
#
# Usage:  ./Tests/e2e/run.sh [bundleID ...]
#   Defaults to TextEdit + Calculator. Add e.g. net.whatsapp.WhatsApp to test it.
#
# Note: no `pipefail` here on purpose. `grep -q` exits on first match and sends
# SIGPIPE to `pmset`; with pipefail that would mark the check as failed even when
# the match was found.
set -u

DOMAIN="app.caffeinated"
APP="/Applications/Caffeinated.app"
APPS=("$@")
[ ${#APPS[@]} -eq 0 ] && APPS=(com.apple.TextEdit com.apple.calculator)

PASS=0
FAIL=0

# Count matches (reads all input) rather than `grep -q` (early-exit) to stay
# robust regardless of shell pipe settings.
caff_on()      { [ "$(pmset -g assertions | grep -ci Caffeinated)" -gt 0 ]; }
caff_off()     { ! caff_on; }
app_running()  { osascript -e "application id \"$1\" is running" 2>/dev/null | grep -qi true; }
app_stopped()  { ! app_running "$1"; }

# wait_for <timeout_sec> <command...> — polls until the command succeeds.
wait_for() {
    local timeout="$1"; shift
    local tries=$(( timeout * 5 ))
    while ! "$@"; do
        tries=$((tries - 1))
        [ "$tries" -le 0 ] && return 1
        sleep 0.2
    done
    return 0
}

relaunch_caffeinated() {
    pkill -f "Caffeinated.app/Contents/MacOS/Caffeinated" 2>/dev/null
    wait_for 5 bash -c '! pgrep -f "Caffeinated.app/Contents/MacOS/Caffeinated" >/dev/null'
    open "$APP"
    wait_for 5 bash -c 'pgrep -f "Caffeinated.app/Contents/MacOS/Caffeinated" >/dev/null'
    # Let the app finish initialising and register its NSWorkspace observers
    # before we launch the watched app, otherwise we'd race the launch event.
    sleep 3
}

check() { # check "<desc>" on|off
    local desc="$1" expected="$2"
    # Turning ON waits on an async launch notification that heavy apps post only
    # once fully launched, so give it a generous window. OFF is immediate.
    if { [ "$expected" = on ] && wait_for 15 caff_on; } || { [ "$expected" = off ] && wait_for 8 caff_off; }; then
        echo "  PASS: $desc"; PASS=$((PASS + 1))
    else
        echo "  FAIL: $desc (expected keep-awake $expected)"; FAIL=$((FAIL + 1))
    fi
}

echo "=== Saving current settings ==="
ORIG_WE=$(defaults read "$DOMAIN" watchEnabled 2>/dev/null || echo "")
ORIG_BID=$(defaults read "$DOMAIN" watchedBundleID 2>/dev/null || echo "")
ORIG_NAME=$(defaults read "$DOMAIN" watchedAppName 2>/dev/null || echo "")

for bid in "${APPS[@]}"; do
    echo ""
    echo "=== Watch test: $bid ==="

    osascript -e "tell application id \"$bid\" to quit" 2>/dev/null
    wait_for 8 app_stopped "$bid"

    defaults write "$DOMAIN" watchEnabled -bool true
    defaults write "$DOMAIN" watchedBundleID -string "$bid"
    defaults write "$DOMAIN" watchedAppName -string "$bid"
    relaunch_caffeinated

    check "watched app not running -> off" off

    echo "  launching $bid ..."
    # Foreground launch — the common user path. (Background `open -gj` works too:
    # the launch notification fires, and the poll would back it up regardless.)
    open -b "$bid" 2>/dev/null
    if ! wait_for 12 app_running "$bid"; then
        echo "  SKIP: could not launch $bid (not installed?)"
        continue
    fi
    check "watched app launched -> on" on

    echo "  quitting $bid ..."
    osascript -e "tell application id \"$bid\" to quit" 2>/dev/null
    if wait_for 10 app_stopped "$bid"; then
        check "watched app quit -> off" off
    else
        echo "  NOTE: $bid did not actually terminate within 10s — it lingers as a"
        echo "        background process, so keep-awake correctly stays on. Use Cmd-Q"
        echo "        (red window button only closes the window). caff_on=$(caff_on && echo yes || echo no)"
    fi
done

echo ""
echo "=== Restoring your settings ==="
case "$ORIG_WE" in
    1|true|yes) defaults write "$DOMAIN" watchEnabled -bool true ;;
    0|false|no) defaults write "$DOMAIN" watchEnabled -bool false ;;
esac
[ -n "$ORIG_BID" ]  && defaults write "$DOMAIN" watchedBundleID -string "$ORIG_BID"
[ -n "$ORIG_NAME" ] && defaults write "$DOMAIN" watchedAppName -string "$ORIG_NAME"
relaunch_caffeinated

echo ""
echo "=== Summary: ${PASS} passed, ${FAIL} failed ==="
[ "$FAIL" -eq 0 ]
