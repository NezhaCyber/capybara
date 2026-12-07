.PHONY: all build mock run run-mock fmt vet clean

V ?= v
SRC := src
BIN := build/capybara-gui
ARCH_FLAGS := -arch arm64

all: build

build:
	$(V) -prod -cc clang -cflags "$(ARCH_FLAGS)" -o $(BIN) $(SRC)

mock:
	$(V) -prod -d mock -cc clang -cflags "$(ARCH_FLAGS)" -o $(BIN)-mock $(SRC)

run:
	$(V) run $(SRC) -- --mock --once

run-mock:
	$(V) -d mock run $(SRC) -- --once

fmt:
	$(V) fmt -w $(SRC)

vet:
	$(V) vet $(SRC)

clean:
	rm -rf build

build/capybara-gui: build
