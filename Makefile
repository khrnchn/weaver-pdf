APP := .build/Weaver.app/Contents
BIN := $(APP)/MacOS/Weaver
.PHONY: build run test
build: $(BIN)
$(BIN): core/*.blood Mac/*.swift Makefile Mac/Info.plist
	mkdir -p $(APP)/MacOS
	cd core && ../.tools/blood build core.edit --emit staticlib -o ../.build/libcore.a --emit-header ../.build/core.h
	swiftc -import-objc-header .build/core.h Mac/*.swift .build/libcore.a -o $(BIN)
	cp Mac/Info.plist $(APP)/
	codesign --force --sign - .build/Weaver.app
run: build
	open .build/Weaver.app
test: build
	cd core && ../.tools/blood check && ../.tools/blood lint && ../.tools/blood test
	$(BIN) --self-test
	$(BIN) --ui-test
