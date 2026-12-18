# SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
# SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
# SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
# SPDX-License-Identifier: Apache-2.0

# Makefile — bank8-ebank (app repo, RS §4.5)
#
# Self-contained dev controls for THIS app. Sources the root .env for
# fleet env, guarantees the dev infra, and uses an ABSOLUTE
# Binary paths are enrollment-recorded (BINPATH-1: captain:binary:{service_type}).
SHELL := /bin/bash

APP_PORT := 3200
RELEASE ?=
PROFILED := build start
PROFILE := $(if $(RELEASE),release,debug)

TREE_ROOT := $(abspath ../..)
GROUP := $(abspath ..)
PLATFORM := $(TREE_ROOT)/sentin8
CLI_DIR := $(TREE_ROOT)/sentin8/sentin8-cli
ROOT_ENV := $(TREE_ROOT)/.env
CLI_BIN := $(firstword $(wildcard $(CLI_DIR)/target/$(PROFILE)/sentin8-cli))
ifeq ($(CLI_BIN),)
CLI_BIN := $(shell command -v sentin8-cli 2>/dev/null)
endif
CLI_RUN = $(if $(CLI_BIN),$(CLI_BIN),cargo run $(RELEASE) --quiet --manifest-path $(CLI_DIR)/Cargo.toml --bin sentin8-cli --)


# Backend deps before the dev server is useful (BFF pattern — tokens never
# reach the client; RS §4.5.5).
APP_PIN := sentin8:acme,sentin8:auth,sentin8:proxy,sentin8:bus,sentin8:sys,sentin8:bff,sentin8:web

