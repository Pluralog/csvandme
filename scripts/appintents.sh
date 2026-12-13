#!/bin/sh
# App Intents metadata (Shortcuts actions) without an Xcode project — what Xcode's “Extract App
# Intents Metadata” build phase does:
#   1. the compiler writes the const values of the intent types (Package.swift adds
#      -emit-const-values-path when CSVANDME_CONST_VALUES is set — see `prepare`),
#   2. appintentsmetadataprocessor turns them into Metadata.appintents in Contents/Resources.
# Without it the app still builds and runs; Shortcuts just doesn't list its actions.
#
#   scripts/appintents.sh prepare <const-values-file>
#   scripts/appintents.sh extract <const-values-file> <binary> <app bundle> <plus: 0|1>
set -e

case "$1" in
prepare)
    # the previous const values stay: if the app module isn't recompiled, they are still current
    mkdir -p "$(dirname "$2")"
    # protocols whose conformances the compiler records (as in Xcode's generated list)
    echo '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutProviding","AppShortcutsProvider","AnyResolverProviding","AppIntentsPackage","DynamicOptionsProvider","_IntentValueRepresentable","_AssistantIntentsProvider","_GenerativeFunctionExtractable","IntentValueQuery","Resolver","AppExtension"]' \
        > "$2.protocols.json"
    ;;
extract)
    CONST="$2"; BINARY="$3"; APP="$4"; PLUS="$5"
    if [ ! -s "$CONST" ]; then
        echo "appintents: no const values ($CONST) — Shortcuts actions are not registered" >&2
        exit 0
    fi
    DIR=$(dirname "$CONST")
    if [ "$PLUS" = "1" ]; then
        find "$PWD/Sources/CSVandMe" -name '*.swift' > "$DIR/sources.txt"
    else
        find "$PWD/Sources/CSVandMe" -name '*.swift' -not -path '*/Wikidata/*' > "$DIR/sources.txt"
    fi
    echo "$CONST" > "$DIR/constvalues.txt"
    XCODE_BUILD=$(xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}')
    SDK=$(xcrun --sdk macosx --show-sdk-path)
    TOOLCHAIN="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain"
    [ -n "$DEVELOPER_DIR" ] && TOOLCHAIN="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain"
    ARCH=$(uname -m)
    rm -rf "$APP/Contents/Resources/Metadata.appintents"
    xcrun appintentsmetadataprocessor --quiet-warnings \
        --output "$APP/Contents/Resources" --toolchain-dir "$TOOLCHAIN" --module-name CSVandMe \
        --sdk-root "$SDK" --xcode-version "${XCODE_BUILD:-17A0}" --platform-family macOS \
        --deployment-target 26.0 --target-triple "$ARCH-apple-macos26.0" \
        --source-file-list "$DIR/sources.txt" --swift-const-vals-list "$DIR/constvalues.txt" \
        --binary-file "$BINARY" >/dev/null 2>&1 \
        || echo "appintents: metadata extraction failed — Shortcuts actions are not registered" >&2
    ;;
esac
