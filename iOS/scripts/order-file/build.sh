#!/bin/bash
# Build the simulator training app or link the uninstrumented device app with a candidate order.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=${ORDER_FILE_WORK_DIR:?}
kind=${1:?Specify simulator, baseline, candidate or final}

# Xcode must expand these build setting references, not Bash.
# shellcheck disable=SC2016
case "$kind" in
    simulator)
        xcrun --sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -O2 \
            -c scripts/order-file/Capture.m -o "$work/Capture.o"
        # Xcode evaluates TARGET_NAME per target. Leave Core, extensions and packages uninstrumented.
        settings=(
            -destination "platform=iOS Simulator,id=${SIMULATOR_ID:?}"
            CODE_SIGN_IDENTITY=-
            'OTHER_SWIFT_FLAGS=$(inherited) $(TRAIN_SWIFT_$(TARGET_NAME))'
            'TRAIN_SWIFT_DuckDuckGo=-Xfrontend -ir-profile-generate -Xllvm -pgo-temporal-instrumentation'
            'OTHER_LDFLAGS=$(inherited) $(TRAIN_LINK_$(TARGET_NAME))'
            "TRAIN_LINK_DuckDuckGo=-fprofile-generate \"$work/Capture.o\""
        )
        ;;
    baseline|candidate|final)
        settings=(
            -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO
            'LD_GENERATE_MAP_FILE=$(GENERATE_MAP_$(TARGET_NAME))' GENERATE_MAP_DuckDuckGo=YES
            "LD_MAP_FILE_PATH=$work/browser.map"
        )
        if [[ "$kind" != baseline ]]; then
            settings+=(
                'ORDER_FILE=$(ORDER_$(TARGET_NAME))' "ORDER_DuckDuckGo=${2:?Specify an order file}"
                'OTHER_LDFLAGS=$(inherited) $(CHECK_LINK_$(TARGET_NAME))'
                'CHECK_LINK_DuckDuckGo=-Wl,-order_file_statistics'
            )
        fi
        ;;
    *) echo "Unknown build: $kind" >&2; exit 1 ;;
esac

if ! xcodebuild -project DuckDuckGo-iOS.xcodeproj -scheme "iOS Browser" -configuration Release \
    -derivedDataPath "$work/build" -skipPackageUpdates -skipPackagePluginValidation -skipMacroValidation \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES SKIP_STRINGS=1 "${settings[@]}" build > "$work/$kind.log" 2>&1; then
    grep -E 'error:|^ld:|^fatal:' "$work/$kind.log" | tail -30 || true
    tail -25 "$work/$kind.log"
    exit 1
fi
if [[ "$kind" != simulator ]]; then
    mv "$work/browser.map" "$work/$kind.map"
fi
