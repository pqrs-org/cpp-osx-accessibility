all:
	xcodebuild test -project AccessibilityMonitorTests.xcodeproj -scheme AccessibilityMonitorTests -destination 'platform=macOS' -derivedDataPath "$(CURDIR)/build/DerivedData" CODE_SIGNING_ALLOWED=NO

clean:
	rm -rf build
