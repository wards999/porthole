#!/bin/bash
# Works the built app the way a person would, or measures what it uses.
# Usage: test-app.sh red-button | closing | browser | previews | settings | permissions | extras | style | uses-idle | uses-after. The parts don't depend on each
# other, so they can share a machine in any order.
# Throwaway build machines only: it grants itself permissions and closes apps.
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "Build machines only."; exit 1; }
part="$1"
mkdir -p shots
log stream --level debug --style compact --predicate 'subsystem == "io.github.wards999.porthole"' > shots/trace.log &
listening=$!
# A test that gets stuck says so, with a picture, rather than looking as if there was no machine for it.
(sleep 480; echo "FAIL: stuck"; screencapture -x shots/stuck.png; kill $$; pkill -x drive; pkill -x open) &
limit=$!
trap 'kill $listening $limit || true; screencapture -x shots/at-the-end.png || true; grep -h "trace]" shots/trace.log | tail -25 | sed "s/^/TRACE: /" || true' EXIT
swiftc -O scripts/drive.swift -o build/drive
drive="$PWD/build/drive"
edit=com.apple.TextEdit
# Whatever an earlier part left on this machine.
for app in Porthole TextEdit Minimizer "Google Chrome" "System Settings"; do pkill -x "$app" || true; done
defaults delete io.github.wards999.porthole 2> /dev/null || true

allow() { # service, client, 0 for a bundle identifier or 1 for a path
  sudo sqlite3 -cmd ".timeout 10000" "/Library/Application Support/com.apple.TCC/TCC.db" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags) VALUES ('$1', '$2', $3, 2, 4, 1, 'UNUSED', 0);"
}
for service in kTCCServiceAccessibility kTCCServiceScreenCapture; do
  allow $service io.github.wards999.porthole 0
  allow $service "$drive" 1
done
sudo killall tccd || true
# The pointer may still be on a Dock icon, or a question from macOS on the screen.
"$drive" away; "$drive" allow-pictures 2> /dev/null

failures=0
expect() { # what, wanted, got
  if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1: wanted $2, got $3"; screencapture -x "shots/fail-$failures.png" || true; failures=$((failures + 1)); fi
}
running() { pgrep -x TextEdit > /dev/null && echo yes || echo no; }
# On a new machine an app can take seconds to answer its first question, so quitting may take a while too.
quits() { for _ in $(seq 40); do pgrep -x "$1" > /dev/null || { echo no; return; }; sleep 0.25; done; echo yes; }
in_front() { for _ in $(seq 40); do [ "$("$drive" front)" = "$1/$1" ] && break; sleep 0.25; done; "$drive" front; } # A second copy can be slow to open.
documents() { # how many
  pkill -x TextEdit || true; sleep 1
  for n in $(seq "$1"); do echo "Document $n" > "build/doc$n.txt"; open -F -a TextEdit "build/doc$n.txt"; "$drive" shown $edit "$n"; done
  sleep 2
}
porthole() { # launch options
  pkill -x Porthole || true; sleep 1
  open -n build/Porthole.app --args "$@"
  sleep 4
  pgrep -x Porthole > /dev/null || { echo "FAIL: Porthole isn't running"; exit 1; }
}
test_app() { # Build Minimizer with this bundle identifier, and any other details.
  rm -rf build/Minimizer.app; mkdir -p build/Minimizer.app/Contents/MacOS
  swiftc -O scripts/minimizer.swift -o build/Minimizer.app/Contents/MacOS/Minimizer
  plutil -create xml1 build/Minimizer.app/Contents/Info.plist
  for pair in CFBundleIdentifier="$1" CFBundleName=Minimizer CFBundleExecutable=Minimizer CFBundlePackageType=APPL "${@:2}"; do
    plutil -insert "${pair%%=*}" -string "${pair#*=}" build/Minimizer.app/Contents/Info.plist
  done
}
defaults write $edit NSQuitAlwaysKeepsWindows -bool false

