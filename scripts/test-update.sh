#!/bin/bash
# A whole update from a release list on this disk, then one with a wrong fingerprint.
# Throwaway build machines only.
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "Build machines only."; exit 1; }
# Allowed already, so that no setup window opens.
for service in kTCCServiceAccessibility kTCCServiceScreenCapture; do
  sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags) VALUES ('$service', 'io.github.wards999.porthole', 0, 2, 4, 1, 'UNUSED', 0);"
done
sudo killall tccd || true
work="$RUNNER_TEMP/update"; mkdir -p "$work" shots
quietly() { "$@" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }; }
TESTING=1 VERSION=99.0.0 quietly bash scripts/build-app.sh
cp build/Porthole-99.0.0.dmg "$work/"
TESTING=1 quietly bash scripts/build-app.sh
pkill -x Porthole || true; sleep 1
installed=/Applications/Porthole.app
rm -rf "$installed"; ditto build/Porthole.app "$installed"
version() { plutil -extract CFBundleShortVersionString raw "$installed/Contents/Info.plist" 2> /dev/null || echo none; }
offer() { # fingerprint
  printf '[{"tag_name":"v99.0.0","draft":false,"prerelease":false,"assets":[{"name":"Porthole-99.0.0.dmg","browser_download_url":"file://%s/Porthole-99.0.0.dmg","digest":"sha256:%s"}]}]' "$work" "$1" > "$work/feed.json"
}
update() { # log name, options
  local log="$work/$1.log"; shift
  "$installed/Contents/MacOS/Porthole" -updateFeed "file://$work/feed.json" "$@" --update 2> "$log" & helper=$!
  sleep 12; screencapture -x "shots/$(basename "$log" .log).png" || true
  sed 's/^/UPDATE: /' "$log"
}
before="$(version)"
open -n "$installed"; sleep 4
first="$(pgrep -x Porthole)"

offer "$(printf '0%.0s' {1..64})"
update refused -testInstall YES
grep -q "didn't match the fingerprint" "$work/refused.log"
[ "$(version)" = "$before" ]
kill "$helper"; sleep 1
echo "PASS: a download with the wrong fingerprint changes nothing"

offer "$(shasum -a 256 "$work/Porthole-99.0.0.dmg" | cut -d' ' -f1)"
update offered
grep -q "99.0.0 is available" "$work/offered.log"
kill "$helper"; sleep 1

update installed -testInstall YES
for _ in $(seq 30); do now="$(pgrep -x Porthole || true)"; [ "$(version)" = 99.0.0 ] && [ -n "$now" ] && [ "$now" != "$first" ] && break; sleep 1; done
[ "$(version)" = 99.0.0 ]
[ "$(pgrep -x Porthole | wc -l | tr -d ' ')" = 1 ]
[ "$(pgrep -x Porthole)" != "$first" ]
codesign --verify --strict "$installed"
[ -z "$(ls -A /Applications | grep '^\.Porthole' || true)" ]
echo "PASS: updated $before to $(version) and reopened, with nothing left behind"
pkill -x Porthole
