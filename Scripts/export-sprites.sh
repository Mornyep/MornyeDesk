#!/bin/zsh
# 把像素小人导出成 PNG / SVG。默认输出到 exports/robot。
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-exports/robot}"
bin="$(mktemp -d)/export-sprites"
swiftc -O -o "$bin" Scripts/export-sprites/main.swift MornyeDesk/Core/*.swift
"$bin" "$out"
rm -f "$bin"
