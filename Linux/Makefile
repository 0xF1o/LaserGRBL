# Build & run the original WinForms LaserGRBL on Linux under Wine.
#
#   make build          # dotnet build (net48, PE32, reference assemblies via NuGet)
#   make run            # build + launch (creates the prefix on first use)
#   make run ARGS="--port /dev/ttyUSB0"
#   make prefix         # (re)create the Wine prefix: wine-mono + native gdiplus
#   make clean          # remove build output
#   make distclean      # ... plus the NuGet cache and the Wine prefix
#
# Everything is produced inside this directory; ../../LaserGRBL is untouched.

CONFIG  ?= Release
PREFIX  ?= $(HOME)/.wine-lasergrbl
OUT     := bin/x86/$(CONFIG)/net48
APP     := $(OUT)/LaserGRBL.exe
OUT64   := bin/x64/$(CONFIG)/net48
DOTNET  ?= dotnet

export WINEPREFIX := $(PREFIX)
export WINEARCH    := win32

.PHONY: all build build64 run prefix items clean distclean

all: build

# File lists come from the legacy ../../LaserGRBL/LaserGRBL.csproj
items: gen-items.py
	python3 gen-items.py

build: items LaserGRBL.Wine.csproj
	$(DOTNET) build LaserGRBL.Wine.csproj -c $(CONFIG) -p:OutputPath=$(OUT)/

# PE32+ / 64-bit build: needed for the 32-bit-only limitations (centerline
# tracing) and for the wine64-only AppImage.
build64: items LaserGRBL.Wine.csproj
	$(DOTNET) build LaserGRBL.Wine.csproj -c $(CONFIG) -p:PlatformTarget=x64 \
		-p:BaseIntermediateOutputPath=obj/x64/ -p:OutputPath=$(OUT64)/

run: build
	CONFIG=$(CONFIG) WINEARCH=win32 WINEPREFIX=$(PREFIX) ./run.sh $(ARGS)

prefix:
	WINEPREFIX=$(PREFIX) WINEARCH=win32 ./setup-prefix.sh

clean:
	rm -rf bin obj

distclean: clean
	rm -rf packages
	rm -rf $(PREFIX)
