CLT_PATH := /Library/Developer/CommandLineTools
XCODE_SELECT ?= $(shell xcode-select -p)

# Without Xcode, `swift test` does not find the Testing module on its own.
ifeq ($(XCODE_SELECT),$(CLT_PATH))
TEST_FLAGS := -Xswiftc -F -Xswiftc $(CLT_PATH)/Library/Developer/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_PATH)/Library/Developer/Frameworks
endif

PREFIX ?= $(HOME)/.local
BINDIR := $(PREFIX)/bin

.PHONY: build test install

# The linker only embeds the Info.plist; signing again binds it and names the program after
# its bundle identifier (`codesign -dvv` then shows `Info.plist entries=`).
build:
	swift build -c release
	codesign --force -s - .build/release/wifinap

test:
	swift test $(TEST_FLAGS)

# The new program goes in as a new file next to the old one, then `mv` replaces it:
# on Apple Silicon the kernel ends a process whose program file is overwritten in place.
install: build
	mkdir -p "$(BINDIR)"
	cp .build/release/wifinap "$(BINDIR)/.wifinap.new"
	mv -f "$(BINDIR)/.wifinap.new" "$(BINDIR)/wifinap"
	"$(BINDIR)/wifinap" install
