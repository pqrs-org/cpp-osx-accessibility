CLANG_FORMAT_FILES = \
	'*.h' \
	'*.hpp' \
	'*.hpp.in' \
	'*.iig' \
	'*.mm' \
	'*.cpp' \
	':(exclude)vendor/**'

all: format

.PHONY: format
format: clang-format swift-format swiftlint xcode-project-format
	clang-format -i -- vendor/pqrs-vendor-lock.json

clang-format:
	git ls-files -z -- $(CLANG_FORMAT_FILES) | xargs -0 clang-format -i

swift-format:
	git ls-files -z -- '*.swift' | xargs -0 swift-format -i

swiftlint:
	swiftlint

.PHONY: xcode-project-format
xcode-project-format:
	xcrun xcprojformatter --update example-app/AccessibilityMonitorExample.xcodeproj
	xcrun xcprojformatter --update tests/swift/AccessibilityMonitorTests.xcodeproj
