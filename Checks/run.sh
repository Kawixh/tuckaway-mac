#!/bin/sh
# Compiles the organizer with its self-check and runs it.
set -e
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
swiftc Tuckaway/Models/Category.swift Tuckaway/Services/Organizer.swift Checks/main.swift -o "$out/check"
"$out/check"
