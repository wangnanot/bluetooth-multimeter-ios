#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -f "$out/MeterTests"; rmdir "$out"' EXIT
swiftc -parse Multimeter/*.swift
case "$(uname -s)" in
  Linux) set -- -static-stdlib ;;
  Darwin) set -- -target "$(uname -m)-apple-macosx14.0" ;;
  *) set -- ;;
esac
swiftc "$@" Multimeter/MeterCore.swift Multimeter/MeterStore.swift Multimeter/MeterHub.swift Multimeter/Trace.swift Tests/main.swift -o "$out/MeterTests"
"$out/MeterTests"
