# capybara -- lightweight local container runtime host and MCP server.
#
# Supported host platforms (auto-detected, or override with PLAT=...):
#   macos   : Apple Silicon AArch64 assembly (Virtualization.framework + kqueue)
#   linux   : Portable zero-alloc C host (epoll + QEMU/KVM or native dockerd)
#   termux  : Android/Termux portable C host (epoll + QEMU/TCG, $PREFIX paths)
#   windows : Win32/Winsock2 portable C host (WSAPoll + AF_UNIX + QEMU/WHPX or WSL2)
#
# Guest initramfs half:
#   guest   : clang -target aarch64-unknown-linux-gnu, linked with ld.lld

UNAME_S   := $(shell uname -s 2>/dev/null || echo Windows_NT)
UNAME_M   := $(shell uname -m 2>/dev/null || echo x86_64)
UNAME_O   := $(shell uname -o 2>/dev/null || echo unknown)

ifndef PLAT
  ifeq ($(UNAME_S),Darwin)
    PLAT := macos
  else ifneq (,$(findstring MINGW,$(UNAME_S))$(findstring MSYS,$(UNAME_S))$(findstring CYGWIN,$(UNAME_S))$(findstring Windows_NT,$(UNAME_S)))
    PLAT := windows
  else ifneq (,$(TERMUX_VERSION)$(findstring com.termux,$(PREFIX))$(findstring Android,$(UNAME_O)))
    PLAT := termux
  else
    PLAT := linux
  endif
endif

# Normalize architecture label for release archives
ifeq ($(UNAME_M),aarch64)
  ARCH_NORM := arm64
else ifeq ($(UNAME_M),arm64)
  ARCH_NORM := arm64
else ifeq ($(UNAME_M),x86_64)
  ARCH_NORM := amd64
else ifeq ($(UNAME_M),AMD64)
  ARCH_NORM := amd64
else
  ARCH_NORM := $(UNAME_M)
endif

BUILD     := build
ARCH      ?= arm64

# The V client is optional: it needs its own compiler and only builds where V
# is installed. Targets below are prefixed gui- so nothing collides with the
# assembly/C builds.
V         ?= v
GUI_DIR   := gui
GUI_BIN   := $(BUILD)/capybara-gui
GUI_APP   := $(BUILD)/Capybara.app

ifeq ($(PLAT),macos)
  GUI_CC     := -cc clang
  GUI_CFLAGS := -cflags "-arch arm64"
else
  GUI_CC     :=
  GUI_CFLAGS :=
endif

V_CHECK = @command -v $(V) >/dev/null 2>&1 || { echo "gui: no $(V) on PATH (brew install vlang)"; exit 1; }

# Single source of truth for the version is the string the macOS binary reports;
# the release workflow refuses to publish a tag that disagrees with it.
VERSION   := $(shell sed -n '/^L_version:/p' src/cli/main.s | grep -o '[0-9][0-9.]*' | head -1)
DIST      := build/dist

