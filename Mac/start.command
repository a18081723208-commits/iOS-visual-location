#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc HelloWorld/Protocol.swift Mac/main.swift -o .build/TrackMac
if [[ $# == 0 ]]; then
  devices=$(xcrun devicectl list devices)
  print -r -- "$devices"
  ids=$(print -r -- "$devices" | awk '/physical[[:space:]]*$/ {for(i=2;i<NF;i++) if($i=="(UDID)" && $(i+1)=="connected") print $(i-1)}')
  if [[ -z "$ids" ]]; then
    echo "未找到 connected 真机。可执行 ./Mac/start.command 设备编号1 设备编号2"
    exit 1
  fi
  set -- "${(@f)ids}"
fi
if [[ "$1" != --test && "$1" != --loopback ]]; then
  echo "Mac 地址（en0）"
  ipconfig getifaddr en0 || true
fi
exec .build/TrackMac "$@"
