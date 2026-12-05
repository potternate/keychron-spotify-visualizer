.PHONY: all clean
all: build/keychron-color build/spotify-keychron build/keychron-beat

build:
	mkdir -p build

build/keychron-color: src/keychron-color.c build/keychron-beat-hid.o | build
	xcrun clang -O2 $^ -framework IOKit -framework CoreFoundation -o $@

build/spotify-keychron: src/spotify-keychron.swift src/track-palette.swift src/settings.swift src/keyboard-power.swift build/keychron-beat-hid.o | build
	xcrun swiftc -O $^ -framework IOKit -o $@

build/keychron-beat-hid.o: src/keychron-beat-hid.c | build
	xcrun clang -O2 -c $< -o $@

build/keychron-beat: src/keychron-beat.swift src/track-palette.swift src/settings.swift src/keyboard-power.swift build/keychron-beat-hid.o src/audio-capture.plist | build
	xcrun swiftc -O src/keychron-beat.swift src/track-palette.swift src/settings.swift src/keyboard-power.swift build/keychron-beat-hid.o -framework IOKit \
		-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker src/audio-capture.plist -o $@

clean:
	rm -rf build
