#!/bin/sh
# With only Command Line Tools installed, SwiftPM sometimes fails to find the swift-testing macro plugin
# after a plain `swift build`; passing the plugin path makes it deterministic.
cd "$(dirname "$0")" && exec swift test -Xswiftc -plugin-path -Xswiftc \
  /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing "$@"
