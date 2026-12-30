.PHONY: build test test-backend tinyasr app icon dmg release run clean

build:
	swift build

test: test-backend
	swift test

test-backend:
	cd .. && venv/bin/python -m pytest tests -q

tinyasr:
	scripts/tinyasr.sh

app:
	scripts/bundle.sh

icon:
	scripts/icon.sh

dmg:
	scripts/dmg.sh

release:
	scripts/release.sh

run: app
	open dist/Hush.app

clean:
	rm -rf .build dist
