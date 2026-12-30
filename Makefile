APP := .build/PawPet.app
CONTENTS := $(APP)/Contents
ARCH := $(shell uname -m)
VERSION := $(shell plutil -extract CFBundleShortVersionString raw -o - Info.plist)
SOURCES := $(wildcard Sources/*.swift)
SWIFTC := xcrun swiftc -parse-as-library -swift-version 5
LOCAL_DAFEIYU := $(HOME)/Library/Application Support/PawPet/pets/dsh-dafeiyu

.PHONY: app install release test test-menu clean

.build/PawPet-$(ARCH): $(SOURCES) Makefile
	mkdir -p .build
	$(SWIFTC) -O -whole-module-optimization -target $(ARCH)-apple-macosx13.0 $(SOURCES) -o $@

.build/PawPet-arm64-rel: $(SOURCES) Makefile
	mkdir -p .build
	$(SWIFTC) -O -whole-module-optimization -target arm64-apple-macosx13.0 $(SOURCES) -o $@

.build/PawPet-x86_64-rel: $(SOURCES) Makefile
	mkdir -p .build
	$(SWIFTC) -O -whole-module-optimization -target x86_64-apple-macosx13.0 $(SOURCES) -o $@

.build/PawPet-universal: .build/PawPet-arm64-rel .build/PawPet-x86_64-rel
	lipo -create .build/PawPet-arm64-rel .build/PawPet-x86_64-rel -output $@

.build/AppIcon.icns: icon.svg
	mkdir -p .build/AppIcon.iconset
	xcrun swift -e 'import AppKit; let out = URL(fileURLWithPath: ".build/AppIcon.iconset"); guard let img = NSImage(contentsOfFile: "icon.svg") else { fatalError() }; for e in [16,32,128,256,512] { for s in [1,2] { let px = e*s; let bmp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!; NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bmp); NSGraphicsContext.current?.imageInterpolation = .high; let inset = CGFloat(px)*0.085; img.draw(in: NSRect(x: 0, y: 0, width: px, height: px).insetBy(dx: inset, dy: inset)); NSGraphicsContext.restoreGraphicsState(); try bmp.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(e)x\(e)\(s==2 ? "@2x" : "").png")) } }'
	iconutil -c icns .build/AppIcon.iconset -o $@

app: .build/PawPet-$(ARCH) .build/AppIcon.icns Info.plist
	rm -rf "$(APP)"
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp .build/PawPet-$(ARCH) "$(CONTENTS)/MacOS/PawPet"
	cp Info.plist "$(CONTENTS)/"
	cp .build/AppIcon.icns "$(CONTENTS)/Resources/"
	codesign --force --sign - --timestamp=none "$(APP)"
	codesign --verify --strict "$(APP)"

install: app
	/usr/bin/ditto "$(APP)" /Applications/PawPet.app
	codesign --verify --strict /Applications/PawPet.app

# Self-contained drag-to-Applications .zip release (Universal arm64 + x86_64, bundled 183-action 大肥鱼!)
release: .build/PawPet-universal .build/AppIcon.icns Info.plist
	rm -rf .build/Release
	mkdir -p dist .build/Release/PawPet.app/Contents/MacOS .build/Release/PawPet.app/Contents/Resources/pets
	cp .build/PawPet-universal .build/Release/PawPet.app/Contents/MacOS/PawPet
	cp Info.plist .build/Release/PawPet.app/Contents/
	cp .build/AppIcon.icns .build/Release/PawPet.app/Contents/Resources/
	if [ -d "$(LOCAL_DAFEIYU)" ]; then /usr/bin/ditto --norsrc "$(LOCAL_DAFEIYU)" .build/Release/PawPet.app/Contents/Resources/pets/dsh-dafeiyu; fi
	for p in ohmy-chiikawa ohmy-hachiware pixel-chiikawa pixel-hachiware phrolova-nuonuo phrolova-violin; do \
		if [ -d "$(HOME)/Library/Application Support/PawPet/pets/$$p" ]; then \
			/usr/bin/ditto --norsrc "$(HOME)/Library/Application Support/PawPet/pets/$$p" ".build/Release/PawPet.app/Contents/Resources/pets/$$p"; \
		fi; \
	done
	codesign --force --deep --sign - --timestamp=none .build/Release/PawPet.app
	codesign --verify --strict .build/Release/PawPet.app
	/usr/bin/ditto -c -k --norsrc --keepParent .build/Release/PawPet.app dist/PawPet-v$(VERSION)-macOS-Universal.zip
	rm -rf .build/Release
	ls -lh dist/PawPet-v$(VERSION)-macOS-Universal.zip

.build/tests: Sources/PetCatalog.swift Sources/SystemSensors.swift Sources/PetBrain.swift Tests/PetTests.swift
	mkdir -p .build
	$(SWIFTC) -target $(ARCH)-apple-macosx13.0 Sources/PetCatalog.swift Sources/SystemSensors.swift Sources/PetBrain.swift Tests/PetTests.swift -o $@

test: .build/tests
	plutil -lint Info.plist
	.build/tests

.build/menu-tests: $(filter-out Sources/main.swift,$(SOURCES)) Tests/PetMenuTests.swift Makefile
	mkdir -p .build
	$(SWIFTC) -target $(ARCH)-apple-macosx13.0 $(filter %.swift,$^) -o $@

test-menu: .build/menu-tests
	.build/menu-tests

clean:
	rm -rf .build dist
