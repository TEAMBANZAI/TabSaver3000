#!/bin/zsh
# Runs the backup/restore logic against throwaway folders. Never touches Chrome.
set -e
cd "${0:A:h}"
mkdir -p build
xcrun swiftc -swift-version 5 Sources/{BackupStore,Plan}.swift Tests/main.swift -o build/tests 2> >(grep -v "xcodebuild\[" >&2)
build/tests
