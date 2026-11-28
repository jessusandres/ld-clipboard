APP_NAME := LDClipboard
BUNDLE_NAME := Clipboard
BUNDLE_EXECUTABLE := Clipboard
APP_OUTPUT_DIR := output
APP_BUNDLE := $(APP_OUTPUT_DIR)/$(BUNDLE_NAME).app
LEGACY_APP_BUNDLE := $(APP_OUTPUT_DIR)/$(APP_NAME).app
PACKAGE_WORK_DIR = $(SWIFT_BUILD_DIR)/packaging
ICON_CATALOG_DIR = $(PACKAGE_WORK_DIR)/AppIcon.xcassets
ICON_APPICONSET_DIR = $(ICON_CATALOG_DIR)/AppIcon.appiconset
ICON_COMPILE_DIR = $(PACKAGE_WORK_DIR)/AppIcon-compiled
ICON_PNGS := $(wildcard Resources/AppIcon.iconset/*.png)
DISTRIBUTION_ARCHIVE := $(APP_OUTPUT_DIR)/$(BUNDLE_NAME).zip
STRIP_LOCAL_SYMBOLS ?= YES
SYMBOLS_BUNDLE := $(APP_OUTPUT_DIR)/symbols/$(BUNDLE_NAME).dSYM
BUNDLE_IDENTIFIER := com.asger.ldclipboard
BUNDLE_VERSION ?= $(shell date -u +%Y%m%d.%H%M%S)
BUNDLE_VERSION_CONFIG := $(if $(filter command line environment,$(origin BUNDLE_VERSION)),$(BUNDLE_VERSION),automatic)
BUNDLE_CONFIG = $(PACKAGE_WORK_DIR)/bundle-config
CODESIGN_IDENTITY ?= -
LOCAL_REQUIREMENTS_FILE := Resources/LDClipboard.requirements
LOCAL_APPLICATIONS_DIR := $(HOME)/Applications
SYSTEM_APPLICATIONS_DIR := /Applications
SWIFT_BUILD_DIR := .swift-build
RELEASE_BINARY := $(SWIFT_BUILD_DIR)/release/$(APP_NAME)
XCODE_PROJECT := LDClipboard.xcodeproj
XCODE_DERIVED_DATA := .xcode-build
XCODE_DEBUG_APP := $(XCODE_DERIVED_DATA)/Build/Products/Debug/$(APP_NAME).app
LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
CLANG_MODULE_CACHE := $(CURDIR)/$(SWIFT_BUILD_DIR)/clang-module-cache
SWIFT := CLANG_MODULE_CACHE_PATH="$(CLANG_MODULE_CACHE)" swift

.DEFAULT_GOAL := help
.PHONY: help run build test clean icon app dist FORCE install-local install ensure-user reset-accessibility xcode xcode-build xcode-test

help:
	@echo "Targets:"
	@echo "  make run            Compila y abre la variante local aislada de Xcode."
	@echo "  make build          Compila en modo release."
	@echo "  make test           Ejecuta las pruebas."
	@echo "  make icon           Empaqueta las variantes PNG del icono en AppIcon.icns."
	@echo "  make app            Crea output/Clipboard.app con requisito TCC estable."
	@echo "  make dist           Verifica la firma y archiva únicamente Clipboard.app."
	@echo "  make install-local  Instala la app en ~/Applications."
	@echo "  make install        Migra e instala la app en /Applications."

	@echo "  make reset-accessibility  Restablece Accesibilidad y abre su panel de configuración."
	@echo "  make xcode          Abre el proyecto de aplicación en Xcode."
	@echo "  make xcode-build    Compila el target de Xcode como una app .app."
	@echo "  make xcode-test     Ejecuta las pruebas desde Xcode."
	@echo "  make clean          Elimina artefactos locales de compilación."

run: xcode-build
	open "$(XCODE_DEBUG_APP)"

build:
	$(SWIFT) build --scratch-path "$(SWIFT_BUILD_DIR)" -c release

test:
	$(SWIFT) test --scratch-path "$(SWIFT_BUILD_DIR)"

icon: Resources/AppIcon.icns

Resources/AppIcon.icns: Resources/AppIcon.svg Resources/AppIconContents.json $(ICON_PNGS)
	rm -rf "$(ICON_CATALOG_DIR)" "$(ICON_COMPILE_DIR)"
	mkdir -p "$(ICON_APPICONSET_DIR)" "$(ICON_COMPILE_DIR)"
	cp Resources/AppIcon.iconset/*.png "$(ICON_APPICONSET_DIR)"
	cp Resources/AppIconContents.json "$(ICON_APPICONSET_DIR)/Contents.json"
	xcrun actool "$(ICON_CATALOG_DIR)" --compile "$(ICON_COMPILE_DIR)" --platform macosx --minimum-deployment-target 13.0 --app-icon AppIcon --output-partial-info-plist "$(ICON_COMPILE_DIR)/AppIcon-PartialInfo.plist"
	cp "$(ICON_COMPILE_DIR)/AppIcon.icns" Resources/AppIcon.icns

app: build
	$(MAKE) "$(APP_BUNDLE)"

FORCE:

$(BUNDLE_CONFIG): FORCE
	mkdir -p "$(PACKAGE_WORK_DIR)"
	@printf '%s\n' "$(BUNDLE_IDENTIFIER)" "$(BUNDLE_EXECUTABLE)" "$(CODESIGN_IDENTITY)" "$(BUNDLE_VERSION_CONFIG)" "$(STRIP_LOCAL_SYMBOLS)" > "$@.tmp"
	@cmp -s "$@.tmp" "$@" && rm "$@.tmp" || mv "$@.tmp" "$@"

$(SYMBOLS_BUNDLE): $(RELEASE_BINARY)
	mkdir -p "$(dir $(SYMBOLS_BUNDLE))"
	xcrun dsymutil "$(RELEASE_BINARY)" -o "$@"
	touch "$@"

$(APP_BUNDLE): $(RELEASE_BINARY) $(SYMBOLS_BUNDLE) Resources/Info.plist Resources/AppIcon.icns $(LOCAL_REQUIREMENTS_FILE) Makefile $(BUNDLE_CONFIG)
	rm -rf "$(APP_BUNDLE)" "$(LEGACY_APP_BUNDLE)"
	mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	mkdir -p "$(APP_BUNDLE)/Contents/Resources"
	cp "$(RELEASE_BINARY)" "$(APP_BUNDLE)/Contents/MacOS/$(BUNDLE_EXECUTABLE)"
ifeq ($(STRIP_LOCAL_SYMBOLS),YES)
	xcrun strip -x "$(APP_BUNDLE)/Contents/MacOS/$(BUNDLE_EXECUTABLE)"
endif
	cp Resources/Info.plist "$(APP_BUNDLE)/Contents/Info.plist"
	cp Resources/AppIcon.icns "$(APP_BUNDLE)/Contents/Resources/AppIcon.icns"
	/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $(BUNDLE_EXECUTABLE)" "$(APP_BUNDLE)/Contents/Info.plist"
	/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(BUNDLE_IDENTIFIER)" "$(APP_BUNDLE)/Contents/Info.plist"
	/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Clipboard" "$(APP_BUNDLE)/Contents/Info.plist"
	/usr/libexec/PlistBuddy -c "Set :CFBundleName Clipboard" "$(APP_BUNDLE)/Contents/Info.plist"
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(BUNDLE_VERSION)" "$(APP_BUNDLE)/Contents/Info.plist"
	codesign --force --sign "$(CODESIGN_IDENTITY)" --requirements "$(LOCAL_REQUIREMENTS_FILE)" "$(APP_BUNDLE)"
	codesign --verify --deep --strict "$(APP_BUNDLE)"
	touch "$(APP_BUNDLE)"

dist: app
	$(MAKE) "$(DISTRIBUTION_ARCHIVE)"

$(DISTRIBUTION_ARCHIVE): $(APP_BUNDLE)
	codesign --verify --deep --strict "$(APP_BUNDLE)"
	ditto -c -k --norsrc --noextattr --noqtn --keepParent "$(APP_BUNDLE)" "$@"

install-local: app
	mkdir -p "$(LOCAL_APPLICATIONS_DIR)"
	@"$(LSREGISTER)" -u "$(LOCAL_APPLICATIONS_DIR)/$(APP_NAME).app" >/dev/null 2>&1 || true
	rm -rf "$(LOCAL_APPLICATIONS_DIR)/$(APP_NAME).app" "$(LOCAL_APPLICATIONS_DIR)/$(BUNDLE_NAME).app"
	ditto "$(APP_BUNDLE)" "$(LOCAL_APPLICATIONS_DIR)/$(BUNDLE_NAME).app"
	"$(LSREGISTER)" -f -R -trusted "$(LOCAL_APPLICATIONS_DIR)/$(BUNDLE_NAME).app"
	@echo "Instalada en $(LOCAL_APPLICATIONS_DIR)/$(BUNDLE_NAME).app"

ensure-user:
	@if [ "$$(id -u)" -eq 0 ]; then echo "Ejecuta 'make install' sin sudo."; exit 1; fi

install: ensure-user app
	@pkill -f '^$(SYSTEM_APPLICATIONS_DIR)/(Clipboard|LDClipboard)\.app/Contents/MacOS/(Clipboard|LDClipboard)$$' >/dev/null 2>&1 || true
	@sleep 1
	@"$(LSREGISTER)" -u "$(SYSTEM_APPLICATIONS_DIR)/$(APP_NAME).app" >/dev/null 2>&1 || true
	@"$(LSREGISTER)" -u "$(SYSTEM_APPLICATIONS_DIR)/$(BUNDLE_NAME).app" >/dev/null 2>&1 || true
	rm -rf "$(SYSTEM_APPLICATIONS_DIR)/$(APP_NAME).app" "$(SYSTEM_APPLICATIONS_DIR)/$(BUNDLE_NAME).app"
	ditto "$(APP_BUNDLE)" "$(SYSTEM_APPLICATIONS_DIR)/$(BUNDLE_NAME).app"
	"$(LSREGISTER)" -f -R -trusted "$(SYSTEM_APPLICATIONS_DIR)/$(BUNDLE_NAME).app"
	@echo "Instalada en $(SYSTEM_APPLICATIONS_DIR)/$(BUNDLE_NAME).app"

reset-accessibility:
	zsh Scripts/reset_accessibility.sh

xcode:
	open "$(XCODE_PROJECT)"

xcode-build:
	xcodebuild -project "$(XCODE_PROJECT)" -scheme "$(APP_NAME)" -configuration Debug -derivedDataPath "$(XCODE_DERIVED_DATA)" build

xcode-test:
	xcodebuild -project "$(XCODE_PROJECT)" -scheme "$(APP_NAME)" -configuration Debug -derivedDataPath "$(XCODE_DERIVED_DATA)" test

clean:
	rm -rf $(SWIFT_BUILD_DIR) $(XCODE_DERIVED_DATA) $(APP_OUTPUT_DIR)