red_button() {
porthole
documents 1; "$drive" red-button $edit
expect "red button on the only window quits" no "$(quits TextEdit)"
documents 2; "$drive" red-button $edit; sleep 5
expect "red button with another window open doesn't quit" yes "$(running)"
expect "one window is left" 1 "$("$drive" count $edit)"
"$drive" red-button $edit
expect "red button on the last window then quits" no "$(quits TextEdit)"
documents 2; "$drive" minimize $edit; sleep 2; open build/doc1.txt -a TextEdit; sleep 2
"$drive" red-button $edit; sleep 5
expect "a minimized window counts as open" yes "$(running)"
for try in 1 2 3 4 5 6; do
porthole; documents 1; "$drive" red-button-quickly $edit
expect "a very quick first click quits too ($try)" no "$(quits TextEdit)"
done
documents 1; "$drive" yellow-button $edit; sleep 7
expect "the yellow button minimizes" 1 "$("$drive" minimized $edit)"
documents 1; "$drive" close-quietly $edit; sleep 5
expect "closing without the red button doesn't quit" yes "$(running)"
porthole
documents 1; "$drive" never-quit TextEdit; sleep 1
expect "ticking an app in the menu is remembered" 1 "$(defaults read io.github.wards999.porthole excluded | grep -c $edit)"
"$drive" red-button $edit; sleep 5
expect "and that app stays open" yes "$(running)"
defaults delete io.github.wards999.porthole excluded || true
porthole -excluded "($edit)"
documents 1; "$drive" red-button $edit; sleep 5
expect "an app on the Never Quit list stays open" yes "$(running)"
test_app test.minimizer
minimizer() { pkill -x TextEdit || true; pkill -x Minimizer || true; sleep 1; open -n build/Minimizer.app --args "$1"; "$drive" shown test.minimizer "$1"; sleep 2; }
still() { pgrep -x Minimizer > /dev/null && echo yes || echo no; }
porthole
minimizer 1; "$drive" yellow-button test.minimizer; sleep 7
expect "the yellow button leaves such an app open" yes "$(still)"
minimizer 2; "$drive" red-button test.minimizer; sleep 7
expect "a red button that only minimizes leaves an app with another window open" yes "$(still)"
expect "and did minimize" 1 "$("$drive" minimized test.minimizer)"
minimizer 1; "$drive" red-button test.minimizer
expect "a red button that only minimizes quits on the only window" no "$(quits Minimizer)"
porthole -excluded "(test.minimizer)"
minimizer 1; "$drive" red-button test.minimizer; sleep 7
expect "but not an app on the Never Quit list" yes "$(still)"
pkill -x Minimizer || true
porthole -quitOnClose NO
documents 1; "$drive" red-button $edit; sleep 5
expect "nothing quits with the feature off" yes "$(running)"
}

