# flauk: one build for every Flutter app and library below this folder.
# Projects are found on each run (tool/flauk.py); `make help` lists what exists.

SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help
MAKEFLAGS += --no-print-directory

# This machine exports a deprecated ANDROID_SDK_HOME that AGP rejects.
unexport ANDROID_SDK_HOME
export ANDROID_USER_HOME ?= $(HOME)/.android-user

FLUTTER    ?= flutter
ADB_SERIAL ?= $(ANDROID_SERIAL)
ADB        := adb $(if $(ADB_SERIAL),-s $(ADB_SERIAL))
DEVICE     := $(if $(ADB_SERIAL),-d $(ADB_SERIAL))
LINUX_ARCH := $(if $(filter aarch64 arm64,$(shell uname -m)),arm64,x64)
TRACK       ?= internal
PLAY_STATUS ?= completed
export TRACK PLAY_STATUS PLAY_KEY

BUNDLETOOL_VERSION := 1.18.1
BUNDLETOOL_SHA256  := 675786493983787ffa11550bdb7c0715679a44e1643f3ff980a529e9c822595c
BUNDLETOOL         := build/tools/bundletool-all-$(BUNDLETOOL_VERSION).jar

BUILD_FLAGS = $(if $(BUILD_NAME),--build-name=$(BUILD_NAME)) $(if $(BUILD_NUMBER),--build-number=$(BUILD_NUMBER))
comma := ,
space := $(eval) $(eval)
platforms_of = $(subst $(space),$(comma),$(strip $(1:%=android-%)))
abi.arm   := armeabi-v7a
abi.arm64 := arm64-v8a
abi.x64   := x86_64

discover := $(shell mkdir -p build && tool/flauk.py mk > build/projects.mk 2>&1 || cat build/projects.mk)
$(if $(discover),$(error $(discover)))
include build/projects.mk
PROJECTS := $(APPS) $(LIBS)

# Defaults a project's own flauk.mk can override (see README).
define defaults
$(1).release  ?= aab
$(1).abis     ?= arm arm64 x64
$(1).github   ?= 1
$(1).tag      ?= v
$(1).notes    ?= $($(1).in_repo)
$(1).prebuild ?=
$(1).store    ?= $(if $(wildcard $($(1).dir)/tool/store/screens_test.dart),$(FLUTTER) test tool/store/screens_test.dart && python3 tool/store/make_listing.py)
$(1).targets  :=
endef
$(foreach p,$(PROJECTS),$(eval $(call defaults,$(p))))
# A flauk.mk says $(this) for its own project, so it never names it.
$(foreach p,$(PROJECTS),$(if $(wildcard $($(p).dir)/flauk.mk),\
	$(eval $(subst $$(this),$(p),$(file <$($(p).dir)/flauk.mk)))))

## Every project

define project_rules
.PHONY: $(1) $(1)-deps $(1)-analyze $(1)-test $(1)-check $(1)-clean
$(1).targets += deps analyze test check clean

$(1):
	@echo "$(1)  $($(1).dir)  $(if $($(1).platforms),[$($(1).platforms)],library)"
	@printf '  make $(1)-%s\n' $$($(1).targets)

$(1)-deps: link
	cd $($(1).pub_dir) && $$(FLUTTER) pub get

$(1)-analyze:
	cd $($(1).dir) && $$(FLUTTER) analyze

$(1)-test:
	$(if $($(1).has_test),cd $($(1).dir) && $$(FLUTTER) test,@echo "$(1): no test/")

# Also checks the flauk libraries it uses, wherever they live.
$(1)-check: $(1)-analyze $(1)-test $(foreach l,$($(1).libs),$(l)-check)

$(1)-clean:
	cd $($(1).dir) && $$(FLUTTER) clean
endef

## Apps

define app_rules
.PHONY: $(1)-run $(1)-release $(1)-store $(1)-keystore $(1)-version
$(1).targets += run release store keystore version

$(1)-run:
	cd $($(1).dir) && $$(FLUTTER) run $$(DEVICE)

