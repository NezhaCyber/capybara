.PHONY: all help build mock run run-mock fmt vet test clean

V ?= v
SRC := src
BIN := build/capybara-gui
ARCH_FLAGS := -arch arm64

.DEFAULT_GOAL := help

all: build

help:
	@echo "capybara-gui · make"
	@echo "──────────────────────────────────────────────────"
	@echo ""
	@echo "usage  make <target>"
	@echo ""
	@echo "  build        build/capybara-gui, production, arm64"
	@echo "  mock         build/capybara-gui-mock with -d mock"
	@echo "  run          one report over generated data"
	@echo "  run-mock     one report from the -d mock build"
	@echo "  test         v test src"
	@echo "  vet          v vet src"
	@echo "  fmt          v fmt -w src"
	@echo "  clean        remove build/"
	@echo ""
	@echo "  V=$(V)  SRC=$(SRC)  BIN=$(BIN)"

build:
	$(V) -prod -cc clang -cflags "$(ARCH_FLAGS)" -o $(BIN) $(SRC)

mock:
	$(V) -prod -d mock -cc clang -cflags "$(ARCH_FLAGS)" -o $(BIN)-mock $(SRC)

run:
	$(V) run $(SRC) -- --mock --once

run-mock:
	$(V) -d mock run $(SRC) -- --once

test:
	$(V) test $(SRC)

vet:
	$(V) vet $(SRC)

fmt:
	$(V) fmt -w $(SRC)

clean:
	rm -rf build
