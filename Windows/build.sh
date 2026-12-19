#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build
if [ ! -f .build/json.hpp ]; then
  curl -fsSL https://raw.githubusercontent.com/nlohmann/json/v3.12.0/single_include/nlohmann/json.hpp -o .build/json.hpp
fi
echo 'aaf127c04cb31c406e5b04a63f1ae89369fccde6d8fa7cdda1ed4f32dfc5de63  .build/json.hpp' | shasum -a 256 -c -
python3 shader.py
if command -v glslc >/dev/null; then
  glslc -x hlsl -fshader-stage=compute -fentry-point=drawSky Sky.hlsl -o .build/test.spv
fi
c++ -std=c++17 -I.build -O1 test.cpp -o .build/test
.build/test
x86_64-w64-mingw32-windres Astra.rc .build/res.o
x86_64-w64-mingw32-g++ -std=c++17 -I.build -O2 -Wall -Wextra -municode -mwindows -static -s main.cpp .build/res.o -ld3d11 -ld3dcompiler_47 -lwtsapi32 -lcomdlg32 -lcomctl32 -o .build/Astra.exe
