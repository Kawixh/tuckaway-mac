#!/bin/sh
# Compiles the organizer with its self-check and runs it.
set -e
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
swiftc Tuckaway/Models/Category.swift Tuckaway/Services/Organizer.swift Tuckaway/Models/WatchedFolder.swift Tuckaway/Services/FolderScanner.swift Tuckaway/Services/AISorter.swift Tuckaway/Services/OpenRouter.swift Tuckaway/Models/AIConfig.swift Tuckaway/Models/SkipRule.swift Tuckaway/Services/SkipRules.swift Tuckaway/Services/RuleWriter.swift Tuckaway/Services/Trace.swift Checks/main.swift -o "$out/check"
"$out/check"
