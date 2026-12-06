# capybara -- host VMM controller, kqueue proxy and guest init.
#
# Two independent toolchains fall out of one Makefile:
#   host  : clang -arch arm64, linked against Foundation, Virtualization, libobjc
#   guest : clang -target aarch64-unknown-linux-gnu, linked with ld.lld
#
# The guest half only builds where an ELF linker exists. Apple ships ld64, not
# lld, so `make guest` is opt-in and skips with a note otherwise.

# Only the macOS backend exists. Building the host half anywhere else produces a
# Mach-O image that cannot run, so the build stops here instead. See
# docs/platforms.md for what a Linux or Windows backend would require.
UNAME_S   := $(shell uname -s)

CC        := clang
ARCH      := arm64
BUILD     := build

ASFLAGS   := -arch $(ARCH) -Isrc -Isrc/common -c -Wall -Wextra -Wno-unused-parameter
LDFLAGS   := -arch $(ARCH) -Wl,-dead_strip
LIBS      := -framework Foundation -framework CoreFoundation -framework Virtualization -lobjc

# src/mcp is a second program, not part of this one: it links no framework and
# must not drag Virtualization.framework into a process that only talks JSON.
HOST_SRC  := $(filter-out src/mcp/%,$(sort $(wildcard src/*/*.s)))
HOST_OBJ  := $(patsubst src/%.s,$(BUILD)/host/%.o,$(HOST_SRC))
BIN       := $(BUILD)/capybara

MCP_SRC   := $(sort $(wildcard src/mcp/*.s))
MCP_OBJ   := $(patsubst src/mcp/%.s,$(BUILD)/mcp/%.o,$(MCP_SRC))
MCP_BIN   := $(BUILD)/capybara-mcp
MCP_VER   := $(BUILD)/mcp/version.s
MCP_SYS   := $(BUILD)/host/sys/mem.o $(BUILD)/host/sys/libc.o $(BUILD)/host/sys/i18n.o
MCP_LIBS  := -framework CoreFoundation

GUEST_TARGET := aarch64-unknown-linux-gnu
GUEST_SRC := $(sort $(wildcard guest/*.s))
GUEST_OBJ := $(patsubst guest/%.s,$(BUILD)/guest/%.o,$(GUEST_SRC))
GUEST_BIN := $(BUILD)/guest/init

LD_LLD    := $(shell command -v ld.lld 2>/dev/null)

# Single source of truth for the version is the string the binary reports; the
# release workflow refuses to publish a tag that disagrees with it.
VERSION   := $(shell sed -n '/^L_version:/p' src/cli/main.s | grep -o '[0-9][0-9.]*' | head -1)
DIST      := build/dist
DIST_NAME := capybara-$(VERSION)-arm64

.PHONY: all host mcp guest guest-obj initramfs sign test qa mcp-test shots site site-check clean install version dist

all: host mcp

ifeq ($(UNAME_S),Darwin)
host: $(BIN)
else
host:
	@echo "capybara: the host half needs macOS; this machine is $(UNAME_S)." >&2
	@echo "           Virtualization.framework has no equivalent here." >&2
	@echo "           docs/platforms.md explains what a port would take." >&2
	@exit 1
endif

$(BUILD)/host/%.o: src/%.s
	@mkdir -p $(dir $@)
	$(CC) $(ASFLAGS) $< -o $@

$(BIN): $(HOST_OBJ)
	@mkdir -p $(dir $@)
	$(CC) $(LDFLAGS) -o $@ $(HOST_OBJ) $(LIBS)

# ---------------------------------------------------------------------------
# capybara-mcp: the MCP server. Same assembler, same helpers, no hypervisor
# framework. It links CoreFoundation only because the shared locale logic in
# src/sys/i18n.s asks the device for its language.
#
# The version it reports comes from the string the CLI prints, so the two
# binaries cannot disagree about what release this is.

$(BUILD)/mcp/%.o: src/mcp/%.s
	@mkdir -p $(dir $@)
	$(CC) $(ASFLAGS) -Isrc/mcp $< -o $@

$(MCP_VER): src/cli/main.s
	@mkdir -p $(dir $@)
	@printf '.section __TEXT,__const\n.globl _mcp_version_str\n_mcp_version_str: .asciz "%s"\n' "$(VERSION)" > $@

$(BUILD)/mcp/version.o: $(MCP_VER)
	@mkdir -p $(dir $@)
	$(CC) $(ASFLAGS) $< -o $@

mcp: $(MCP_BIN)

$(MCP_BIN): $(MCP_OBJ) $(BUILD)/mcp/version.o $(MCP_SYS)
	@mkdir -p $(dir $@)
	$(CC) $(LDFLAGS) -o $@ $^ $(MCP_LIBS)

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

# Unit tests link against the real objects, so a broken primitive fails here
# rather than somewhere downstream with a confusing symptom.
UNIT := $(BUILD)/unittest

$(UNIT): tests/unit.c $(BUILD)/host/sys/mem.o $(BUILD)/host/net/ringbuf.o
	@mkdir -p $(dir $@)
	$(CC) -arch $(ARCH) -O1 -Wall -Wextra -o $@ $^

# QA: everything measured, in one report. Slow-ish (it starts a daemon).
qa: $(BIN) $(UNIT)
	@sh tools/qa.sh

test: $(BIN) $(UNIT)
	@$(UNIT)
	@sh tests/run.sh

# The MCP server is exercised over its real transport: a scripted session on
# stdin, checked with python3's json module. Kept out of `test` so the C unit
# and integration suites keep meaning what they meant.
mcp-test: $(MCP_BIN) $(BIN)
	@sh tests/mcp.sh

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
	@python3 tools/render_terminal.py docs/captures/help.txt docs/images/help.png
	@python3 tools/render_terminal.py docs/captures/quickstart.txt docs/images/quickstart.png
	@python3 tools/render_terminal.py docs/captures/selftest.txt docs/images/selftest.png
	@python3 tools/render_terminal.py docs/captures/suite.txt docs/images/test-suite.png

clean:
	rm -rf $(BUILD)

install: $(BIN) $(MCP_BIN)
	install -d $(DESTDIR)/usr/local/bin
	install -m 0755 $(BIN) $(DESTDIR)/usr/local/bin/capybara
	install -m 0755 $(MCP_BIN) $(DESTDIR)/usr/local/bin/capybara-mcp

version:
	@echo $(VERSION)

# The release tarball: the signed binary, the entitlements it was signed with,
# and the readme. SHA256SUMS is what install.sh and the formula check against.
dist: $(BIN) $(MCP_BIN)
	@mkdir -p $(DIST)/$(DIST_NAME)/bin
	@cp $(BIN) $(DIST)/$(DIST_NAME)/bin/capybara
	@cp $(MCP_BIN) $(DIST)/$(DIST_NAME)/bin/capybara-mcp
	@cp capybara.entitlements README.md LICENSE $(DIST)/$(DIST_NAME)/
	@tar -czf $(DIST)/$(DIST_NAME).tar.gz -C $(DIST) $(DIST_NAME)
	@cd $(DIST) && shasum -a 256 $(DIST_NAME).tar.gz > SHA256SUMS && cat SHA256SUMS