closing() {
porthole
documents 1; "$drive" red-button-slide-off $edit; sleep 1
expect "letting go away from the red button closes nothing" yes "$("$drive" shown $edit 1 && echo yes)"
"$drive" close-quietly $edit; sleep 6
expect "and doesn't count when the window closes later" yes "$(running)"
documents 1; "$drive" command-w; sleep 6
expect "Command-W doesn't quit unless turned on" "yes 0" "$(running) $("$drive" count $edit)"

documents 1; "$drive" fill-screen $edit
expect "the window fills the screen" yes "$("$drive" full-screen $edit)"
"$drive" red-button-full-screen $edit; sleep 1; screencapture -x shots/full-screen-closed.png || true
expect "the red button of a full-screen window quits" no "$(quits TextEdit)"
documents 2; "$drive" fill-screen $edit; "$drive" red-button-full-screen $edit; sleep 7
expect "but not with another window open" "yes 1" "$(running) $("$drive" count $edit)"
documents 2; "$drive" fill-screen $edit; open -a Finder; sleep 3; open build/doc1.txt -a TextEdit; sleep 3
"$drive" red-button $edit; sleep 7
expect "a full-screen window elsewhere counts as open" yes "$(running)"

test_app $edit.app.test
web() { open -n build/Minimizer.app --args 1; "$drive" shown "$1" 1; sleep 1; open -a TextEdit; sleep 2; }
documents 1; web $edit.app.test; "$drive" red-button $edit; sleep 7
expect "a browser stays open for its web apps" "yes 0" "$(running) $("$drive" count $edit)"
pkill -x Minimizer; test_app test.webapp CrBundleIdentifier=$edit
documents 1; web test.webapp; "$drive" red-button $edit; sleep 7
expect "and for ones only labelled as its own" "yes 0" "$(running) $("$drive" count $edit)"
pkill -x Minimizer; documents 1; "$drive" red-button $edit
expect "and quits without them" no "$(quits TextEdit)"

# Apps in the menu bar, which go on working without a window.
pkill -x TextEdit || true; test_app test.menubar
"$drive" minimize com.apple.finder # It would cover an app that has no Dock icon to come forward with.
menubar() { pkill -x Minimizer || true; sleep 1; open -n build/Minimizer.app --args 1 closes "$@"; "$drive" shown test.menubar 1; sleep 2; "$drive" red-button test.menubar; }
left() { sleep 7; echo "$(pgrep -x Minimizer > /dev/null && echo yes || echo no) $("$drive" count test.menubar)"; }
menubar icon undocked
expect "a menu bar app with no Dock icon stays, without its window" "yes 0" "$(left)"
menubar icon borrows
expect "so does one that only borrows a Dock icon" "yes 0" "$(left)"
menubar icon
expect "one that stays in the Dock quits" no "$(quits Minimizer)"
pkill -x Minimizer || true; test_app test.menubar LSUIElement=1
menubar icon
expect "even if it calls itself a menu bar app" no "$(quits Minimizer)"
porthole -keepMenuBarApps YES
menubar icon
expect "but not when set to keep those" "yes 0" "$(left)"
menubar
expect "which leaves out one with no menu bar icon" no "$(quits Minimizer)"
pkill -x Minimizer || true

porthole -quitOnCommandW YES
for try in 1 2 3; do
documents 1; "$drive" command-w
expect "Command-W on the only window quits ($try)" no "$(quits TextEdit)"
done
documents 2; "$drive" command-w; sleep 7
expect "Command-W with another window open doesn't" "yes 1" "$(running) $("$drive" count $edit)"
"$drive" command-w
expect "then does on the last" no "$(quits TextEdit)"
documents 1; "$drive" close-quietly $edit; sleep 5; "$drive" command-w; sleep 5
expect "Command-W with no window open doesn't quit" yes "$(running)"
defaults write $edit NSShowAppCentricOpenPanelInsteadOfUntitledFile -bool false
unsaved() { pkill -x TextEdit || true; sleep 1; open -F -a TextEdit; "$drive" shown $edit 1; sleep 2; "$drive" type; sleep 1; "$drive" command-w; sleep 9; }
unsaved; screencapture -x shots/unsaved.png || true
expect "it waits for the answer about unsaved work" yes "$(running)"
"$drive" answer $edit Delete
expect "and quits once answered" no "$(quits TextEdit)"
unsaved; "$drive" answer $edit Cancel; sleep 5
expect "but not if that is cancelled" "yes 1" "$(running) $("$drive" count $edit)"
porthole -quitOnCommandW YES -excluded "($edit)"
documents 1; "$drive" command-w; sleep 6
expect "Command-W leaves apps on the Never Quit list" "yes 0" "$(running) $("$drive" count $edit)"
}

# A real browser, whose tabs Command-W closes one at a time.
browser() {
chrome="Google Chrome"
porthole -quitOnCommandW YES
browse() { # Started without "open", which can wait forever for Chrome to say it is ready.
  pkill -x "$chrome" || true; sleep 2
  "/Applications/$chrome.app/Contents/MacOS/$chrome" --no-first-run --no-default-browser-check --use-mock-keychain --user-data-dir="$PWD/build/chrome" about:blank > /dev/null 2>&1 &
  "$drive" shown com.google.Chrome 1; sleep 4; screencapture -x shots/chrome-open.png || true
}
browse; "$drive" command-t; sleep 2; "$drive" command-w; sleep 7; screencapture -x shots/chrome.png || true
expect "Command-W on one of two tabs leaves the browser" 1 "$(pgrep -x "$chrome" | wc -l | tr -d ' ')"
"$drive" command-w
expect "and on the last tab quits it" no "$(quits "$chrome")"
browse; "$drive" red-button com.google.Chrome
expect "the red button quits a browser" no "$(quits "$chrome")"
}