$(1)-version:
	@sed -n 's/^version: //p' $($(1).dir)/pubspec.yaml

$(1)-release:
	NAME=$(1) DIR=$($(1).dir) REPO=$($(1).repo) TITLE='$($(1).title)' PACKAGE=$($(1).package) \
	ARTIFACTS='$($(1).release)' ABIS='$(foreach a,$($(1).abis),$(abi.$(a)))' TAG_PREFIX='$($(1).tag)' NOTES='$($(1).notes)' GITHUB=$($(1).github) \
	VERSION=$$(VERSION) DRY_RUN=$$(DRY_RUN) BUILD_NUMBER=$$(BUILD_NUMBER) tool/release.sh

$(1)-store:
	$(if $($(1).store),cd $($(1).dir) && $($(1).store),@echo "$(1): no store images (set .store in its flauk.mk)")

$(1)-keystore:
	tool/keystore.sh $(1)
endef

define android_rules
.PHONY: $(1)-prebuild $(1)-apk $(1)-apks $(1)-aab $(1)-install $(1)-run-apk $(1)-run-aab $(1)-publish $(1)-test-android \
	$(foreach a,arm arm64 x64,$(1)-apk-$(a) $(1)-run-$(a)) $(if $($(1).has_device_test),$(1)-test-device)
$(1).targets += apk apks apk-{arm,arm64,x64} aab install run-apk run-{arm,arm64,x64} run-aab publish test-android \
	$(if $($(1).has_device_test),test-device)

$(1)-prebuild: link
	$(if $($(1).prebuild),cd $($(1).dir) && $($(1).prebuild),@true)

$(1)-apk: $(1)-prebuild
	cd $($(1).dir) && $$(FLUTTER) build apk --release --target-platform $(call platforms_of,$($(1).abis)) $$(BUILD_FLAGS)

$(1)-apks: $(1)-prebuild
	cd $($(1).dir) && $$(FLUTTER) build apk --release --split-per-abi --target-platform $(call platforms_of,$($(1).abis)) $$(BUILD_FLAGS)

$(1)-aab: $(1)-prebuild
	cd $($(1).dir) && $$(FLUTTER) build appbundle --release --target-platform $(call platforms_of,$($(1).abis)) $$(BUILD_FLAGS)

$(1)-run-apk: $(1)-apk
	$$(ADB) install -r $($(1).dir)/build/app/outputs/flutter-apk/app-release.apk
	$$(ADB) shell am start -n $($(1).package)/.MainActivity

# Every connected device, keeping data: `flutter install` uninstalls first.
$(1)-install: $(1)-apk
	devices=$$$$(adb devices | awk 'NR > 1 && $$$$2 == "device" { print $$$$1 }'); \
	[[ -n "$$$$devices" ]] || { echo "no device connected" >&2; exit 1; }; \
	for d in $$$$devices; do adb -s "$$$$d" install -r $($(1).dir)/build/app/outputs/flutter-apk/app-release.apk; done

$(1)-run-aab: $(1)-aab $$(BUNDLETOOL)
	tool/run_aab.sh $(1) $($(1).dir) $($(1).package) $$(BUNDLETOOL) $$(ADB_SERIAL)

# Any failed step stops before the commit, so Play is left unchanged.
$(1)-publish:
	tool/play.sh publish $($(1).package) $($(1).dir)/build/app/outputs/bundle/release/app-release.aab make $(1)-aab

$(1)-test-android:
	$(if $($(1).has_android_test),cd $($(1).dir) && $$(FLUTTER) build apk --config-only && cd android && ./gradlew :app:testDebugUnitTest,@echo "$(1): no android/app/src/test")

$(1)-test-device:
	cd $($(1).dir) && $$(FLUTTER) test integration_test $$(DEVICE)
endef

define abi_rules
$(1)-apk-$(2): $(1)-prebuild
	cd $($(1).dir) && $$(FLUTTER) build apk --release --split-per-abi --target-platform android-$(2) $$(BUILD_FLAGS)

