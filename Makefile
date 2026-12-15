# Two variants from one codebase (see Package.swift):
#   make app        → build/CSVandMe.app      without Wikidata (App Store version)
#   make app-plus   → build/CSVandMePlus.app  “CSVandMe+” with Wikidata (CSVANDME_PLUS=1)
# Icons: ruby comma (CSVandMe) and emerald comma (CSVandMe+), see Resources/Icons/README.md.
# Bundle and process name without punctuation (punctuation there breaks tooling such as
# `osascript … to quit`); the “+” only appears in the display name.
# Separate build directories so switching variants doesn't rebuild everything.

BUNDLE_ID  := de.pluralog.csvandme
PRODUCT    := CSVandMe
# swift test needs XCTest/Testing.framework, which only ships with full Xcode,
# not the Command Line Tools. Override if Xcode.app lives elsewhere.
XCODE_DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer
# Prefer full Xcode for building too when it's installed: some Command Line
# Tools releases ship without the SwiftUI macro plugin.
BUILD_ENV := $(if $(wildcard $(XCODE_DEVELOPER_DIR)),DEVELOPER_DIR="$(XCODE_DEVELOPER_DIR)",)
INSTALL_DIR := /Applications
PLIST := /usr/libexec/PlistBuddy
# SANDBOX=1 signs the App Store variant with the App Sandbox entitlements
# (`make app SANDBOX=1`). CSVandMe+ is never sandboxed (it needs network access).
SANDBOX ?= 0
# UNIVERSAL=1 adds an Intel slice (separate x86_64 build + lipo); release targets always set it.
UNIVERSAL ?= 0

# --- Release (Apple Developer account; step-by-step guide in docs/RELEASE.md) ---------------
# Version = CFBundleShortVersionString in Resources/Info.plist; the build number
# (CFBundleVersion, must grow with every App Store upload) is the commit count.
VERSION      := $(shell $(PLIST) -c "Print :CFBundleShortVersionString" Resources/Info.plist)
BUILD_NUMBER ?= $(shell git rev-list --count HEAD)
TEAM_ID      ?= 84CZYQ5UZ6
# Identities are matched by name prefix (unique as long as the keychain holds one per kind);
# signing material that must never be committed lives in signing/ (git-ignored).
APPSTORE_PROFILE      ?= signing/CSVandMe_AppStore.provisionprofile
APPSTORE_APP_IDENTITY ?= Apple Distribution
APPSTORE_PKG_IDENTITY ?= 3rd Party Mac Developer Installer
DEVID_IDENTITY        ?= Developer ID Application
# Keychain profile created once with `xcrun notarytool store-credentials CSVandMe-notary …`
NOTARY_PROFILE        ?= CSVandMe-notary

# Variant: bundle name, scratch path, bundle ID, display name, environment
BASE_NAME  := CSVandMe
BASE_BUILD := .build
BASE_ID    := $(BUNDLE_ID)
BASE_SHOWN := CSVandMe
BASE_ENV   := CSVANDME_PLUS=0
BASE_ICON  := Resources/Icons/CSVandMe.icns
BASE_SIGN  := $(if $(filter 1,$(SANDBOX)),--entitlements Resources/CSVandMe.entitlements,)

PLUS_NAME  := CSVandMePlus
PLUS_BUILD := .build-plus
PLUS_ID    := $(BUNDLE_ID).plus
PLUS_SHOWN := CSVandMe+
PLUS_ENV   := CSVANDME_PLUS=1
PLUS_ICON  := Resources/Icons/CSVandMePlus.icns
PLUS_SIGN  :=

.PHONY: build app run install build-plus app-plus run-plus install-plus check clean test strings bench bench-baseline \
        appstore release-plus signing-check

