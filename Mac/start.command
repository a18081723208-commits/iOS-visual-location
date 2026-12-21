#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc HelloWorld/Protocol.swift Mac/main.swift -o .build/TrackMac
if [[ $# == 0 ]]; then
  xcrun devicectl list devices || true
  read "target?请输入真机 Identifier，直接回车进入演练模式："
  set -- "${target:---demo}"
fi
if [[ "$1" != --test && "$1" != --loopback ]]; then
  echo "Mac 地址（en0）"
  ipconfig getifaddr en0 || true
fi
exec .build/TrackMac "$@"
