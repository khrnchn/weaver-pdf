APP := .build/Weaver.app/Contents
BIN := $(APP)/MacOS/Weaver
export MACOSX_DEPLOYMENT_TARGET := 15.0
CHECKS := check-core check-files check-layout check-canvas check-marks check-pages
.PHONY: build run test dmg $(CHECKS)
build: $(BIN)
$(BIN): LICENSE core/*.blood Mac/*.swift Makefile Mac/Info.plist
	mkdir -p $(APP)/MacOS $(APP)/Resources .build/Weaver.iconset
	cd core && ../.tools/blood build core.edit --emit staticlib -o ../.build/libcore.a --emit-header ../.build/core.h
	swiftc -O -target arm64-apple-macosx15.0 -import-objc-header .build/core.h Mac/*.swift .build/libcore.a -o $(BIN)
	cp Mac/Info.plist $(APP)/
	mkdir -p $(APP)/Resources/Blood
	cp LICENSE $(APP)/Resources/
	cp .tools/LICENSE .tools/THIRD-PARTY-NOTICES.md .tools/UNICODE-LICENSE.txt $(APP)/Resources/Blood/
	$(BIN) --build-icon
	iconutil -c icns .build/Weaver.iconset -o $(APP)/Resources/Weaver.icns
	codesign --force --sign - .build/Weaver.app
	touch .build/Weaver.app
	/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f .build/Weaver.app
run: build
	open .build/Weaver.app
test: build
	$(MAKE) -j $(words $(CHECKS)) $(CHECKS)
check-core:
	cd core && ../.tools/blood check && ../.tools/blood lint && ../.tools/blood test
check-files:
	$(BIN) --self-test
check-layout check-canvas check-marks check-pages:
	$(BIN) --ui-test $(@:check-%=%)

dmg: test
	codesign --verify --deep --strict .build/Weaver.app
	mkdir -p .build/package
	ditto .build/Weaver.app .build/package/Weaver.app
	ln -sfn /Applications .build/package/Applications
	hdiutil create -ov -format UDZO -volname "Weaver PDF" -srcfolder .build/package .build/Weaver.dmg
	hdiutil verify .build/Weaver.dmg