# Catalog-path hardening (RS §4.5.1): make every root-.env CATALOG_PATHS
# entry absolute (they are TREE_ROOT-relative in .env.example), then append
# this group's own catalog.json when it is missing.
define catalog_fix
if [ -n "$$SENTIN8_CAPTAIN_CATALOG_PATHS" ]; then \
	ABS=""; oldIFS=$$IFS; IFS=','; \
	for p in $$SENTIN8_CAPTAIN_CATALOG_PATHS; do \
		case "$$p" in /*) ABS="$$ABS$$p," ;; *) ABS="$$ABS$(TREE_ROOT)/$$p," ;; esac; \
	done; IFS=$$oldIFS; \
	export SENTIN8_CAPTAIN_CATALOG_PATHS="$${ABS%,}"; \
fi; \
if [ -f "$(GROUP)/catalog.json" ]; then \
	export SENTIN8_CAPTAIN_CATALOG_PATHS="$${SENTIN8_CAPTAIN_CATALOG_PATHS:+$$SENTIN8_CAPTAIN_CATALOG_PATHS,}$(GROUP)/catalog.json"; \
fi
endef
# Infra guarantee (RS §4.5.1-5): PG 18 + Valkey are HARD deps for most of
# the fleet (RS §5.1). When the platform group's compose stack is down,
# `start` brings it up and waits for accept-connections (bounded).
define infra_check
INFRA_OK=""; \
for p in 5432 6379; do (echo > /dev/tcp/127.0.0.1/$$p) 2>/dev/null && INFRA_OK="$$INFRA_OK$$p"; done; \
INFRA_UP=$$(case "$$INFRA_OK" in *5432*6379*) echo yes;; *) echo no;; esac); \
if [ "$$INFRA_UP" != "yes" ]; then \
	echo "→ dev infra down — starting PG 18 + Valkey (RS §2.2.1)"; \
	docker compose -f $(PLATFORM)/docker-compose.yml up -d >/dev/null || exit 1; \
	for i in $$(seq 1 30); do \
		pg=vk=0; (echo > /dev/tcp/127.0.0.1/5432) 2>/dev/null && pg=1; (echo > /dev/tcp/127.0.0.1/6379) 2>/dev/null && vk=1; n=$$((pg+vk)); \
		[ "$$n" -ge 2 ] && break; \
		sleep 1; \
	done; \
fi
endef
.PHONY: help build run start test test-integration lint pub-get format format-check check clean \
	brand-android brand-check build-apk build-aab sign-prep test-android install-android \
	$(PROFILED:%=%-release) $(PROFILED:%=%-debug)

help: ## Show this help
	@echo "bank8-ebank (Flutter app)"
	@grep -E '^[a-z-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

build: ## Build the web bundle (version-stamped; copies repo .env into build/web/)
	@BUILD_HASH=$$(git log -1 --format=%cd --date=format:%y%m%d-%H%M 2>/dev/null); \
	flutter build web --release --no-tree-shake-icons --dart-define=SENTIN8_VERSION=$${BUILD_HASH}; \
	if [ -f .env ]; then cp .env build/web/.env; echo "→ copied .env into build/web/"; fi

run: ## Flutter web dev server (port $(APP_PORT))
	@flutter run -d web --web-hostname=0.0.0.0 --web-port=$(APP_PORT)

start: ## Backend deps up (infra + trimmed boot) + Flutter web dev server
	@test -f $(ROOT_ENV) || { echo "ERROR: no root env — create $(ROOT_ENV)" >&2; exit 1; }
	@if [ -z "$(CLI_BIN)" ] && [ ! -f "$(CLI_DIR)/Cargo.toml" ] && ! command -v sentin8-cli >/dev/null 2>&1; then \
		echo "ERROR: sentin8-cli not found — clone the platform group or install it" >&2; exit 1; fi
	set -a; . $(ROOT_ENV); set +a; \
	$(call run_dir_fix); \
	$(call infra_check); \
	if $(CLI_RUN) captain services --no-infra >/dev/null 2>&1; then \
		echo "→ captain running — ensuring auth/bff/web are up"; \
		$(CLI_RUN) captain start sentin8:auth sentin8:bff sentin8:web; \
	else \
		echo "→ captain down — trimmed backend boot"; \
		export SENTIN8_SERVICES="$(APP_PIN)"; \
		$(CLI_RUN) captain start; \
	fi; \
	flutter run -d web --web-hostname=0.0.0.0 --web-port=$(APP_PORT)

test: ## Flutter unit/widget tests
	@flutter test

test-integration: ## Integration tests (integration_test/)
	@flutter test integration_test

lint: ## flutter analyze
	@flutter analyze

pub-get: ## flutter pub get
	@flutter pub get

format: ## dart format
	@dart format lib/ test/

format-check: ## dart format --set-exit-if-changed
	@dart format --set-exit-if-changed lib/ test/

check: lint test ## lint + tests

# ── Android application (APP-1) ─────────────────────────────────────────────
#
# The application identifier, name, launcher icon and splash come from the
# brand document (`brand/ebank.json`). `brand-android` renders every place the
# identity is carried from that one document; the generated files are
# committed, so a plain build never needs the script to have run.
#
# Two build types, one identity: `release` is signed from the environment
# (`ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
# `ANDROID_KEY_PASSWORD`) and FAILS rather than shipping a debug-signed release
# under a bank's application id. `sign-prep` decodes a base64 keystore into
# `android/app/release.jks` (git-ignored) for the local path.
brand-android: ## Re-render the Android identity from brand/ebank.json
	@python3 tool/brand_identity.py

brand-check: ## Fail when the Android identity has drifted from the brand document
	@set -e; \
	before=$$(git status --porcelain -- android lib/brand_identity.g.dart pubspec.yaml); \
	python3 tool/brand_identity.py >/dev/null; \
	after=$$(git status --porcelain -- android lib/brand_identity.g.dart pubspec.yaml); \
	if [ "$$before" != "$$after" ]; then \
		echo "ERROR: the Android identity drifted from brand/ebank.json - run make brand-android and commit" >&2; \
		exit 1; \
	fi; \
	echo "brand identity in sync with brand/ebank.json"

sign-prep: ## Decode ANDROID_KEYSTORE_BASE64 into android/app/release.jks
	@test -n "$$ANDROID_KEYSTORE_BASE64" || { \
		echo "ERROR: ANDROID_KEYSTORE_BASE64 is unset - release signing is deployment data, never committed" >&2; \
		exit 1; \
	}
	@printf '%s' "$$ANDROID_KEYSTORE_BASE64" | base64 -d > android/app/release.jks
	@chmod 600 android/app/release.jks
	@echo "→ wrote android/app/release.jks (git-ignored)"

build-apk: ## Android debug APK (installable on a device; same application id)
	@test -f "$(ROOT_ENV)" && set -a && . "$(ROOT_ENV)" && set +a || true; \
	flutter build apk --debug --build-name=$$(cat VERSION 2>/dev/null || echo 1.0.0)

build-aab: ## Android release App Bundle (needs the signing environment)
	@test -n "$$ANDROID_KEYSTORE_PATH$$ANDROID_KEYSTORE_FILE" || { \
		echo "ERROR: no release keystore - set ANDROID_KEYSTORE_PATH (or run make sign-prep with ANDROID_KEYSTORE_BASE64)" >&2; \
		echo "       A release build is never signed with the debug key." >&2; \
		exit 1; \
	}
	@set -a; [ -f "$(ROOT_ENV)" ] && . "$(ROOT_ENV)"; set +a; \
	flutter build appbundle --release --build-name=$$(cat VERSION 2>/dev/null || echo 1.0.0)

install-android: ## Install the debug APK on the attached device
	@command -v adb >/dev/null 2>&1 || { echo "ERROR: adb not found in PATH (Android SDK platform-tools)" >&2; exit 1; }
	@flutter install -d $$(adb devices | awk 'NR>1 && $$2=="device" {print $$1; exit}')

# The device harness. The MECHANICS (device discovery, reachability, port
# forward, runner resolution, artefacts) live in the shared engine
# (`@sentin8/e2e-engine/android`); this target is the app's own leg of it, run
# by the e2e suites through `scripts/android-e2e.mjs` in `bank8-e2e` and
# `loon8-e2e`. Driving it directly needs an instance origin:
#
#   make test-android E2E_APP_ORIGIN=https://<instance-host>
#
# `E2E_ANDROID_DRIVER=integration` runs the legacy widget-tree leg.
test-android: ## Android device harness (Patrol by default; E2E_APP_ORIGIN required)
	@test -n "$(E2E_APP_ORIGIN)" || { \
		echo "ERROR: E2E_APP_ORIGIN is unset - the instance origin is deployment data, never hardcoded" >&2; \
		exit 1; \
	}
	@command -v patrol >/dev/null 2>&1 || { \
		echo "ERROR: patrol CLI not found (dart pub global activate patrol_cli)" >&2; \
		exit 1; \
	}
	@set -a; [ -f "$(ROOT_ENV)" ] && . "$(ROOT_ENV)"; set +a; \
	if [ "$${E2E_ANDROID_DRIVER:-patrol}" = "integration" ]; then \
		flutter test integration_test/e2e_android_test.dart -d $$(adb devices | awk 'NR>1 && $$2=="device" {print $$1; exit}') \
			--dart-define=E2E_APP_ORIGIN=$(E2E_APP_ORIGIN) \
			$${E2E_EXPECT_REACHABLE:+--dart-define=E2E_EXPECT_REACHABLE=1}; \
	else \
		patrol test -t patrol_test/e2e_android_test.dart \
			-d $$(adb devices | awk 'NR>1 && $$2=="device" {print $$1; exit}') \
			--dart-define=E2E_APP_ORIGIN=$(E2E_APP_ORIGIN) \
			$${E2E_EXPECT_REACHABLE:+--dart-define=E2E_EXPECT_REACHABLE=1}; \
	fi

clean: ## flutter clean
	@flutter clean
	@rm -rf build/
	@rm -rf .run .run/logs .tmp
	@rm -f android/app/release.jks
# Profile wrappers — make foo-release == RELEASE=--release make foo (§4.5).
$(PROFILED:%=%-release):
	@$(MAKE) --no-print-directory RELEASE=--release $(patsubst %-release,%,$@)

$(PROFILED:%=%-debug):
	@$(MAKE) --no-print-directory RELEASE= $(patsubst %-debug,%,$@)
