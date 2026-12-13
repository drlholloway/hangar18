# Hangar 18 (OBD2Tech) task runner (https://github.com/casey/just). `just --list`.

set shell := ["bash", "-cu"]
export PATH := "/opt/homebrew/bin:" + env_var("PATH")

packages := "packages/obd2_protocol packages/obd2_transport packages/obd2_log packages/obd2_device tools/obd2_cli"

# fetch dependencies for the whole workspace
get:
    dart pub get

# static analysis everywhere
analyze:
    dart analyze
    cd apps/obd2tech && flutter analyze

# run every test suite
test:
    for p in {{packages}}; do (cd $p && dart test); done
    cd apps/obd2tech && flutter test

format:
    dart format .

# render the main screens to docs/screenshots (macOS: uses the system Arial fonts)
screenshots:
    cd apps/obd2tech && SCREENSHOTS=1 flutter test test/app_test.dart --update-goldens

run-macos:
    cd apps/obd2tech && flutter run -d macos

run-android:
    cd apps/obd2tech && flutter run -d android

build-macos:
    cd apps/obd2tech && flutter build macos --release

build-apk:
    cd apps/obd2tech && flutter build apk --release

# redraw the icon masters (uv fetches Pillow) and regenerate every platform's icon set
icons:
    uv run --python 3.11 --with pillow packaging/icon/make_icon.py
    cd apps/obd2tech && dart run flutter_launcher_icons

# compile the CLI to build/obd2
cli:
    mkdir -p build && dart compile exe tools/obd2_cli/bin/obd2.dart -o build/obd2

# digest a session log for analysis: signals, trouble codes, errors
summarize *ARGS:
    cd tools/obd2_cli && dart run bin/obd2.dart summarize {{ARGS}}

# a session log as a table: just csv FILE --fill -o out.csv
csv *ARGS:
    cd tools/obd2_cli && dart run bin/obd2.dart csv {{ARGS}}

# list serial ports that might be an adapter (paired Bluetooth or USB)
ports:
    cd tools/obd2_cli && dart run bin/obd2.dart ports

# log from the terminal: just log --port /dev/cu.OBDII (or --demo)
log *ARGS:
    cd tools/obd2_cli && dart run bin/obd2.dart log {{ARGS}}

# copy logs from a phone on USB (with "Copy logs to Documents/Hangar18" on) to ~/Documents/Hangar18
pull-logs:
    #!/usr/bin/env bash
    set -euo pipefail
    adb="$(command -v adb || echo /opt/homebrew/share/android-commandlinetools/platform-tools/adb)"
    mkdir -p "$HOME/Documents/Hangar18"
    "$adb" pull -a /sdcard/Documents/Hangar18/. "$HOME/Documents/Hangar18/"
