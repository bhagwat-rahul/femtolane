#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"

case ${1:-debug} in
    debug)   flags=(-debug) ;;
    release) flags=(-o:speed) ;;
    profile) flags=(-debug -o:speed -define:FEMTOLANE_PROFILE=true) ;;
    test)    flags=(-all-packages -overlay:tests/overlay.json) ;;
    *) echo 'Usage: ./build.sh [debug|release|profile|test]' >&2; exit 2 ;;
esac

if ! command -v bto-c >/dev/null || ! command -v skd-llc >/dev/null; then
    echo 'Install Bento and Shokado (bto-c and skd-llc) on PATH: https://github.com/shokado/shokado' >&2
    exit 1
fi

case $(uname -s) in
    Darwin) target=air; env=macos14 ;;
    Linux)  target=spirv; env=vulkan1.3; flags+=(-extra-linker-flags:-ldbus-1) ;;
    *) echo 'Expected macOS or Linux. On Windows use build.bat.' >&2; exit 1 ;;
esac

mkdir -p build
for name in rect grid; do
    bto-c -o "build/$name.sbc" "src/gui/render/shaders/$name.bento"
    for stage in vs ps; do
        skd-llc --opt --target="$target" --env="$env" --entry="$stage" -o "build/$name.$stage" "build/$name.sbc"
    done
done
if [[ ${1:-} == test ]]; then
    for suite in tests src; do
        odin test "$suite" "${flags[@]}" -out:"build/$suite.bin"
    done
    exit 0
fi
odin build src "${flags[@]}" -out:build/femtolane
exec build/femtolane --gui