# $(1) = BASE or PLUS
define bundle
	scripts/appintents.sh prepare "$(CURDIR)/$($(1)_BUILD)/appintents/app.swiftconstvalues"
	$(BUILD_ENV) $($(1)_ENV) CSVANDME_CONST_VALUES="$(CURDIR)/$($(1)_BUILD)/appintents/app.swiftconstvalues" \
	    swift build -c release --scratch-path $($(1)_BUILD)
	$(if $(filter 1,$(UNIVERSAL)),$(BUILD_ENV) $($(1)_ENV) swift build -c release \
	    --triple x86_64-apple-macosx26.0 --scratch-path $($(1)_BUILD)-x86)
	rm -rf "build/$($(1)_NAME).app"
	mkdir -p "build/$($(1)_NAME).app/Contents/MacOS" "build/$($(1)_NAME).app/Contents/Resources"
	$(if $(filter 1,$(UNIVERSAL)),\
	    lipo -create "$($(1)_BUILD)/release/$(PRODUCT)" "$($(1)_BUILD)-x86/release/$(PRODUCT)" \
	        -output "build/$($(1)_NAME).app/Contents/MacOS/$($(1)_NAME)",\
	    cp "$($(1)_BUILD)/release/$(PRODUCT)" "build/$($(1)_NAME).app/Contents/MacOS/$($(1)_NAME)")
	cp Resources/Info.plist "build/$($(1)_NAME).app/Contents/Info.plist"
	$(PLIST) -c "Set :CFBundleExecutable $($(1)_NAME)" \
	         -c "Set :CFBundleVersion $(BUILD_NUMBER)" \
	         -c "Set :CFBundleName $($(1)_NAME)" \
	         -c "Set :CFBundleDisplayName $($(1)_SHOWN)" \
	         -c "Set :CFBundleIdentifier $($(1)_ID)" \
	         -c "Set :NSServices:0:NSPortName $($(1)_NAME)" "build/$($(1)_NAME).app/Contents/Info.plist"
	cp $($(1)_ICON) "build/$($(1)_NAME).app/Contents/Resources/AppIcon.icns"
	cp Resources/PrivacyInfo.xcprivacy "build/$($(1)_NAME).app/Contents/Resources/"
	cp -R Resources/en.lproj Resources/de.lproj Resources/fr.lproj Resources/es.lproj "build/$($(1)_NAME).app/Contents/Resources/"
	cp Resources/Samples/*.csv "build/$($(1)_NAME).app/Contents/Resources/"
	$(BUILD_ENV) xcrun xcstringstool compile Resources/Localizable.xcstrings \
	    --output-directory "build/$($(1)_NAME).app/Contents/Resources"
	$(BUILD_ENV) scripts/appintents.sh extract "$(CURDIR)/$($(1)_BUILD)/appintents/app.swiftconstvalues" \
	    "$($(1)_BUILD)/release/$(PRODUCT)" "build/$($(1)_NAME).app" $(if $(filter PLUS,$(1)),1,0)
	# no extended attributes in the bundle: a com.apple.quarantine flag on a copied resource (icon
	# files saved from a browser) makes App Store Connect reject the upload (ITMS 91109)
	xattr -cr "build/$($(1)_NAME).app"
	codesign --force --sign - $($(1)_SIGN) "build/$($(1)_NAME).app"
endef

# Replaces the installed copy — quits a running instance first, otherwise
# the old binary keeps running and changes seem to have no effect.
define install_bundle
	-osascript -e 'tell application id "$($(1)_ID)" to quit' 2>/dev/null
	rm -rf "$(INSTALL_DIR)/$($(1)_NAME).app"
	cp -R "build/$($(1)_NAME).app" "$(INSTALL_DIR)/$($(1)_NAME).app"
	open "$(INSTALL_DIR)/$($(1)_NAME).app"
endef

build:
	$(BUILD_ENV) $(BASE_ENV) swift build -c release --scratch-path $(BASE_BUILD)

app:
	$(call bundle,BASE)

run: app
	open "build/$(BASE_NAME).app"

install: app
	$(call install_bundle,BASE)

build-plus:
	$(BUILD_ENV) $(PLUS_ENV) swift build -c release --scratch-path $(PLUS_BUILD)

app-plus:
	$(call bundle,PLUS)

run-plus: app-plus
	open "build/$(PLUS_NAME).app"

install-plus: app-plus
	$(call install_bundle,PLUS)

# Build both variants (debug) — code behind `#if WIKIDATA` otherwise rots unnoticed.
check:
	$(BUILD_ENV) $(BASE_ENV) swift build --scratch-path $(BASE_BUILD)
	$(BUILD_ENV) $(PLUS_ENV) swift build --scratch-path $(PLUS_BUILD)

# Update the String Catalog from the source: the compiler emits every localizable
# string with its exact format specifiers (CSVandMe+ build = superset of both variants).
STRINGS_DIR := .build-strings
strings:
	rm -rf $(STRINGS_DIR) && mkdir -p $(STRINGS_DIR)/data  # full rebuild: only compiled files emit strings
	$(BUILD_ENV) $(PLUS_ENV) swift build --scratch-path $(STRINGS_DIR) \
	    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc $(CURDIR)/$(STRINGS_DIR)/data
	python3 scripts/sync-strings.py $(STRINGS_DIR)/data

# Tests only cover CMCore/CMWikidata — identical in both variants.
# Performance regression check against a per-machine baseline (see scripts/bench.sh).
bench: app
	scripts/bench.sh build/$(BASE_NAME).app/Contents/MacOS/$(BASE_NAME)

bench-baseline: app
	BENCH_SAVE=1 scripts/bench.sh build/$(BASE_NAME).app/Contents/MacOS/$(BASE_NAME)

# --- Release targets -------------------------------------------------------------------------

# Lists the signing identities in the keychain and what the release targets expect.
signing-check:
	@security find-identity -v -p codesigning
	@security find-identity -v | grep "Installer" || echo "  (no installer certificate)"
	@echo "expected: $(APPSTORE_APP_IDENTITY)"
	@echo "          $(APPSTORE_PKG_IDENTITY)"
	@echo "          $(DEVID_IDENTITY)"
	@test -f "$(APPSTORE_PROFILE)" && echo "profile:  $(APPSTORE_PROFILE) ✓" || echo "profile:  $(APPSTORE_PROFILE) missing"

# App Store: universal, sandboxed, signed for distribution, packaged as an installer .pkg
# → upload build/CSVandMe-<version>-<build>.pkg with the Transporter app.
appstore: UNIVERSAL := 1
appstore:
	@test -f "$(APPSTORE_PROFILE)" || { echo "missing $(APPSTORE_PROFILE) — see docs/RELEASE.md"; exit 1; }
	$(call bundle,BASE)
	cp "$(APPSTORE_PROFILE)" "build/$(BASE_NAME).app/Contents/embedded.provisionprofile"
	xattr -c "build/$(BASE_NAME).app/Contents/embedded.provisionprofile"
	cp Resources/CSVandMe.entitlements build/appstore.entitlements
	$(PLIST) -c "Add :com.apple.application-identifier string $(TEAM_ID).$(BASE_ID)" \
	         -c "Add :com.apple.developer.team-identifier string $(TEAM_ID)" build/appstore.entitlements
	codesign --force --sign "$(APPSTORE_APP_IDENTITY)" --entitlements build/appstore.entitlements \
	    "build/$(BASE_NAME).app"
	codesign --verify --strict --verbose=2 "build/$(BASE_NAME).app"
	productbuild --component "build/$(BASE_NAME).app" /Applications \
	    --sign "$(APPSTORE_PKG_IDENTITY)" "build/$(BASE_NAME)-$(VERSION)-$(BUILD_NUMBER).pkg"
	@echo "→ build/$(BASE_NAME)-$(VERSION)-$(BUILD_NUMBER).pkg (upload with Transporter)"

# GitHub: CSVandMe+ universal, Developer ID + hardened runtime, in a notarized, stapled DMG
# → attach build/CSVandMePlus-<version>.dmg to a GitHub release.
release-plus: UNIVERSAL := 1
release-plus:
	$(call bundle,PLUS)
	codesign --force --options runtime --timestamp --sign "$(DEVID_IDENTITY)" "build/$(PLUS_NAME).app"
	codesign --verify --strict --verbose=2 "build/$(PLUS_NAME).app"
	rm -rf build/dmg "build/$(PLUS_NAME)-$(VERSION).dmg" && mkdir -p build/dmg
	cp -R "build/$(PLUS_NAME).app" build/dmg/
	ln -s /Applications build/dmg/Applications
	hdiutil create -volname "$(PLUS_SHOWN) $(VERSION)" -srcfolder build/dmg -fs HFS+ -format UDZO \
	    "build/$(PLUS_NAME)-$(VERSION).dmg"
	rm -rf build/dmg
	codesign --force --timestamp --sign "$(DEVID_IDENTITY)" "build/$(PLUS_NAME)-$(VERSION).dmg"
	xcrun notarytool submit "build/$(PLUS_NAME)-$(VERSION).dmg" --keychain-profile "$(NOTARY_PROFILE)" --wait
	xcrun stapler staple "build/$(PLUS_NAME)-$(VERSION).dmg"
	spctl --assess --type open --context context:primary-signature --verbose "build/$(PLUS_NAME)-$(VERSION).dmg"
	@echo "→ build/$(PLUS_NAME)-$(VERSION).dmg (attach to the GitHub release)"

test:
	DEVELOPER_DIR="$(XCODE_DEVELOPER_DIR)" swift test

clean:
	rm -rf .build .build-plus .build-x86 .build-plus-x86 .build-strings build
