.PHONY: debug release test

debug:
	zig build

release:
	zig build -Doptimize=ReleaseFast

test:
	zig build test
