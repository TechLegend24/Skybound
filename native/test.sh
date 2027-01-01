#!/bin/bash
# Checks for the physics, map maths, missions, routes and FlightGear reader. Takes about half a minute.
set -euo pipefail
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swiftc -O -o "$T/t" Sources/Geo.swift Sources/Physics.swift Sources/Shapes.swift Sources/Compress.swift Tests/main.swift &
A=$!
swiftc -Onone -swift-version 5 -target "$(uname -m)-apple-macos14.0" -o "$T/g" $(ls Sources/*.swift | grep -v '/main.swift') Tests/game/main.swift 2> "$T/log" || { grep error: "$T/log"; exit 1; }
wait $A
"$T/t" "$@"
"$T/g" Tests/sample/tester