previews() {
porthole
documents 2
# The first panel ever drawn on a new machine is slow, so it is only timed. The next must be prompt.
"$drive" hover TextEdit; echo "USES: first panel on a new machine: within $("$drive" first-panel)"; "$drive" away
"$drive" hover TextEdit; screencapture -x shots/preview-two.png || true
expect "two windows make two tiles" 468x184 "$("$drive" panel)"
"$drive" away
expect "the panel goes when the pointer leaves" none "$("$drive" panel)"
"$drive" hover TextEdit; "$drive" panel-close; sleep 1.5; screencapture -x shots/preview-closed-one.png || true
expect "closing from a preview closes that window" 1 "$("$drive" count $edit)"
expect "and leaves the other tile" 240x184 "$("$drive" panel)"
"$drive" away
"$drive" minimize $edit; sleep 2
"$drive" hover TextEdit; screencapture -x shots/preview-minimized.png || true
"$drive" pick; sleep 2
expect "picking a minimized window brings it back" 0 "$("$drive" minimized $edit)"
expect "and puts the panel away" none "$("$drive" panel)"
documents 2; open -a Finder; sleep 2; "$drive" hover TextEdit; "$drive" pick; sleep 2; "$drive" command-w; sleep 2
expect "a picked window has the keyboard, so Command-W closes it" 1 "$("$drive" count $edit)"
porthole -previews NO
"$drive" hover TextEdit
expect "no panel with the feature off" none "$("$drive" panel)"
}

extras() {
porthole
documents 2
"$drive" hover TextEdit; "$drive" first-panel > /dev/null; "$drive" away; "$drive" allow-pictures
"$drive" hover TextEdit; "$drive" point 1; screencapture -x shots/peek.png || true
expect "resting on a preview shows the whole window in place" "$("$drive" where $edit doc1.txt)" "$("$drive" peek)"
"$drive" point 0
expect "and the next one when the pointer moves on" "$("$drive" where $edit doc2.txt)" "$("$drive" peek)"
"$drive" away
expect "it goes when the pointer leaves" none "$("$drive" peek)"
"$drive" hover TextEdit; "$drive" panel-button 2; sleep 2; screencapture -x shots/minimized-from-preview.png || true
expect "the minimize button minimizes" 1 "$("$drive" minimized $edit)"
expect "and the panel stays" 468x184 "$("$drive" panel)"
"$drive" away; "$drive" hover TextEdit; "$drive" middle-click; sleep 2
expect "middle-click closes" 1 "$("$drive" count $edit)"
documents 1; "$drive" hover TextEdit; "$drive" panel-button 1; sleep 5; screencapture -x shots/full-screen.png || true
expect "the full screen button fills the screen" yes "$("$drive" full-screen $edit)"
documents 2; "$drive" hover TextEdit; "$drive" dock-click; sleep 2
expect "a Dock click does nothing extra unless turned on" 0 "$("$drive" minimized $edit)"
"$drive" away
porthole -peek NO -severalOnly YES
"$drive" hover TextEdit; "$drive" point 0
expect "two windows still get previews" 468x184 "$("$drive" panel)"
expect "no whole window with that off" none "$("$drive" peek)"
"$drive" away; documents 1; "$drive" hover TextEdit
expect "one window gets none when set so" none "$("$drive" panel)"
"$drive" away
porthole -dockClick 1
documents 2; "$drive" hover TextEdit; "$drive" dock-click; sleep 2
expect "a Dock click minimizes the front window" 1 "$("$drive" minimized $edit)"
"$drive" hover TextEdit; "$drive" dock-click; sleep 2 # Pointing again, because the Dock's icons have moved along.
expect "and another click the next" 2 "$("$drive" minimized $edit)"
"$drive" hover TextEdit; "$drive" dock-click; sleep 2
expect "then a click brings one back" 1 "$("$drive" minimized $edit)"
"$drive" away
open -a Finder; sleep 2; "$drive" hover TextEdit; "$drive" dock-click; sleep 2
expect "clicking an app that isn't in front only brings it forward" 1 "$("$drive" minimized $edit)"
"$drive" away
porthole -dockClick 2 -previews NO
documents 2; "$drive" hover TextEdit; "$drive" dock-click; sleep 2
expect "the only-window choice leaves two windows alone" 0 "$("$drive" minimized $edit)"
"$drive" away; documents 1; "$drive" hover TextEdit; "$drive" dock-click; sleep 2
expect "and minimizes one, without previews" 1 "$("$drive" minimized $edit)"
expect "with no panel" none "$("$drive" panel)"
}

