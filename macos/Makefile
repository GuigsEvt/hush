.PHONY: build test test-backend app icon dmg run clean

build:
	swift build

test: test-backend
	swift test

test-backend:
	cd .. && venv/bin/python -m pytest tests -q

app:
	scripts/bundle.sh

icon:
	scripts/icon.sh

dmg:
	scripts/dmg.sh

run: app
	open dist/Hush.app

clean:
	rm -rf .build dist
