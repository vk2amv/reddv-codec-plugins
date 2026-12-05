# Builds the RedDV IMBE plugin for Linux and Windows (cross-compiled with MinGW-w64).
# The vocoder is built from ../vendor/imbe_vocoder, an unaltered copy of G4KLX's repository.
#
#   make            both builds, plus the plugin folder in dist/g4klx-imbe
#   make linux      Linux build only
#   make windows    Windows build only
#   make test       packing test and protocol checks against the Linux build
#   make test-windows protocol checks against the Windows build, under wine
#   make zip        dist/g4klx-imbe-<version>.zip, ready to unpack into <RedDV install>\plugins,
#                   and dist/g4klx-imbe-<version>-src.zip, the complete corresponding source
#   make deb        dist/reddv-plugin-imbe_<deb version>_amd64.deb, which installs the
#                   Linux build in /opt/reddv/plugins/g4klx-imbe for every user of the PC
#   make installer  dist/reddv-plugin-imbe-<version>-setup.exe, the Windows installer (needs makensis)
#
# Both plugins share one version, in ../VERSION. A release is tagged vX.Y.Z (see ../README.md);
# CI sets VERSION (and DEB_VERSION) from the tag.

VERSION     ?= $(shell cat ../VERSION)
DEB_REV     ?= 1
DEB_VERSION ?= $(VERSION)-$(DEB_REV)
VENDOR      ?= VK2AMV
MAINTAINER  ?= VK2AMV <vk2amv@harveylabs.net>
SOURCE_URL  ?= https://github.com/vk2amv/reddv-codec-plugins

