.PHONY: help lint lint-fix format check check-project setup-hooks build build-strict build-strict-ios \
	build-catalyst build-macos build-example test test-host catalog-check
.DEFAULT_GOAL := help

# Simulator destination for every xcodebuild target. Override on a machine
# with a different runtime: make test SIM_DESTINATION='platform=iOS Simulator,name=iPhone 17,OS=latest'
SIM_DESTINATION ?= platform=iOS Simulator,name=iPhone 17,OS=26.2

SWIFTLINT_FLAGS ?=

TEAM_PATTERN := DEVELOPMENT_?TEAM(\[[^]]*\])?"? = "?[A-Za-z0-9]

help:
	@echo "Project targets:"
	@echo "  make build            swift build"
	@echo "  make build-strict     swift build with warnings as errors (library + tests, host surface)"
	@echo "  make build-strict-ios xcodebuild with warnings as errors (iOS simulator, UIKit-gated code)"
	@echo "  make build-catalyst   xcodebuild for Mac Catalyst"
	@echo "  make build-macos      xcodebuild for macOS"
	@echo "  make build-example    Build the Example app for the iOS simulator"
	@echo "  make test             xcodebuild test on the iOS simulator (canonical)"
	@echo "  make test-host        swift test (fast, Foundation-only surface)"
	@echo "  make catalog-check    Report catalog presets past or near their shutdown date"
	@echo "  make lint             Run SwiftLint"
	@echo "  make lint-fix         Run SwiftLint --fix"
	@echo "  make format           Run SwiftFormat (modifies files)"
	@echo "  make check            Strict lint + format check (CI gate)"
	@echo "  make check-project    Verify the committed Example project matches XcodeGen's output"
	@echo "  make setup-hooks      Install pre-commit hooks"

lint:
	swiftlint

lint-fix:
	swiftlint --fix

format:
	swiftformat .

# CI passes SWIFTLINT_FLAGS="--reporter github-actions-logging" for inline annotations.
check:
	swiftlint --strict $(SWIFTLINT_FLAGS)
	swiftformat --lint .
	@if grep -Ei '$(TEAM_PATTERN)' Example/SophonExample.xcodeproj/project.pbxproj > /dev/null; then \
		echo "error: Example/SophonExample.xcodeproj carries a DEVELOPMENT_TEAM; keep it empty in the committed project"; exit 1; fi

# Regenerates the Example project in a scratch copy and compares it with the
# committed one. The copy keeps the repository's directory name, because
# XcodeGen names the local package reference after the parent directory.
check-project:
	@command -v xcodegen > /dev/null || { echo "error: xcodegen not found (install: brew bundle)"; exit 1; }
	@scratch=$$(mktemp -d) && repo=$$(basename "$$PWD") && mkdir -p "$$scratch/$$repo" \
		&& cp -R Example "$$scratch/$$repo/Example" \
		&& (cd "$$scratch/$$repo/Example" && xcodegen generate --quiet) \
		&& if diff -q "$$scratch/$$repo/Example/SophonExample.xcodeproj/project.pbxproj" Example/SophonExample.xcodeproj/project.pbxproj > /dev/null; then \
			rm -rf "$$scratch"; echo "Example project matches XcodeGen's output."; \
		else \
			rm -rf "$$scratch"; \
			echo "error: Example/SophonExample.xcodeproj differs from XcodeGen's output; run 'cd Example && xcodegen generate' and commit the result"; exit 1; \
		fi

setup-hooks:
	git config core.hooksPath Scripts/git-hooks
	@echo "Git hooks configured to Scripts/git-hooks/"

build:
	swift build

# Warnings-as-errors ratchet for the library and the test targets (host surface).
build-strict:
	swift build --build-tests -Xswiftc -warnings-as-errors

# The same ratchet on the iOS simulator, which compiles the UIKit-gated code the host build skips.
build-strict-ios:
	xcodebuild build-for-testing -scheme Sophon-Package -destination '$(SIM_DESTINATION)' SWIFT_TREAT_WARNINGS_AS_ERRORS=YES -quiet

build-catalyst:
	xcodebuild build -scheme Sophon-Package -destination 'platform=macOS,variant=Mac Catalyst,arch=arm64' -quiet

build-macos:
	xcodebuild build -scheme Sophon-Package -destination 'generic/platform=macOS,variant=macos' -quiet

build-example:
	xcodebuild build -project Example/SophonExample.xcodeproj -scheme SophonExample -destination '$(SIM_DESTINATION)' CODE_SIGNING_ALLOWED=NO -quiet

# Canonical test run (iOS simulator, exercises the UIKit-gated image encoder).
test:
	xcodebuild test -scheme Sophon-Package -destination '$(SIM_DESTINATION)' -quiet

# Fast host-side run (Foundation-only surface; skips UIKit-gated code).
test-host:
	swift test

# Compares every catalog's lifecycle dates with today's date. Run before a
# release and on a schedule; the ordinary test run never reads the clock.
catalog-check:
	SOPHON_CATALOG_CLOCK=1 swift test --filter CatalogStaleness
