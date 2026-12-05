#!/bin/sh
# The iOS end-to-end test of activitykit, in one command: builds the test host (Rust scenarios in src/lib.rs, a SwiftUI
# shell, the template widget), creates a simulator of its own, runs the UI tests (UITests/: the Lock Screen, every node
# type, a start from the background, activities() after a relaunch, and ActivityKit's stale dates, dismissals and
# relevance), copies the screenshots and the host's log to OUT, deletes the simulator, and exits with the tests' status.
#
# Needs Xcode, XcodeGen and the Rust target of this Mac's simulator. Optional: OUT (default ./output), CARGO_TARGET_DIR
# (default ./target), DERIVED_DATA, RUNTIME and DEVICE_TYPE (simctl identifiers; default the newest iOS and iPhone Pro),
# ONLY (one test, such as PolicyTests/testDismissalsAndRelevance), REPEAT (run the tests that many times in a row) and
# DEPLOYMENT (the iOS the Rust library and its Swift bridge are built for; default 15.0, the oldest the crate builds for).
#
# BUILD_KEY names the inputs of the build (CI passes a hash of them, from tests/ci/cache.sh). After a build, run.sh
# writes it next to the products in DERIVED_DATA. When DERIVED_DATA already holds the complete products of a build with
# the same key, run.sh skips cargo and build-for-testing and tests those products; when anything is missing, it builds
# as without the key. XcodeGen runs either way: the tests go through the project's scheme, because with the .xctestrun
# alone xcodebuild took more than 9 minutes to start the tests on a CI runner's new simulator.
#
# After a pass of every test, OUT/passed lists the tests that passed only on a retry (often none).
#
# DEVICE (a connected iPhone's UDID, from `xcrun xctrace list devices`) and TEAM (a development team) run the tests on
# that iPhone instead of a simulator: the products are signed for TEAM, and the first build registers their identifiers
# with it. The phone must be unlocked and stay so while the tests run. The screenshots stay on the phone; the host's
# log is copied from it. PUSH=1 gives the host app the Push Notifications capability (App/Push.entitlements, APNs's
# development environment), for the scenario `apns` and examples/apns-sender.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
out=${OUT:-$here/output}
target_dir=${CARGO_TARGET_DIR:-$here/target}
derived=${DERIVED_DATA:-$target_dir/DerivedData}
products=$derived/Build/Products
stamp=$products/build-key
case "$(uname -m)" in arm64) rust_target=aarch64-apple-ios-sim arch=arm64 ;; *) rust_target=x86_64-apple-ios arch=x86_64 ;; esac
# A simulator's runtime and phone, unless a real iPhone runs the tests.
if [ -z "${DEVICE:-}" ]; then
  runtime=${RUNTIME:-$(xcrun simctl list runtimes | awk '/^iOS/ && !/unavailable/ { id = $NF } END { print id }')}
  # The newest iPhone Pro that the runtime simulates: an old runtime knows no new phone.
  device_type=${DEVICE_TYPE:-$(xcrun simctl list runtimes -j | python3 -I -c '
import json, re, sys
runtime = next((r for r in json.load(sys.stdin)["runtimes"] if r["identifier"] == sys.argv[1]), None)
if runtime is None:
    sys.exit(f"no simulator runtime {sys.argv[1]}: xcrun simctl list runtimes has the identifiers")
pros = [(int(m.group(1)), d["identifier"]) for d in runtime["supportedDeviceTypes"] if (m := re.fullmatch(r"iPhone (\d+) Pro", d["name"]))]
if not pros:
    sys.exit(f"{sys.argv[1]} simulates no iPhone Pro: name a phone in DEVICE_TYPE")
print(max(pros)[1])' "$runtime")}
fi
# The iOS the host's Rust code is built for: the oldest the crate builds for, unless DEPLOYMENT says otherwise. An app
# built for iOS 16.1 or later links ActivityKit's symbols as its SDK declares them available.
deployment=${DEPLOYMENT:-15.0}
mkdir -p "$out"
rm -f "$out"/*.png "$out/host.log" "$out/passed"

if [ -n "${DEVICE:-}" ]; then
  [ -n "${TEAM:-}" ] || { echo "DEVICE needs TEAM, the development team that signs the products"; exit 1; }
  rust_target=aarch64-apple-ios sdk=iphoneos
  destination="platform=iOS,id=$DEVICE"
  # The project signs nothing (a simulator needs no signing); for a phone the build signs with the team.
  set -- CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$TEAM" -allowProvisioningUpdates
  if [ -n "${PUSH:-}" ]; then set -- "$@" HOST_ENTITLEMENTS=App/Push.entitlements; fi
  # The phone cannot write into OUT: the screenshots go to the UI tests' own folder there.
  shots=/nonexistent
  echo "device $DEVICE, team $TEAM"
else
  sdk=iphonesimulator
  udid=$(xcrun simctl create "activitykit-host-$$" "$device_type" "$runtime")
  cleanup() { xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true; xcrun simctl delete "$udid"; }
  trap cleanup EXIT HUP INT TERM
  echo "simulator $udid: $device_type, $runtime"
  # The arch picks one of the simulator's two destinations on Apple silicon.
  destination="platform=iOS Simulator,id=$udid,arch=$arch"
  set --
  shots=$out
fi

# The test run of the products, when there is exactly one (a build removes the earlier ones first).
xctestrun() {
  set -- "$products"/ActivityKitHost_*.xctestrun
  if [ $# -eq 1 ] && [ -f "$1" ]; then echo "$1"; fi
}

# Whether DERIVED_DATA holds the complete products of a build recorded under BUILD_KEY.
built() {
  [ -n "${BUILD_KEY:-}" ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$BUILD_KEY" ] || return 1
  for file in ActivityKitHost.app/ActivityKitHost \
    ActivityKitHost.app/PlugIns/ActivityKitHostWidget.appex/ActivityKitHostWidget \
    ActivityKitHostPreview.app/ActivityKitHostPreview \
    ActivityKitHostUITests-Runner.app/PlugIns/ActivityKitHostUITests.xctest/ActivityKitHostUITests; do
    [ -f "$products/Debug-$sdk/$file" ] || return 1
  done
  [ -n "$(xctestrun)" ]
}

# The widget's Info.plist is the template's, with the small family on, which the template leaves to the app.
cp "$here/../../templates/ios/Widget-Info.plist" "$here/Widget-Info.plist"
plutil -replace ActivityKitSmallFamily -bool YES "$here/Widget-Info.plist"

if built; then
  echo "the products in $products were built for $BUILD_KEY: no build"
  xcodegen generate --spec "$here/project.yml" --quiet
else
  if [ -n "${BUILD_KEY:-}" ]; then echo "no complete products built for $BUILD_KEY: building"; fi
  rm -f "$stamp" "$products"/*.xctestrun
  # Cargo keeps what it built for another deployment target, dependencies and all: the variable is none of its
  # inputs. A target folder of another one, or of none that is written down, is built anew.
  if [ "$(cat "$target_dir/deployment-target" 2>/dev/null)" != "$deployment" ]; then
    CARGO_TARGET_DIR="$target_dir" cargo clean --manifest-path "$here/Cargo.toml" --target "$rust_target"
    mkdir -p "$target_dir" && printf '%s\n' "$deployment" >"$target_dir/deployment-target"
  fi
  IPHONEOS_DEPLOYMENT_TARGET=$deployment CARGO_TARGET_DIR="$target_dir" cargo build --manifest-path "$here/Cargo.toml" --target "$rust_target"
  xcodegen generate --spec "$here/project.yml" --quiet
  xcodebuild -project "$here/ActivityKitHost.xcodeproj" -scheme ActivityKitHost -destination "$destination" \
    -derivedDataPath "$derived" RUST_TARGET_DIR="$target_dir" COMPILER_INDEX_STORE_ENABLE=NO "$@" build-for-testing -quiet
  [ -n "$(xctestrun)" ] || { echo "build-for-testing left no single .xctestrun in $products"; exit 1; }
  if [ -n "${BUILD_KEY:-}" ]; then printf '%s\n' "$BUILD_KEY" >"$stamp"; fi
fi

status=0
set --
if [ -n "${DEVICE:-}" ]; then set -- -allowProvisioningUpdates; fi
if [ -n "${ONLY:-}" ]; then set -- "$@" "-only-testing:ActivityKitHostUITests/$ONLY"; fi
if [ -n "${REPEAT:-}" ]; then
  set -- "$@" -test-iterations "$REPEAT"
elif [ -n "${CI:-}" ]; then
  # A shared runner's simulator sometimes loses its accessibility server (kAXErrorServerNotFound) or misses a Home
  # press: in CI a failed test runs again, up to three times in all, and every retry is reported as a warning below.
  set -- "$@" -retry-tests-on-failure -test-iterations 3
fi
# The status goes through a file: the group runs in a subshell of the pipe, where `set -e` would end it at a failing
# xcodebuild before the status is written.
{ tested=0
  TEST_RUNNER_AK_SHOTS="$shots" xcodebuild -project "$here/ActivityKitHost.xcodeproj" -scheme ActivityKitHost \
    -destination "$destination" -derivedDataPath "$derived" RUST_TARGET_DIR="$target_dir" test-without-building "$@" 2>&1 || tested=$?
  echo "$tested" >"$out/.status"; } | tee "$out/xcodebuild.log"
status=$(cat "$out/.status")
rm -f "$out/.status"

failed=$(sed -n "s/^Test Case '-\[ActivityKitHostUITests\.\([^ ]*\) \([^]]*\)\]' failed.*/\1\/\2/p" "$out/xcodebuild.log" | sort -u)
if [ -n "$failed" ] && [ "$status" -eq 0 ]; then
  for test in $failed; do echo "::warning title=Retried UI test::$test failed once and passed on a retry"; done
fi
if [ "$status" -eq 0 ] && [ -z "${ONLY:-}" ]; then printf '%s' "$failed" >"$out/passed"; fi

if [ -n "${DEVICE:-}" ]; then
  xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
    --domain-identifier io.github.1eedaegon.activitykit.host --source Documents/activitykit-host.log \
    --destination "$out/host.log" >/dev/null || true
  log=$out/host.log
else
  log=$(find "$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Containers/Data/Application" -name activitykit-host.log 2>/dev/null | head -1)
fi
if [ -n "$log" ] && [ -f "$log" ]; then [ "$log" = "$out/host.log" ] || cp "$log" "$out/host.log"; cat "$out/host.log"; fi
exit "$status"
