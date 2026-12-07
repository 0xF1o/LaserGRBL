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

.PHONY: all build run prefix appimage items clean distclean

all: build

# File lists come from the legacy ../LaserGRBL/LaserGRBL.csproj
items: gen-items.py
	python3 gen-items.py

build: items LaserGRBL.Wine.csproj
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