VOCODER     := ../vendor/imbe_vocoder/src/lib
PLUGIN_SRC  := src/main.cpp src/imbe_codec.cpp
VOCODER_SRC := $(filter-out $(VOCODER)/imbe_vocoder_impl.cc,$(wildcard $(VOCODER)/*.cc)) $(VOCODER)/imbe_vocoder_impl.cc
HEADERS     := $(wildcard src/*.h) $(wildcard $(VOCODER)/*.h)

# Reproducible builds: no build paths in the binaries, file times from the last commit.
TOP               := $(abspath ..)
REPRO             := -ffile-prefix-map=$(TOP)/=
SOURCE_DATE_EPOCH ?= $(shell git log -1 --format=%ct 2>/dev/null || date +%s)
export SOURCE_DATE_EPOCH

DEFS     := -DPLUGIN_VERSION='"$(VERSION)"' -DPLUGIN_VENDOR='"$(VENDOR)"' -DPLUGIN_SOURCE='"$(SOURCE_URL)"'
CXXFLAGS := -std=c++17 -O2 -Wall -I$(VOCODER) -Isrc $(REPRO) $(DEFS)

CXX_LINUX   ?= g++
CXX_WINDOWS ?= x86_64-w64-mingw32-g++-posix

BUILD := build
DIST  := dist/g4klx-imbe

.PHONY: all linux windows dist test test-windows zip deb installer test-installer clean FORCE

# Rebuild the executables when VERSION, VENDOR or SOURCE_URL change: they are compiled in.
STAMP := $(BUILD)/build-settings
$(STAMP): FORCE
	@mkdir -p $(BUILD)
	@printf '%s\n' "$(VERSION) $(VENDOR) $(SOURCE_URL)" | cmp -s - $@ || \
	    printf '%s\n' "$(VERSION) $(VENDOR) $(SOURCE_URL)" > $@

all: dist

linux: $(BUILD)/linux/reddv-imbe
windows: $(BUILD)/windows/reddv-imbe.exe

# Fully static on Linux too, so one build runs on every Debian and Ubuntu release.
$(BUILD)/linux/reddv-imbe: $(PLUGIN_SRC) $(VOCODER_SRC) $(HEADERS) $(STAMP)
	@mkdir -p $(dir $@)
	$(CXX_LINUX) $(CXXFLAGS) -o $@ $(PLUGIN_SRC) $(VOCODER_SRC) -static -Wl,--wrap=_Z8rand_genv

$(BUILD)/windows/reddv-imbe.exe: $(PLUGIN_SRC) $(VOCODER_SRC) $(HEADERS) $(STAMP)
	@mkdir -p $(dir $@)
	$(CXX_WINDOWS) $(CXXFLAGS) -o $@ $(PLUGIN_SRC) $(VOCODER_SRC) -static -s -Wl,--wrap=_Z8rand_genv

dist: linux windows
	@mkdir -p $(DIST)
	cp $(BUILD)/linux/reddv-imbe $(BUILD)/windows/reddv-imbe.exe $(DIST)/
	cp reddv-plugin.json LICENSE README.md $(DIST)/
	cp ../vendor/imbe_vocoder/AUTHORS $(DIST)/AUTHORS-imbe_vocoder

$(BUILD)/test_pack: tests/test_pack.cpp src/imbe_codec.cpp $(VOCODER_SRC) $(HEADERS)
	@mkdir -p $(dir $@)
	$(CXX_LINUX) $(CXXFLAGS) -o $@ tests/test_pack.cpp src/imbe_codec.cpp $(VOCODER_SRC) -Wl,--wrap=_Z8rand_genv

test: linux $(BUILD)/test_pack
	$(BUILD)/test_pack
	python3 tests/check_plugin.py --exe $(BUILD)/linux/reddv-imbe

test-windows: windows
	python3 tests/check_plugin.py --exe $(BUILD)/windows/reddv-imbe.exe --runner wine

zip: dist
	cd dist && rm -f g4klx-imbe-$(VERSION).zip && zip -qr g4klx-imbe-$(VERSION).zip g4klx-imbe
	rm -f dist/g4klx-imbe-$(VERSION)-src.zip
	cd .. && zip -qr imbe-plugin/dist/g4klx-imbe-$(VERSION)-src.zip README.md VERSION LICENSE PLUGIN-PROTOCOL.md \
	    imbe-plugin/Makefile imbe-plugin/README.md imbe-plugin/LICENSE imbe-plugin/reddv-plugin.json \
	    imbe-plugin/src imbe-plugin/tests imbe-plugin/packaging installer vendor/README.md vendor/imbe_vocoder

# Debian package, one build for every distribution (the binary is static). RedDV's own package
# installs to /opt/reddv and looks for plugins for every user in the plugins folder beside the
# executable, so the plugin goes in /opt/reddv/plugins/<id>.
DEB_NAME := reddv-plugin-imbe
DEB_ROOT := build/deb/reddv-plugin-imbe
DEB_FILE := dist/$(DEB_NAME)_$(DEB_VERSION)_amd64.deb
PLUGINS  := /opt/reddv/plugins/g4klx-imbe
DOCS     := /usr/share/doc/$(DEB_NAME)

deb: linux
	rm -rf build/deb/reddv-plugin-imbe
	install -d $(DEB_ROOT)/DEBIAN $(DEB_ROOT)$(PLUGINS) $(DEB_ROOT)$(DOCS)
	install -s -m 755 $(BUILD)/linux/reddv-imbe $(DEB_ROOT)$(PLUGINS)/
	install -m 644 reddv-plugin.json $(DEB_ROOT)$(PLUGINS)/
	install -m 644 README.md $(DEB_ROOT)$(DOCS)/
	install -m 644 ../vendor/imbe_vocoder/AUTHORS $(DEB_ROOT)$(DOCS)/AUTHORS-imbe_vocoder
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
INST_NAME  := reddv-plugin-imbe
INST_STAGE := build/installer/g4klx-imbe
INST_FILE  := dist/$(INST_NAME)-$(VERSION)-setup.exe
VERSION_NUM = $(shell v=$$(echo '$(VERSION)' | sed 's/[^0-9.].*//'); echo "$$v.0.0.0" | cut -d. -f1-4)

installer: windows
	rm -rf build/installer
	install -d $(INST_STAGE)
	install -m 644 $(BUILD)/windows/reddv-imbe.exe reddv-plugin.json README.md $(INST_STAGE)/
	install -m 644 LICENSE $(INST_STAGE)/LICENSE.txt
	install -m 644 ../vendor/imbe_vocoder/AUTHORS $(INST_STAGE)/AUTHORS-imbe_vocoder.txt
	@mkdir -p dist
	makensis -V2 -NOCD -INPUTCHARSET UTF8 \
	    -DPLUGIN_ID=g4klx-imbe -DPLUGIN_NAME="RedDV IMBE plugin" -DPLUGIN_EXE=reddv-imbe.exe \
	    -DVERSION=$(VERSION) -DVERSION_NUM=$(VERSION_NUM) -DPUBLISHER="$(VENDOR)" -DURL=$(SOURCE_URL) \
	    -DSTAGE=$(INST_STAGE) -DLICENSE_FILE=LICENSE -DOUTFILE=$(INST_FILE) ../installer/reddv-plugin.nsi

test-installer: installer
	../installer/test-installer.sh $(INST_FILE) g4klx-imbe reddv-imbe.exe

clean:
	rm -rf $(BUILD) dist
