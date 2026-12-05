# Builds the RedDV Codec2 plugin for Linux and Windows (cross-compiled with MinGW-w64).
# libcodec2 is built from ../vendor/codec2 (an unaltered copy of release 1.2.0) with its own
# CMake build, as a static library, then linked into one self-contained executable per platform.
#
#   make              both builds, plus the plugin folder in dist/codec2
#   make linux        Linux build only
#   make windows      Windows build only
#   make test         protocol and codec tests against the Linux build
#   make test-windows protocol and codec tests against the Windows build, under wine
#   make zip          dist/codec2-<version>.zip, ready to unpack into <RedDV install>\plugins,
#                     and dist/codec2-<version>-src.zip, the complete corresponding source
#   make deb          dist/reddv-plugin-codec2_<deb version>_amd64.deb, which installs the
#                     Linux build in /opt/reddv/plugins/codec2 for every user of the PC
#   make installer    dist/reddv-plugin-codec2-<version>-setup.exe, the Windows installer (needs makensis)
#
# Both plugins share one version, in ../VERSION. A release is tagged vX.Y.Z (see ../README.md);
# CI sets VERSION (and DEB_VERSION) from the tag.

VERSION     ?= $(shell cat ../VERSION)
DEB_REV     ?= 1
DEB_VERSION ?= $(VERSION)-$(DEB_REV)
VENDOR      ?= VK2AMV
MAINTAINER  ?= VK2AMV <vk2amv@harveylabs.net>
SOURCE_URL  ?= https://github.com/vk2amv/reddv-codec-plugins

