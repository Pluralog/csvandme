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

.PHONY: build app run install build-plus app-plus run-plus install-plus check clean test strings bench bench-baseline

# $(1) = BASE or PLUS
define bundle
	scripts/appintents.sh prepare "$(CURDIR)/$($(1)_BUILD)/appintents/app.swiftconstvalues"
	$(BUILD_ENV) $($(1)_ENV) CSVANDME_CONST_VALUES="$(CURDIR)/$($(1)_BUILD)/appintents/app.swiftconstvalues" \
	    swift build -c release --scratch-path $($(1)_BUILD)
	rm -rf "build/$($(1)_NAME).app"
	mkdir -p "build/$($(1)_NAME).app/Contents/MacOS" "build/$($(1)_NAME).app/Contents/Resources"
	cp "$($(1)_BUILD)/release/$(PRODUCT)" "build/$($(1)_NAME).app/Contents/MacOS/$($(1)_NAME)"
	cp Resources/Info.plist "build/$($(1)_NAME).app/Contents/Info.plist"
	$(PLIST) -c "Set :CFBundleExecutable $($(1)_NAME)" \
	         -c "Set :CFBundleName $($(1)_NAME)" \
	         -c "Set :CFBundleDisplayName $($(1)_SHOWN)" \
	         -c "Set :CFBundleIdentifier $($(1)_ID)" \
	         -c "Set :NSServices:0:NSPortName $($(1)_NAME)" "build/$($(1)_NAME).app/Contents/Info.plist"
	cp $($(1)_ICON) "build/$($(1)_NAME).app/Contents/Resources/AppIcon.icns"
	cp -R Resources/en.lproj Resources/de.lproj Resources/fr.lproj Resources/es.lproj "build/$($(1)_NAME).app/Contents/Resources/"
	cp Resources/Samples/*.csv "build/$($(1)_NAME).app/Contents/Resources/"
	$(BUILD_ENV) xcrun xcstringstool compile Resources/Localizable.xcstrings \
	    --output-directory "build/$($(1)_NAME).app/Contents/Resources"
	$(BUILD_ENV) scripts/appintents.sh extract "$(CURDIR)/$($(1)_BUILD)/appintents/app.swiftconstvalues" \
	    "$($(1)_BUILD)/release/$(PRODUCT)" "build/$($(1)_NAME).app" $(if $(filter PLUS,$(1)),1,0)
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

test:
	DEVELOPER_DIR="$(XCODE_DEVELOPER_DIR)" swift test

clean:
	rm -rf .build .build-plus .build-strings build