# How it looks, on a coloured background and in dark mode, with a long title.
look() {
"$drive" hover TextEdit; "$drive" first-panel > /dev/null || true; "$drive" away; "$drive" allow-pictures
"$drive" hover TextEdit; expect "a preview straight after answering macOS ($1)" yes "$([ "$("$drive" panel)" = none ] && echo no || echo yes)"
sleep 1; screencapture -x "shots/look-$1.png" || true
"$drive" point 0; "$drive" away
"$drive" hover TextEdit; "$drive" panel-hover; screencapture -x "shots/look-$1-buttons.png" || true; "$drive" away
}
style() {
osascript -e 'tell application "System Events" to set picture of every desktop to "/System/Library/Desktop Pictures/Solid Colors/Teal.png"' || true
documents 2; cp build/doc1.txt "build/A much longer document name than would ever fit.txt"
open -F -a TextEdit "build/A much longer document name than would ever fit.txt"; "$drive" shown $edit 3
porthole; look light
expect "the pointer can cross the Dock's label to the panel" 696x184 "$("$drive" hover TextEdit; "$drive" cross; "$drive" panel)"
"$drive" away
porthole -previewSize 0.6; look light-small
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'; sleep 4
documents 2; porthole -previewSize 0.6; look dark-small
porthole; look dark
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to false' || true
}

settings() {
local settings=io.github.wards999.porthole
defaults delete $settings || true
porthole
documents 2
"$drive" menu Settings…
expect "settings opens in front of the app in use" Porthole/Porthole "$(in_front Porthole)"
sleep 1; screencapture -x shots/settings-front.png || true; "$drive" command-w; sleep 2
expect "with the keyboard, so Command-W closes it" 1 "$(pgrep -x Porthole | wc -l | tr -d ' ')"
"$drive" menu Settings…; in_front Porthole > /dev/null; sleep 2; open -a TextEdit
expect "another app can cover it" TextEdit/TextEdit "$(in_front TextEdit)"
"$drive" menu Settings…
expect "and choosing Settings again brings it back" Porthole/Porthole "$(in_front Porthole)"
"$drive" settings-click "Preview size" end; sleep 1; screencapture -x shots/settings-large.png || true
expect "dragging the size to its end is saved" 2 "$(defaults read $settings previewSize)"
"$drive" away; "$drive" hover TextEdit; "$drive" first-panel > /dev/null; screencapture -x shots/preview-large.png || true
expect "and previews are that size at once" 908x348 "$("$drive" panel)"
"$drive" away; "$drive" allow-pictures
"$drive" settings-click "Use Standard Size and Delay"; sleep 1
"$drive" hover TextEdit
expect "and go back to the standard size" 468x184 "$("$drive" panel)"
"$drive" away
"$drive" settings-click "Add App"; sleep 1; screencapture -x shots/settings-add.png || true
"$drive" settings-click TextEdit; sleep 1; screencapture -x shots/settings-list.png || true
expect "an app added in the window is on the list" 1 "$(defaults read $settings excluded | grep -c $edit)"
documents 1; "$drive" red-button $edit; sleep 5
expect "and stays open" yes "$(running)"
"$drive" settings-click TextEdit; sleep 1; "$drive" settings-click Remove; sleep 1
expect "removing it takes it off the list" 0 "$(defaults read $settings excluded | grep -c $edit || true)"
documents 1; "$drive" red-button $edit
expect "and it quits again" no "$(quits TextEdit)"
"$drive" settings-click "Also when it is closed with ⌘W"; sleep 1; screencapture -x shots/settings-command-w.png || true
documents 1; "$drive" command-w
expect "turning on Command-W works at once" no "$(quits TextEdit)"
"$drive" settings-click "Keep apps with a menu bar icon running"; sleep 1
expect "keeping menu bar apps is saved" 1 "$(defaults read $settings keepMenuBarApps)"
"$drive" settings-click "Clicking the Dock icon"; sleep 1; "$drive" settings-click "Minimize its window"; sleep 1; screencapture -x shots/settings-dock-click.png || true
expect "the Dock click choice is saved" 1 "$(defaults read $settings dockClick)"
"$drive" settings-click "Quit an app when its last window is closed"; sleep 1
documents 1; "$drive" red-button $edit; sleep 5
expect "turning the red button off in the window works at once" yes "$(running)"
expect "the window is a second copy" 2 "$(pgrep -x Porthole | wc -l | tr -d ' ')"
"$drive" settings-close; sleep 3
expect "which is gone once closed" 1 "$(pgrep -x Porthole | wc -l | tr -d ' ')"
open build/Porthole.app; sleep 3
expect "opening the app again shows the window" 2 "$(pgrep -x Porthole | wc -l | tr -d ' ')"
"$drive" settings-close; sleep 3
defaults delete $settings || true
}

