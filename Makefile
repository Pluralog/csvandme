APP_NAME   := CSVandMe
BUNDLE_DIR := build/CSVandMe.app
BUNDLE_ID  := de.pluralog.csvandme
# swift test needs XCTest/Testing.framework, which only ships with full Xcode,
# not the Command Line Tools. Override if Xcode.app lives elsewhere.
XCODE_DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer
# Prefer full Xcode for building too when it's installed: some Command Line
# Tools releases ship without the SwiftUI macro plugin.
BUILD_ENV := $(if $(wildcard $(XCODE_DEVELOPER_DIR)),DEVELOPER_DIR="$(XCODE_DEVELOPER_DIR)",)
INSTALL_DIR := /Applications

.PHONY: build app run install clean test

build:
	$(BUILD_ENV) swift build -c release

app: build
	rm -rf "$(BUNDLE_DIR)"
	mkdir -p "$(BUNDLE_DIR)/Contents/MacOS" "$(BUNDLE_DIR)/Contents/Resources"
	cp ".build/release/$(APP_NAME)" "$(BUNDLE_DIR)/Contents/MacOS/$(APP_NAME)"
	cp Resources/Info.plist "$(BUNDLE_DIR)/Contents/Info.plist"
	-cp Resources/AppIcon.icns "$(BUNDLE_DIR)/Contents/Resources/" 2>/dev/null
	cp -R Resources/de.lproj "$(BUNDLE_DIR)/Contents/Resources/"
	codesign --force --deep --sign - "$(BUNDLE_DIR)"

run: app
	open "$(BUNDLE_DIR)"

# Replaces the installed copy — quits a running instance first, otherwise
# the old binary keeps running and changes seem to have no effect.
install: app
	-osascript -e 'tell application id "$(BUNDLE_ID)" to quit' 2>/dev/null
	rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	cp -R "$(BUNDLE_DIR)" "$(INSTALL_DIR)/$(APP_NAME).app"
	open "$(INSTALL_DIR)/$(APP_NAME).app"

test:
	DEVELOPER_DIR="$(XCODE_DEVELOPER_DIR)" swift test

clean:
	rm -rf .build build
