#!/bin/bash
# swift test on a Command Line Tools-only toolchain (no Xcode): the Testing macro plugin needs an explicit path.
exec swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing "$@"
