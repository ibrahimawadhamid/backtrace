.PHONY: build test app dmg cli install-cli uninstall-cli clean

UNAME := $(shell uname -s)
PREFIX ?= $(HOME)/.local

ifeq ($(UNAME),Darwin)
# The Command Line Tools lack SwiftUI's macro plugins, so prefer a full Xcode
# when one is installed, without changing the system-wide xcode-select choice.
ifneq ($(wildcard /Applications/Xcode.app/Contents/Developer),)
export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
endif
else
# A self-contained binary keeps working when the Swift toolchain changes.
CLI_FLAGS := --static-swift-stdlib
endif

build:
	swift build

test:
	swift test

app:
	./scripts/build-app.sh

dmg:
	./scripts/package-dmg.sh

cli:
	swift build -c release --product backtrace-cli $(CLI_FLAGS)

install-cli: cli
	install -d "$(PREFIX)/bin"
	install -m 0755 "$$(swift build -c release --product backtrace-cli $(CLI_FLAGS) --show-bin-path)/backtrace-cli" "$(PREFIX)/bin/backtrace"
	@echo "Installed $(PREFIX)/bin/backtrace"

uninstall-cli:
	rm -f "$(PREFIX)/bin/backtrace"

clean:
	swift package clean
	rm -rf dist