GUEST_TARGET := aarch64-unknown-linux-gnu
GUEST_SRC := $(sort $(wildcard guest/*.s))
GUEST_OBJ := $(patsubst guest/%.s,$(BUILD)/guest/%.o,$(GUEST_SRC))
GUEST_BIN := $(BUILD)/guest/init
LD_LLD    := $(shell command -v ld.lld 2>/dev/null)

# ---------------------------------------------------------------------------
# Platform toolchain and source selection
# ---------------------------------------------------------------------------

ifeq ($(PLAT),macos)
  CC        ?= clang
  EXE       :=
  ASFLAGS   := -arch $(ARCH) -Isrc -Isrc/common -c -Wall -Wextra -Wno-unused-parameter
  LDFLAGS   := -arch $(ARCH) -Wl,-dead_strip
  LIBS      := -framework Foundation -framework CoreFoundation -framework Virtualization -lobjc
  HOST_SRC  := $(filter-out src/mcp/%,$(sort $(wildcard src/*/*.s)))
  HOST_OBJ  := $(patsubst src/%.s,$(BUILD)/host/%.o,$(HOST_SRC))
  MCP_SRC   := $(sort $(wildcard src/mcp/*.s))
  MCP_OBJ   := $(patsubst src/mcp/%.s,$(BUILD)/mcp/%.o,$(MCP_SRC))
  MCP_VER   := $(BUILD)/mcp/version.s
  MCP_SYS   := $(BUILD)/host/sys/mem.o $(BUILD)/host/sys/libc.o $(BUILD)/host/sys/i18n.o
  MCP_LIBS  := -framework CoreFoundation
  UNIT_OBJS := $(BUILD)/host/sys/mem.o $(BUILD)/host/net/ringbuf.o
  UNIT_CFLAGS := -arch $(ARCH) -O1 -Wall -Wextra
  DIST_NAME := capybara-$(VERSION)-arm64
  INSTALL_PREFIX ?= /usr/local
else
  ifeq ($(PLAT),windows)
    CC       ?= gcc
    EXE      := .exe
    PLAT_DEF := -D_WIN32_WINNT=0x0A00
    PLAT_SRC := src/portable/event_win.c src/portable/daemon_win.c src/portable/vmm_win.c
    LIBS     := -lws2_32 -lpsapi
    MCP_LIBS := -lpsapi
    DIST_NAME := capybara-$(VERSION)-windows-$(ARCH_NORM)
    INSTALL_PREFIX ?= /usr/local
  else ifeq ($(PLAT),termux)
    CC       ?= clang
    EXE      :=
    PLAT_DEF := -DCAPY_TERMUX=1 -D_GNU_SOURCE
    PLAT_SRC := src/portable/event_epoll.c src/portable/daemon_posix.c src/portable/vmm_posix.c
    LIBS     :=
    MCP_LIBS :=
    DIST_NAME := capybara-$(VERSION)-termux-$(ARCH_NORM)
    INSTALL_PREFIX ?= $(if $(PREFIX),$(PREFIX),/data/data/com.termux/files/usr)
  else
    CC       ?= cc
    EXE      :=
    PLAT_DEF := -D_GNU_SOURCE
    PLAT_SRC := src/portable/event_epoll.c src/portable/daemon_posix.c src/portable/vmm_posix.c
    LIBS     :=
    MCP_LIBS :=
    DIST_NAME := capybara-$(VERSION)-linux-$(ARCH_NORM)
    INSTALL_PREFIX ?= /usr/local
  endif

  CFLAGS    := -std=c11 -O2 -Wall -Wextra -Wno-unused-parameter -Isrc/portable \
               -DCAPY_VERSION=\"$(VERSION)\" $(PLAT_DEF)
  LDFLAGS   ?=

  PORT_COMMON := \
      src/portable/mem.c \
      src/portable/ringbuf.c \
      src/portable/log.c \
      src/portable/i18n.c \
      src/portable/paths.c \
      src/portable/proc.c \
      src/portable/proxy.c \
      src/portable/ipc.c \
      src/portable/run.c \
      src/portable/client.c \
      src/portable/selftest.c \
      src/portable/doctor.c \
      src/portable/fetch.c \
      src/portable/main.c

  HOST_SRC  := $(PORT_COMMON) $(PLAT_SRC)
  HOST_OBJ  := $(patsubst src/portable/%.c,$(BUILD)/host/%.o,$(HOST_SRC))

  MCP_SRC   := src/portable/mcp_main.c src/portable/mcp_text.c \
               src/portable/mem.c src/portable/log.c src/portable/i18n.c src/portable/proc.c
  MCP_OBJ   := $(patsubst src/portable/%.c,$(BUILD)/mcp/%.o,$(MCP_SRC))

  UNIT_OBJS := $(BUILD)/host/mem.o $(BUILD)/host/ringbuf.o
  UNIT_CFLAGS := -O1 -Wall -Wextra
endif

BIN       := $(BUILD)/capybara$(EXE)
MCP_BIN   := $(BUILD)/capybara-mcp$(EXE)
UNIT      := $(BUILD)/unittest$(EXE)

.PHONY: all help host mcp guest guest-obj sign test qa mcp-test shots site site-check clean install version dist platform \
        gui gui-build gui-app gui-open gui-run gui-mock gui-logo gui-test gui-fmt gui-vet gui-clean

.DEFAULT_GOAL := help

help:
	@echo "capybara $(VERSION) · make"
	@echo "──────────────────────────────────────────────────────────"
	@echo "platform  $(PLAT) · $(UNAME_S) $(UNAME_M)"
	@echo ""
	@echo "usage  make <target>"
	@echo ""
	@echo "build"
	@echo "  host         build/capybara for this platform"
	@echo "  mcp          build/capybara-mcp"
	@echo "  sign         ad-hoc sign with the virtualization entitlement (macos)"
	@echo "  guest-obj    assemble guest/init.s to an arm64 object"
	@echo "  guest        link the guest init (needs ld.lld)"
	@echo "  dist         release tarball in build/dist"
	@echo ""
	@echo "check"
	@echo "  test         unit and integration suites"
	@echo "  mcp-test     scripted MCP session, checked as JSON"
	@echo "  qa           tests plus measurements"
	@echo ""
	@echo "docs"
	@echo "  site         regenerate docs/*.html"
	@echo "  site-check   fail when the committed HTML is stale"
	@echo "  shots        regenerate docs/images from the binary"
	@echo ""
	@echo "gui (V client, needs $(V))"
	@echo "  gui          build and open the window"
	@echo "  gui-build    build build/capybara-gui only"
	@echo "  gui-app      build build/Capybara.app, double-clickable"
	@echo "  gui-open     build the app bundle and open it"
	@echo "  gui-run      same as gui"
	@echo "  gui-mock     build the -d mock binary"
	@echo "  gui-logo     redraw gui/assets/logo.png (needs Pillow)"
	@echo "  gui-test     v test gui/src"
	@echo "  gui-fmt      v fmt -w gui/src"
	@echo "  gui-vet      v vet gui/src"
	@echo ""
	@echo "other"
	@echo "  all          host and mcp, what a release needs"
	@echo "  platform     print the detected toolchain settings"
	@echo "  install      install into $(INSTALL_PREFIX)/bin"
	@echo "  version      print the version the binary reports"
	@echo "  clean        remove build/"

all: host mcp

platform:
	@echo "PLAT=$(PLAT) ARCH=$(ARCH_NORM) CC=$(CC) VERSION=$(VERSION)"

host: $(BIN)

ifeq ($(PLAT),macos)
$(BUILD)/host/%.o: src/%.s
	@mkdir -p $(dir $@)
	$(CC) $(ASFLAGS) $< -o $@

$(BIN): $(HOST_OBJ)
	@mkdir -p $(dir $@)
	$(CC) $(LDFLAGS) -o $@ $(HOST_OBJ) $(LIBS)

$(BUILD)/mcp/%.o: src/mcp/%.s
	@mkdir -p $(dir $@)
	$(CC) $(ASFLAGS) -Isrc/mcp $< -o $@

$(MCP_VER): src/cli/main.s
	@mkdir -p $(dir $@)
	@printf '.section __TEXT,__const\n.globl _mcp_version_str\n_mcp_version_str: .asciz "%s"\n' "$(VERSION)" > $@

$(BUILD)/mcp/version.o: $(MCP_VER)
	@mkdir -p $(dir $@)
	$(CC) $(ASFLAGS) $< -o $@

$(MCP_BIN): $(MCP_OBJ) $(BUILD)/mcp/version.o $(MCP_SYS)
	@mkdir -p $(dir $@)
	$(CC) $(LDFLAGS) -o $@ $^ $(MCP_LIBS)
else
$(BUILD)/host/%.o: src/portable/%.c src/portable/capy.h
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c $< -o $@

$(BIN): $(HOST_OBJ)
	@mkdir -p $(dir $@)
	$(CC) $(LDFLAGS) -o $@ $(HOST_OBJ) $(LIBS)

$(BUILD)/mcp/%.o: src/portable/%.c src/portable/capy.h src/portable/mcp_text.h
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c $< -o $@

$(MCP_BIN): $(MCP_OBJ)
	@mkdir -p $(dir $@)
	$(CC) $(LDFLAGS) -o $@ $(MCP_OBJ) $(MCP_LIBS)
endif

mcp: $(MCP_BIN)

# Guest PID 1 init (Linux arm64 ELF)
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

ifeq ($(PLAT),macos)
sign: $(BIN)
	codesign --force --sign - --entitlements capybara.entitlements $(BIN)
	codesign --display --entitlements - $(BIN) 2>&1 | tail -6
else
sign: $(BIN)
	@echo "sign: codesign is only required on macOS (skipped on $(PLAT))"
endif

$(UNIT): tests/unit.c $(UNIT_OBJS)
	@mkdir -p $(dir $@)
	$(CC) $(UNIT_CFLAGS) -o $@ $^

qa: $(BIN) $(UNIT)
	@sh tools/qa.sh

ifeq ($(PLAT),windows)
test: $(BIN) $(MCP_BIN) $(UNIT)
	@$(UNIT)
	@python3 tests/win_test.py

mcp-test: $(MCP_BIN) $(BIN)
	@python3 tests/win_test.py --mcp-only
else
test: $(BIN) $(UNIT)
	@$(UNIT)
	@sh tests/run.sh

mcp-test: $(MCP_BIN) $(BIN)
	@sh tests/mcp.sh
endif

site:
	@python3 tools/build_site.py

site-check:
	@python3 tools/build_site.py --check

shots: $(BIN)
	@sh tools/capture.sh
	@python3 tools/render_terminal.py docs/captures/help.txt docs/images/help.png
	@python3 tools/render_terminal.py docs/captures/quickstart.txt docs/images/quickstart.png
	@python3 tools/render_terminal.py docs/captures/selftest.txt docs/images/selftest.png
	@python3 tools/render_terminal.py docs/captures/suite.txt docs/images/test-suite.png

gui: gui-build
	$(GUI_BIN) --mock

gui-build:
	$(V_CHECK)
	@mkdir -p $(BUILD)
	$(V) -prod $(GUI_CC) $(GUI_CFLAGS) -o $(GUI_BIN) $(GUI_DIR)/src
	@echo "built $(GUI_BIN)"

gui-logo:
	python3 tools/gen_gui_logo.py

gui-mock:
	$(V_CHECK)
	@mkdir -p $(BUILD)
	$(V) -prod -d mock $(GUI_CC) $(GUI_CFLAGS) -o $(GUI_BIN)-mock $(GUI_DIR)/src

gui-app: gui-build
	@mkdir -p $(GUI_APP)/Contents/MacOS
	@cp -f $(GUI_BIN) $(GUI_APP)/Contents/MacOS/capybara-gui
	@cp -f $(GUI_DIR)/platform/macos/Info.plist $(GUI_APP)/Contents/Info.plist
	@mkdir -p $(GUI_APP)/Contents/Resources
	@sh $(GUI_DIR)/platform/macos/make_icns.sh $(GUI_DIR)/assets/logo.png $(GUI_APP)/Contents/Resources/Capybara.icns
	@codesign --force --sign - $(GUI_APP) 2>/dev/null || true
	@echo "built $(GUI_APP)"

gui-open: gui-app
	open $(GUI_APP)

gui-run: gui

gui-test:
	$(V_CHECK)
	$(V) test $(GUI_DIR)/src

gui-fmt:
	$(V_CHECK)
	$(V) fmt -w $(GUI_DIR)/src

gui-vet:
	$(V_CHECK)
	$(V) vet $(GUI_DIR)/src

gui-clean:
	rm -f $(GUI_BIN) $(GUI_BIN)-mock
	rm -rf $(GUI_APP)

clean:
	rm -rf $(BUILD)

install: $(BIN) $(MCP_BIN)
	install -d $(DESTDIR)$(INSTALL_PREFIX)/bin
	install -m 0755 $(BIN) $(DESTDIR)$(INSTALL_PREFIX)/bin/capybara$(EXE)
	install -m 0755 $(MCP_BIN) $(DESTDIR)$(INSTALL_PREFIX)/bin/capybara-mcp$(EXE)

version:
	@echo $(VERSION)

ifeq ($(PLAT),windows)
dist: $(BIN) $(MCP_BIN)
	@mkdir -p $(DIST)/$(DIST_NAME)/bin
	@cp $(BIN) $(DIST)/$(DIST_NAME)/bin/capybara.exe
	@cp $(MCP_BIN) $(DIST)/$(DIST_NAME)/bin/capybara-mcp.exe
	@cp README.md LICENSE $(DIST)/$(DIST_NAME)/
	@python3 -c 'import shutil, hashlib; p = shutil.make_archive("$(DIST)/$(DIST_NAME)", "zip", "$(DIST)", "$(DIST_NAME)"); h = hashlib.sha256(open(p, "rb").read()).hexdigest(); open("$(DIST)/SHA256SUMS", "w").write(f"{h}  $(DIST_NAME).zip\n"); print(f"{h}  $(DIST_NAME).zip")'
else
dist: $(BIN) $(MCP_BIN)
	@mkdir -p $(DIST)/$(DIST_NAME)/bin
	@cp $(BIN) $(DIST)/$(DIST_NAME)/bin/capybara
	@cp $(MCP_BIN) $(DIST)/$(DIST_NAME)/bin/capybara-mcp
ifeq ($(PLAT),macos)
	@cp capybara.entitlements README.md LICENSE $(DIST)/$(DIST_NAME)/
else
	@cp README.md LICENSE $(DIST)/$(DIST_NAME)/
endif
	@tar -czf $(DIST)/$(DIST_NAME).tar.gz -C $(DIST) $(DIST_NAME)
	@cd $(DIST) && (shasum -a 256 $(DIST_NAME).tar.gz 2>/dev/null || sha256sum $(DIST_NAME).tar.gz) > SHA256SUMS && cat SHA256SUMS
endif
