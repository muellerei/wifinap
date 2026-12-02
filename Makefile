CLT_PATH := /Library/Developer/CommandLineTools
XCODE_SELECT ?= $(shell xcode-select -p)

# Without Xcode, `swift test` does not find the Testing module on its own.
ifeq ($(XCODE_SELECT),$(CLT_PATH))
TEST_FLAGS := -Xswiftc -F -Xswiftc $(CLT_PATH)/Library/Developer/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_PATH)/Library/Developer/Frameworks
endif

.PHONY: build test

build:
	swift build -c release

test:
	swift test $(TEST_FLAGS)
