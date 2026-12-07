# 64-bit LaserGRBL for Linux (Wine) - build, run, AppImage.
#
#   make build        # PE32+ -> bin/Release/net48/LaserGRBL.exe
#   make run          # build + launch in the dev prefix (~/.wine-lasergrbl64)
#   make appimage     # single-file dist/LaserGRBL-<version>-x86_64.AppImage
#   make prefix       # (re)create the dev prefix: wine-mono, no i386 needed
#   make clean        # build output
#   make distclean    # ... plus NuGet cache and the dev prefix
#
# Extra args:  make run ARGS="--port /dev/ttyUSB0"

CONFIG  ?= Release
OUT     := bin/$(CONFIG)/net48
APP     := $(OUT)/LaserGRBL.exe
PREFIX  ?= $(HOME)/.wine-lasergrbl64
DOTNET  ?= dotnet

export WINEPREFIX := $(PREFIX)
export WINEARCH    := win64

PATCHES := $(sort $(wildcard patches/*.patch))
# Package version: <upstream AssemblyVersion>+linux.<our commits> - the assembly
# version itself is left untouched (see version.sh and README "Versioning").
VERSION := $(shell ./version.sh)

.PHONY: all build run prefix appimage items prepare unpatch clean distclean

all: build

# Upstream sources stay untouched in git: the fixes we need are applied to the
# working tree here, and only for the duration of a build.  `make unpatch`
# (or `git checkout -- ../LaserGRBL`) reverts them.
prepare:
	@echo ">> version $(VERSION)"
	@if git -C .. rev-parse --show-toplevel >/dev/null 2>&1; then \
		for p in $(PATCHES); do \
			if git -C .. apply --check --reverse "$(CURDIR)/$$p" >/dev/null 2>&1; then \
				echo "   patch already applied: $$p"; \
			elif git -C .. apply "$(CURDIR)/$$p"; then \
				echo ">> applied $$p"; \
			else \
				echo "error: cannot apply $$p" >&2; exit 1; \
			fi; \
		done \
	else \
		for p in $(PATCHES); do \
			patch -p1 --forward --batch <"$$p" >/dev/null && echo ">> applied $$p" || echo "   patch already applied: $$p"; \
		done \
	fi

unpatch:
	@for p in $(shell ls -r patches/*.patch 2>/dev/null); do \
		if git -C .. apply --reverse "$(CURDIR)/$$p" 2>/dev/null; then \
			echo "reverted $$p"; \
		else \
			patch -p1 --reverse --batch <"$$p" >/dev/null 2>&1 && echo "reverted $$p (patch)" \
				|| echo "   nothing to revert for $$p"; \
		fi; \
	done
	@rm -f ../LaserGRBL/**/*.rej ../LaserGRBL/**/*.orig 2>/dev/null || true

items: gen-items.py
	python3 gen-items.py

build: prepare items LaserGRBL.Wine.csproj
	$(DOTNET) build LaserGRBL.Wine.csproj -c $(CONFIG)
	# helper next to the app: it references LaserGRBL.exe, which the CLR only
	# probes in the application base directory
	$(DOTNET) build tools/SetGraphicMode/SetGraphicMode.csproj -c $(CONFIG) \
		-p:AppOutputPath=$(CURDIR)/$(OUT) -p:OutputPath=$(CURDIR)/$(OUT)/

run: build
	CONFIG=$(CONFIG) WINEPREFIX=$(PREFIX) ./run.sh $(ARGS)

prefix:
	WINEPREFIX=$(PREFIX) ./setup-prefix.sh

appimage:
	./package-appimage.sh

clean:
	rm -rf bin obj

distclean: clean
	rm -rf packages
	rm -rf $(PREFIX)