$(1)-run-$(2): $(1)-apk-$(2)
	$$(ADB) install -r $($(1).dir)/build/app/outputs/flutter-apk/app-$(abi.$(2))-release.apk
	$$(ADB) shell am start -n $($(1).package)/.MainActivity
endef

define linux_rules
.PHONY: $(1)-linux $(1)-run-linux
$(1).targets += linux run-linux

$(1)-linux:
	cd $($(1).dir) && $$(FLUTTER) build linux --release $$(BUILD_FLAGS)

$(1)-run-linux: $(1)-linux
	$($(1).dir)/build/linux/$(LINUX_ARCH)/release/bundle/$($(1).bin)
endef

define web_rules
.PHONY: $(1)-web
$(1).targets += web

$(1)-web:
	cd $($(1).dir) && $$(FLUTTER) build web --release $$(BUILD_FLAGS)
endef

$(foreach p,$(PROJECTS),$(eval $(call project_rules,$(p))))
$(foreach p,$(APPS),$(eval $(call app_rules,$(p))))
$(foreach p,$(APPS),$(if $(filter android,$($(p).platforms)),\
	$(eval $(call android_rules,$(p)))$(foreach a,arm arm64 x64,$(eval $(call abi_rules,$(p),$(a))))))
$(foreach p,$(APPS),$(if $(filter linux,$($(p).platforms)),$(eval $(call linux_rules,$(p)))))
$(foreach p,$(APPS),$(if $(filter web,$($(p).platforms)),$(eval $(call web_rules,$(p)))))

## Whole checkout

.PHONY: help list link deps analyze test check clean keystore doctor gradle-sync

help:
	@echo "make list                    every project found below this folder"
	@echo "make <project>               the targets of one project"
	@echo "make deps | analyze | test | check | clean   on every project"
	@echo "make link                    point apps at the local libraries (pubspec_overrides.yaml)"
	@echo "make keystore                create the shared upload key, signing/default.properties (once)"
	@echo "make gradle-sync             copy flauk's settings.gradle.kts and Gradle wrapper into every Android app"
	@echo "make doctor                  check tools, signing and Gradle drift"
	@echo
	@echo "apps: $(APPS)"
	@echo "libs: $(LIBS)"
	@echo
	@echo "make <app>-release VERSION=x.y.z [DRY_RUN=1] [PLAY_KEY=<key.json> | BUILD_NUMBER=n]"
	@echo "make <app>-publish PLAY_KEY=<key.json> [TRACK=internal] [PLAY_STATUS=completed|draft]"
	@echo "ADB_SERIAL=<serial> (default \$$ANDROID_SERIAL) selects the device"

list:
	@tool/flauk.py list

link:
	@tool/flauk.py link

deps: link
	@for d in $(sort $(foreach p,$(PROJECTS),$($(p).pub_dir))); do echo "== $$d"; (cd $$d && $(FLUTTER) pub get); done

analyze: $(PROJECTS:%=%-analyze)
test: $(PROJECTS:%=%-test)
check: analyze test
clean: $(PROJECTS:%=%-clean)

keystore:
	tool/keystore.sh

gradle-sync:
	@for p in $(foreach p,$(APPS),$(if $(filter android,$($(p).platforms)),$($(p).dir))); do \
	  cp android/app-settings.gradle.kts $$p/android/settings.gradle.kts; \
	  cp android/gradle-wrapper.properties $$p/android/gradle/wrapper/gradle-wrapper.properties; echo "synced $$p"; done

doctor:
	@tool/doctor.sh $(foreach p,$(APPS),$(p):$($(p).dir))

$(BUNDLETOOL):
	mkdir -p $(dir $@)
	curl -fL -o $@.tmp https://github.com/google/bundletool/releases/download/$(BUNDLETOOL_VERSION)/bundletool-all-$(BUNDLETOOL_VERSION).jar
	echo "$(BUNDLETOOL_SHA256)  $@.tmp" | sha256sum -c -
	mv $@.tmp $@
