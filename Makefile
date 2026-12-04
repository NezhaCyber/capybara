# capybara -- host VMM controller, kqueue proxy and guest init.
#
# Two independent toolchains fall out of one Makefile:
#   host  : clang -arch arm64, linked against Foundation, Virtualization, libobjc
#   guest : clang -target aarch64-unknown-linux-gnu, linked with ld.lld
#
# The guest half only builds where an ELF linker exists. Apple ships ld64, not
# lld, so `make guest` is opt-in and skips with a note otherwise.

CC        := clang
ARCH      := arm64
BUILD     := build

ASFLAGS   := -arch $(ARCH) -Isrc -Isrc/common -c -Wall -Wextra -Wno-unused-parameter
LDFLAGS   := -arch $(ARCH) -Wl,-dead_strip
LIBS      := -framework Foundation -framework Virtualization -lobjc

HOST_SRC  := $(sort $(wildcard src/*/*.s))
HOST_OBJ  := $(patsubst src/%.s,$(BUILD)/host/%.o,$(HOST_SRC))
BIN       := $(BUILD)/capybara

GUEST_TARGET := aarch64-unknown-linux-gnu
GUEST_SRC := $(sort $(wildcard guest/*.s))
GUEST_OBJ := $(patsubst guest/%.s,$(BUILD)/guest/%.o,$(GUEST_SRC))
GUEST_BIN := $(BUILD)/guest/init

LD_LLD    := $(shell command -v ld.lld 2>/dev/null)

.PHONY: all host guest guest-obj sign test shots site site-check clean install

all: host

host: $(BIN)

$(BUILD)/host/%.o: src/%.s
	@mkdir -p $(dir $@)
	$(CC) $(ASFLAGS) $< -o $@

$(BIN): $(HOST_OBJ)
	@mkdir -p $(dir $@)
	$(CC) $(LDFLAGS) -o $@ $(HOST_OBJ) $(LIBS)

# Objects always assemble; linking the guest is what needs ld.lld.
guest-obj: $(GUEST_OBJ)

$(BUILD)/guest/%.o: guest/%.s
	@mkdir -p $(dir $@)
	$(CC) -target $(GUEST_TARGET) -c -Wall $< -o $@

guest: $(GUEST_BIN)

ifneq ($(LD_LLD),)
$(GUEST_BIN): $(GUEST_OBJ)
	@mkdir -p $(dir $@)
	$(LD_LLD) -static -nostdlib -e _start -o $@ $(GUEST_OBJ)
else
$(GUEST_BIN): $(GUEST_OBJ)
	@echo "guest: no ld.lld on PATH, stopping at relocatable objects (make guest-obj)"
	@true
endif

sign: $(BIN)
	codesign --force --sign - --entitlements capybara.entitlements $(BIN)
	codesign --display --entitlements - $(BIN) 2>&1 | tail -6

test: $(BIN)
	@sh tests/run.sh

# The HTML under docs/ is generated from the markdown and committed, so the site
# works when served straight out of the repository. `site-check` fails when a
# page has drifted from its source, which is what CI should run.
site:
	@python3 tools/build_site.py

site-check:
	@python3 tools/build_site.py --check

# Regenerates docs/images from the binary's own output. The captures are plain
# text under docs/captures, so a diff on them shows what actually changed.
shots: $(BIN)
	@sh tools/capture.sh
	@python3 tools/render_terminal.py docs/captures/quickstart.txt docs/images/quickstart.png
	@python3 tools/render_terminal.py docs/captures/selftest.txt docs/images/selftest.png
	@python3 tools/render_terminal.py docs/captures/suite.txt docs/images/test-suite.png

clean:
	rm -rf $(BUILD)

install: $(BIN)
	install -d $(DESTDIR)/usr/local/bin
	install -m 0755 $(BIN) $(DESTDIR)/usr/local/bin/capybara
