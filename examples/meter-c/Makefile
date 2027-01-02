CC ?= cc
CFLAGS ?= -O2 -std=c11 -Wall -Wextra -Werror -pedantic
ZIG ?= zig
SWIFTC ?= swiftc
IOS_DIR ?= ../../Multimeter
WINDOWS_LIBS = -lole32 -lapi-ms-win-core-winrt-l1-1-0 -lapi-ms-win-core-winrt-string-l1-1-0
ifeq ($(shell uname -s),Linux)
SWIFT_FLAGS ?= -static-stdlib
else ifeq ($(shell uname -s),Darwin)
SWIFT_FLAGS ?= -target $(shell uname -m)-apple-macosx14.0
endif

.PHONY: all run test interop windows
all: build/meter

build:
	mkdir -p build

build/meter: main.c console.h meter.c meter.h | build
	$(CC) $(CFLAGS) main.c meter.c -lm -o $@

run: build/meter
	./build/meter --offline

build/test-meter: tests/test_meter.c meter.c meter.h | build
	$(CC) $(CFLAGS) tests/test_meter.c meter.c -lm -o $@

test: build/test-meter build/meter
	./build/test-meter
	./build/meter --offline --count 1 | grep -F '01 01 02 01 00 00 48 41 56'
	./build/meter --offline --count 1 --write '01 03 02' | grep -F '01 03 02 00 9A 99 19 3E 56'
	./build/meter --offline --count 1 --write '01 01 01' | grep -F '01 01 01 02 00 00 00 00 56'
	@for bad in '01 01' 'xy 01 01' '02 01 00' '01 0B FF' '01 0A 01' '01 01 01 00'; do \
		./build/meter --offline --write "$$bad" --count 1 >/dev/null 2>&1; test $$? = 2 || exit 1; \
	done

interop: tests/main.swift tests/module.modulemap meter.h meter.c | build
	$(CC) $(CFLAGS) -c meter.c -o build/meter.o
	$(SWIFTC) $(SWIFT_FLAGS) -I tests $(IOS_DIR)/MeterCore.swift $(IOS_DIR)/MeterStore.swift $(IOS_DIR)/MeterHub.swift \
	    tests/main.swift build/meter.o -o build/ios-roundtrip
	./build/ios-roundtrip

windows: build/MeterSim.exe

build/MeterSim.exe: main.c meter.c meter.h console.h windows/ble_windows.c windows/ble_abi.h | build
	$(ZIG) cc -target x86_64-windows-gnu -std=c11 -Wall -Wextra -Werror -Os -s \
	    main.c meter.c windows/ble_windows.c -o $@ $(WINDOWS_LIBS)