CODEC2      := ../vendor/codec2
PLUGIN_SRC  := src/main.cpp src/c2_codec.cpp
HEADERS     := $(wildcard src/*.h)

# Reproducible builds: no build paths in the binaries, file times from the last commit.
TOP               := $(abspath ..)
REPRO             := -ffile-prefix-map=$(TOP)/=
SOURCE_DATE_EPOCH ?= $(shell git log -1 --format=%ct 2>/dev/null || date +%s)
export SOURCE_DATE_EPOCH

DEFS     := -DPLUGIN_VERSION='"$(VERSION)"' -DPLUGIN_VENDOR='"$(VENDOR)"' -DPLUGIN_SOURCE='"$(SOURCE_URL)"'
CXXFLAGS := -std=c++17 -O2 -Wall -Isrc -I$(CODEC2)/src $(REPRO) $(DEFS)

CXX_LINUX   ?= g++
CXX_WINDOWS ?= x86_64-w64-mingw32-g++-posix

BUILD := build
DIST  := dist/codec2

C2_OPTS := -DBUILD_SHARED_LIBS=OFF -DCMAKE_BUILD_TYPE=Release -DLPCNET=OFF -DUNITTEST=OFF \
           -DCMAKE_C_FLAGS='$(REPRO)'

.PHONY: all linux windows dist test test-windows zip deb installer test-installer clean FORCE

# Rebuild the executables when VERSION, VENDOR or SOURCE_URL change: they are compiled in.
STAMP := $(BUILD)/build-settings
$(STAMP): FORCE
	@mkdir -p $(BUILD)
	@printf '%s\n' "$(VERSION) $(VENDOR) $(SOURCE_URL)" | cmp -s - $@ || \
	    printf '%s\n' "$(VERSION) $(VENDOR) $(SOURCE_URL)" > $@

all: dist

linux: $(BUILD)/linux/reddv-codec2
windows: $(BUILD)/windows/reddv-codec2.exe

# libcodec2 (static), one CMake build per platform.
$(BUILD)/codec2-linux/src/libcodec2.a:
	cmake -S $(CODEC2) -B $(BUILD)/codec2-linux $(C2_OPTS) >/dev/null
	cmake --build $(BUILD)/codec2-linux --target codec2 -j

$(BUILD)/codec2-windows/src/libcodec2.a:
	cmake -S $(CODEC2) -B $(BUILD)/codec2-windows $(C2_OPTS) -DCMAKE_TOOLCHAIN_FILE=$(CURDIR)/mingw-w64.cmake >/dev/null
	cmake --build $(BUILD)/codec2-windows --target codec2 -j

# Fully static on Linux too, so one build runs on every Debian and Ubuntu release.
$(BUILD)/linux/reddv-codec2: $(PLUGIN_SRC) $(HEADERS) $(BUILD)/codec2-linux/src/libcodec2.a $(STAMP)
	@mkdir -p $(dir $@)
	$(CXX_LINUX) $(CXXFLAGS) -I$(BUILD)/codec2-linux -o $@ $(PLUGIN_SRC) \
	    $(BUILD)/codec2-linux/src/libcodec2.a -lm -static -Wl,--wrap=codec2_rand

$(BUILD)/windows/reddv-codec2.exe: $(PLUGIN_SRC) $(HEADERS) $(BUILD)/codec2-windows/src/libcodec2.a $(STAMP)
	@mkdir -p $(dir $@)
	$(CXX_WINDOWS) $(CXXFLAGS) -I$(BUILD)/codec2-windows -o $@ $(PLUGIN_SRC) \
	    $(BUILD)/codec2-windows/src/libcodec2.a -static -s -Wl,--wrap=codec2_rand

dist: linux windows
	@mkdir -p $(DIST)
	cp $(BUILD)/linux/reddv-codec2 $(BUILD)/windows/reddv-codec2.exe $(DIST)/
	cp reddv-plugin.json LICENSE README.md $(DIST)/
	cp $(CODEC2)/README.md $(DIST)/README-codec2.md

test: linux
	python3 tests/check_plugin.py --exe $(BUILD)/linux/reddv-codec2
	python3 tests/check_reference.py --exe $(BUILD)/linux/reddv-codec2 --codec2 $(CODEC2) --build $(BUILD)/codec2-linux

test-windows: windows
	python3 tests/check_plugin.py --exe $(BUILD)/windows/reddv-codec2.exe --runner wine
	python3 tests/check_reference.py --exe $(BUILD)/windows/reddv-codec2.exe --runner wine --codec2 $(CODEC2) --build $(BUILD)/codec2-windows

zip: dist
	cd dist && rm -f codec2-$(VERSION).zip && zip -qr codec2-$(VERSION).zip codec2
	rm -f dist/codec2-$(VERSION)-src.zip
	cd .. && zip -qr codec2-plugin/dist/codec2-$(VERSION)-src.zip README.md VERSION LICENSE PLUGIN-PROTOCOL.md \
	    codec2-plugin/Makefile codec2-plugin/mingw-w64.cmake codec2-plugin/README.md codec2-plugin/LICENSE \
	    codec2-plugin/reddv-plugin.json codec2-plugin/src codec2-plugin/tests codec2-plugin/packaging \
	    installer vendor/README.md vendor/codec2

# Debian package, one build for every distribution (the binary is static). RedDV's own package
# installs to /opt/reddv and looks for plugins for every user in the plugins folder beside the
# executable, so the plugin goes in /opt/reddv/plugins/<id>.
DEB_NAME := reddv-plugin-codec2
DEB_ROOT := build/deb/reddv-plugin-codec2
DEB_FILE := dist/$(DEB_NAME)_$(DEB_VERSION)_amd64.deb
PLUGINS  := /opt/reddv/plugins/codec2
DOCS     := /usr/share/doc/$(DEB_NAME)

deb: linux
	rm -rf build/deb/reddv-plugin-codec2
	install -d $(DEB_ROOT)/DEBIAN $(DEB_ROOT)$(PLUGINS) $(DEB_ROOT)$(DOCS)
	install -s -m 755 $(BUILD)/linux/reddv-codec2 $(DEB_ROOT)$(PLUGINS)/
	install -m 644 reddv-plugin.json $(DEB_ROOT)$(PLUGINS)/
	install -m 644 README.md $(DEB_ROOT)$(DOCS)/
	install -m 644 $(CODEC2)/README.md $(DEB_ROOT)$(DOCS)/README-codec2.md
	sed -e 's|@VERSION@|$(VERSION)|g' -e 's|@SOURCE_URL@|$(SOURCE_URL)|g' \
	    packaging/copyright > $(DEB_ROOT)$(DOCS)/copyright
	sed -e 's|@PACKAGE@|$(DEB_NAME)|' -e 's|@VERSION@|$(DEB_VERSION)|' \
	    -e 's|@MAINTAINER@|$(MAINTAINER)|' -e 's|@HOMEPAGE@|$(SOURCE_URL)|' \
	    -e "s|@SIZE@|$$(du -sk --apparent-size --exclude=DEBIAN $(DEB_ROOT) | cut -f1)|" \
	    packaging/control > $(DEB_ROOT)/DEBIAN/control
	@mkdir -p dist
	dpkg-deb --root-owner-group -Zxz --build $(DEB_ROOT) $(DEB_FILE)

# Windows installer (NSIS), from the shared script in ../installer. Installs into RedDV's
# plugins folder for every user; see ../installer/reddv-plugin.nsi.
INST_NAME  := reddv-plugin-codec2
INST_STAGE := build/installer/codec2
INST_FILE  := dist/$(INST_NAME)-$(VERSION)-setup.exe
VERSION_NUM = $(shell v=$$(echo '$(VERSION)' | sed 's/[^0-9.].*//'); echo "$$v.0.0.0" | cut -d. -f1-4)

installer: windows
	rm -rf build/installer
	install -d $(INST_STAGE)
	install -m 644 $(BUILD)/windows/reddv-codec2.exe reddv-plugin.json README.md $(INST_STAGE)/
	install -m 644 LICENSE $(INST_STAGE)/LICENSE.txt
	install -m 644 $(CODEC2)/README.md $(INST_STAGE)/README-codec2.md
	@mkdir -p dist
	makensis -V2 -NOCD -INPUTCHARSET UTF8 \
	    -DPLUGIN_ID=codec2 -DPLUGIN_NAME="RedDV Codec2 plugin" -DPLUGIN_EXE=reddv-codec2.exe \
	    -DVERSION=$(VERSION) -DVERSION_NUM=$(VERSION_NUM) -DPUBLISHER="$(VENDOR)" -DURL=$(SOURCE_URL) \
	    -DSTAGE=$(INST_STAGE) -DLICENSE_FILE=LICENSE -DOUTFILE=$(INST_FILE) ../installer/reddv-plugin.nsi

test-installer: installer
	../installer/test-installer.sh $(INST_FILE) codec2 reddv-codec2.exe

clean:
	rm -rf $(BUILD) dist
