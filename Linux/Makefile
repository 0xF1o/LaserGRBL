# 64-bit LaserGRBL for Linux (Wine) - the supported artefact is the AppImage.
#
#   make               # = make appimage -> dist/LaserGRBL-<version>-x86_64.AppImage
#   make appimage      # single-file AppImage (bundles Wine 10 + wine-mono)
#   make run           # build + run the AppImage
#   make build         # internal: PE32+ -> bin/Release/net48/LaserGRBL.exe (packaging)
#   make run-dev       # internal/diagnostic: bare exe with system Wine (>= 10!)
#   make prefix        # internal: (re)create the dev prefix
#   make clean         # build output
#   make distclean     # ... plus NuGet cache and the dev prefix
#
# Always use the AppImage to run the app: the bundled Wine 10 is required for
# the 64-bit serial layer. A system Wine < 10 crashes on connect.
#
# Extra args:  make run ARGS="--port /dev/ttyUSB0"

CONFIG  ?= Release
OUT     := bin/$(CONFIG)/net48
APP     := $(OUT)/LaserGRBL.exe
PREFIX  ?= $(HOME)/.wine-lasergrbl64
DOTNET  ?= dotnet

export WINEPREFIX := $(PREFIX)
export WINEARCH    := win64

# Package version: <upstream AssemblyVersion>+linux.<our commits> - the assembly
# version itself is left untouched (see version.sh and README "Versioning").
VERSION := $(shell ./version.sh)
APPIMAGE := ./dist/LaserGRBL-$(VERSION)-x86_64.AppImage

.PHONY: all build run run-dev prefix appimage items clean distclean

all: appimage

items: gen-items.py
	python3 gen-items.py

build: items LaserGRBL.Wine.csproj
	$(DOTNET) build LaserGRBL.Wine.csproj -c $(CONFIG)
	# helper next to the app: it references LaserGRBL.exe, which the CLR only
	# probes in the application base directory
	$(DOTNET) build tools/SetGraphicMode/SetGraphicMode.csproj -c $(CONFIG) \
		-p:AppOutputPath=$(CURDIR)/$(OUT) -p:OutputPath=$(CURDIR)/$(OUT)/
	# package version next to the app: the in-app update check compares it with
	# the releases of the fork (it never downloads anything, see ForkUpdate.cs)
	printf 'LaserGRBL (Linux AppImage)\nFork build: %s\n' '$(VERSION)' > $(OUT)/VERSION.txt

appimage:
	./package-appimage.sh

run: appimage
	@if $(APPIMAGE) --help >/dev/null 2>&1; then \
		$(APPIMAGE) $(ARGS); \
	else \
		echo ">> FUSE unavailable, using --appimage-extract-and-run"; \
		$(APPIMAGE) --appimage-extract-and-run $(ARGS); \
	fi

run-dev: build
	CONFIG=$(CONFIG) WINEPREFIX=$(PREFIX) ./run.sh $(ARGS)

prefix:
	WINEPREFIX=$(PREFIX) ./setup-prefix.sh

clean:
	rm -rf bin obj

distclean: clean
	rm -rf packages
	rm -rf $(PREFIX)
