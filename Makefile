# SPDX-License-Identifier: MIT
# Builds both plugins. Each plugin also builds on its own: make -C imbe-plugin, make -C codec2-plugin.
#
#   make               Linux and Windows builds of both plugins
#   make test          tests of both Linux builds
#   make test-windows  tests of both Windows builds, under wine
#   make zip           release zips (plugin folder + complete source) of both plugins
#   make deb           Debian packages of both plugins
#   make installer     Windows installers of both plugins
#   make test-installer  install/upgrade/uninstall tests of both installers, under wine
#   make clean         remove all build output

PLUGINS := imbe-plugin codec2-plugin

.PHONY: all test test-windows zip deb installer test-installer clean

all test test-windows zip deb installer test-installer clean:
	@for p in $(PLUGINS); do $(MAKE) -C $$p $@ || exit 1; done
