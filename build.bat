@echo off
setlocal
cd /d "%~dp0" || exit /b 1

set "mode=%~1"
if not defined mode set "mode=debug"
set "flags="
if /i "%mode%"=="debug"   set "flags=-debug"
if /i "%mode%"=="release" set "flags=-o:speed"
if /i "%mode%"=="profile" set "flags=-debug -o:speed -define:FEMTOLANE_PROFILE=true"
if /i "%mode%"=="test"    set "flags=-all-packages -overlay:tests/overlay.json"
if not defined flags (
    echo Usage: build.bat [debug^|release^|profile^|test] 1>&2
    exit /b 2
)

where /q bto-c || goto missing
where /q skd-llc || goto missing
if not exist build mkdir build
for %%n in (rect grid) do (
    bto-c -o build\%%n.sbc src\gui\render\shaders\%%n.bento || exit /b 1
    for %%s in (vs ps) do (
        skd-llc --opt --target=spirv --env=vulkan1.3 --entry=%%s -o build\%%n.%%s build\%%n.sbc || exit /b 1
    )
)
if /i "%mode%"=="test" (
    for %%s in (tests src) do (
        odin test %%s %flags% -out:build\%%s.exe || exit /b 1
    )
    exit /b 0
)
odin build src %flags% -out:build\femtolane.exe || exit /b 1
build\femtolane.exe --gui
exit /b %errorlevel%

:missing
echo Install Bento and Shokado (bto-c and skd-llc) on PATH: https://github.com/shokado/shokado 1>&2
exit /b 1
