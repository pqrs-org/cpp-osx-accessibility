all:
	xcodebuild -project AccessibilityMonitorExample.xcodeproj -scheme AccessibilityMonitorExample -configuration Release -derivedDataPath "$(CURDIR)/build/DerivedData" CONFIGURATION_BUILD_DIR="$(CURDIR)/build/Release" CODE_SIGNING_ALLOWED=NO build

codesign: all
	../scripts/codesign.sh build/Release

clean:
	rm -rf build

run: codesign
	open ./build/Release/AccessibilityMonitorExample.app
