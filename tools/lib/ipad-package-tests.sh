#!/bin/zsh
# ipad-package-tests.sh: run the tests that need no app (`TEMPackageTests`, the list in Package.swift) in the first iPad Simulator.
#
#   tools/lib/ipad-package-tests.sh <work folder>
#
# xcodebuild takes a folder's project before its package, so the files go to a copy without the project, in a new folder for each run; nothing
# is deleted. The work folder, outside the checkout, keeps the build between runs; `run-*` in it holds one run's copy (about 90 MB), log and result
# bundle. Exit 0 only if tests ran and none failed. ipad.yml runs it by hand; package_tests.py guards the list.
set -euo pipefail
work="${1:?usage: ipad-package-tests.sh <work folder>}"
mkdir -p "$work"
work="${work:A}"
cd "${0:A:h:h:h}"
[[ "$work/" != "$PWD/"* ]] || { print -u2 "ipad-package-tests: choose a work folder outside the checkout, or the next copy would hold this one"; exit 1 }

gone=$(git ls-files -d | sed -n 1,3p)
[[ -z "$gone" ]] || { print -u2 "ipad-package-tests: deleted but not committed, so the copy would not be whole: ${gone//$'\n'/, }"; exit 1 }
run=$(mktemp -d "$work/run-XXXXXX")
copy="$run/package" result="$run/package-tests.xcresult" log="$run/package-tests.log"
mkdir "$copy"
git ls-files -coz --exclude-standard -- . ':!EMStudio.xcodeproj' | tar --null -T - -cf - | tar -xf - -C "$copy"

device=$(xcrun simctl list devices available | grep -i ipad | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' | sed -n 1p || true)
[[ -n "$device" ]] || { print -u2 "ipad-package-tests: no iPad Simulator is installed"; exit 1 }

# The whole log goes to a file, its end to the console; a red run prints its errors first.
rc=0
( cd "$copy" && MACTEM_PACKAGE_TESTS=1 xcodebuild test -scheme EMStudio-Package -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath "$work/derived" -resultBundlePath "$result" -only-testing:TEMPackageTests -skipPackagePluginValidation \
    CODE_SIGNING_ALLOWED=NO ) > "$log" 2>&1 || rc=$?
(( rc == 0 )) || grep -E "error:" "$log" | sort -u | head -60 >&2 || true
tail -n 30 "$log"
(( rc == 0 )) || { print -u2 "ipad-package-tests: failed (xcodebuild exit $rc)"; exit 1 }
grep -qE "Executed [1-9][0-9]* tests?" "$log" || { print -u2 "ipad-package-tests: no test ran"; exit 1 }
print "ipad-package-tests: $(grep -E 'Executed [1-9][0-9]* tests?' "$log" | tail -n 1 | sed 's/^[[:space:]]*//')"
