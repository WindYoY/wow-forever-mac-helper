#!/bin/zsh
set -e
cd "$(dirname "$0")"
if [ ! -x "./clicker" ] || [ "clicker.swift" -nt "./clicker" ]; then
  echo "正在编译 clicker.swift ..."
  swiftc clicker.swift -o clicker
fi
./clicker