# From no permissions at all, as it is for everyone the first time.
permissions() {
copies() { pgrep -x Porthole | wc -l | tr -d ' '; }
sudo sqlite3 -cmd ".timeout 10000" "/Library/Application Support/com.apple.TCC/TCC.db" "DELETE FROM access WHERE client = 'io.github.wards999.porthole';"
sudo killall tccd || true; sleep 1
porthole
screencapture -x shots/setup-1-start.png || true
expect "a window explains what is missing" 2 "$(copies)"
"$drive" settings-click "Allow Accessibility…"; sleep 3; screencapture -x shots/setup-2-macos-asks.png || true
expect "and brings up the question from macOS" yes "$(pgrep -x universalAccessAuthWarn > /dev/null && echo yes || echo no)"
pkill -x universalAccessAuthWarn || true
"$drive" settings-click "Open System Settings"; sleep 6; screencapture -x shots/setup-3-list.png || true
pkill -x "System Settings" || true
documents 2
"$drive" hover TextEdit
expect "no previews before Accessibility is allowed" none "$("$drive" panel)"
"$drive" away
allow kTCCServiceAccessibility io.github.wards999.porthole 0; sudo killall tccd || true
sleep 6; screencapture -x shots/setup-4-half.png || true
"$drive" announce; sleep 4
"$drive" hover TextEdit; "$drive" first-panel > /dev/null || true
expect "previews start once it is, without reopening" 468x184 "$("$drive" panel)"
"$drive" away
allow kTCCServiceScreenCapture io.github.wards999.porthole 0; sudo killall tccd || true
sleep 6; screencapture -x shots/setup-5-done.png || true
"$drive" settings-click Done; sleep 6
expect "finishing leaves only the menu bar copy" 1 "$(copies)"
"$drive" hover TextEdit; "$drive" first-panel > /dev/null || true; sleep 1; screencapture -x shots/setup-6-pictures.png || true
expect "with previews" 468x184 "$("$drive" panel)"
"$drive" away; "$drive" allow-pictures
documents 1; "$drive" red-button $edit
expect "and the red button working" no "$(quits TextEdit)"
open build/Porthole.app; sleep 3; screencapture -x shots/settings-permissions.png || true
# Again, but Porthole never hears the announcement.
sudo sqlite3 -cmd ".timeout 10000" "/Library/Application Support/com.apple.TCC/TCC.db" "DELETE FROM access WHERE client = 'io.github.wards999.porthole' AND service = 'kTCCServiceAccessibility';"
sudo killall tccd || true; sleep 1
porthole
allow kTCCServiceAccessibility io.github.wards999.porthole 0; sudo killall tccd || true
sleep 6; screencapture -x shots/setup-7-unannounced.png || true
"$drive" settings-click Done; sleep 6
documents 2
"$drive" hover TextEdit; "$drive" first-panel > /dev/null || true
expect "a missed announcement is put right by finishing setup" 468x184 "$("$drive" panel)"
}

seconds() { ps -o time= -p "$1" | awk -F: '{ print ($1 * 60) + $2 }'; }
measure() {
  local pid before after; pid="$(pgrep -x Porthole)"
  sleep 10; before="$(seconds "$pid")"; sleep 30; after="$(seconds "$pid")"
  echo "USES: $1: processor $(echo "$after - $before" | bc) s in 30 s, $(footprint -p "$pid" 2> /dev/null | grep -m1 -oE 'Footprint: [0-9.]+ [KMG]B' || echo 'memory not read')"
  echo "USES: $1: $(top -l 2 -s 10 -pid "$pid" -stats cpu,idlew,mem | tail -1 | awk '{ print "cpu " $1 "%, idle wakeups " $2 ", memory " $3 }')"
}
uses_idle() { "$drive" away; porthole; measure "just opened"; }
uses_after() {
  documents 2; porthole
  for _ in $(seq 10); do "$drive" hover TextEdit; "$drive" away; done
  measure "after 10 previews"
  "$drive" hover TextEdit
  for _ in $(seq 5); do "$drive" point 1; "$drive" point 0; done
  echo "USES: while showing a whole window: $(footprint -p "$(pgrep -x Porthole)" 2> /dev/null | grep -m1 -oE 'Footprint: [0-9.]+ [KMG]B')"
  "$drive" away; measure "after 10 whole windows"
  footprint -p "$(pgrep -x Porthole)" 2> /dev/null | sed -n '1,25p' | sed 's/^/DETAIL: /' || true
}

"${part//-/_}"
[ "$failures" = 0 ] || { echo "$failures failed"; exit 1; }
echo "All passed"
