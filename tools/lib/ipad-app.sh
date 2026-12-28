#!/bin/zsh
# ipad-app.sh: build the iPad app (EMStudioPad) for the iOS Simulator, unsigned, launch it on the first iPad Simulator and see that it still
# runs after ten seconds.
#
#   tools/lib/ipad-app.sh <derived-data folder> [screenshot.png]
#
# ci.yml's unit job runs it on GitHub's runner after the unit gate; ipad.yml runs it by hand. Exit 0 only if the build passed and the app ran.
set -euo pipefail
derived="${1:?usage: ipad-app.sh <derived-data folder> [screenshot.png]}"
shot="${2:-}"
cd "${0:A:h:h:h}"

# The whole log goes to a file, its end to the console; a failed build prints its errors.
log="$derived/ipad-build.log"
mkdir -p "$derived"
if ! xcodebuild build -project EMStudio.xcodeproj -scheme EMStudioPad -configuration Debug -destination 'generic/platform=iOS Simulator' \
     -derivedDataPath "$derived" -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO > "$log" 2>&1; then
  grep -E "error:" "$log" | sort -u | head -40 >&2 || true
  tail -n 40 "$log" >&2
  print -u2 "ipad-app: the iPad app does not build"
  exit 1
fi
app="$derived/Build/Products/Debug-iphonesimulator/EMStudioPad.app"
[[ -d "$app" ]] || { print -u2 "ipad-app: no app at $app"; exit 1 }

id=com.mac4dstem.macTEM
device=$(xcrun simctl list devices available | grep -i ipad | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' | sed -n 1p)
[[ -n "$device" ]] || { print -u2 "ipad-app: no iPad Simulator is installed"; exit 1 }
xcrun simctl boot "$device"
trap 'xcrun simctl shutdown "$device" || true' EXIT
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
xcrun simctl launch "$device" "$id"
sleep 10
# `launchctl list` in the Simulator names the app's process while it lives.
running=$(xcrun simctl spawn "$device" launchctl list)
[[ "$running" == *"$id"* ]] || { print -u2 "ipad-app: the app was gone ten seconds after its launch"; exit 1 }
[[ -z "$shot" ]] || xcrun simctl io "$device" screenshot "$shot"
print "ipad-app: built, launched, still running after ten seconds"
