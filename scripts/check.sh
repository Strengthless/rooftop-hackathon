#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/checks build/module-cache
swiftc -module-cache-path build/module-cache Shared/Protocol.swift Shared/OpticalFlow.swift Shared/PointerMath.swift Tests/CoreChecks.swift -o build/checks/core
build/checks/core
swiftc -module-cache-path build/module-cache Shared/Protocol.swift Shared/Connection.swift Shared/PeerDiscovery.swift Tests/NetworkChecks.swift -o build/checks/network
build/checks/network
swiftc -module-cache-path build/module-cache Shared/Protocol.swift Shared/Connection.swift macOS/USBCableBridge.swift Tests/USBCableChecks.swift -o build/checks/usb
python3 scripts/check_usb.py build/checks/usb
swiftc -module-cache-path build/module-cache Shared/MotionPointer.swift Shared/PointerMath.swift Tests/MotionChecks.swift -o build/checks/motion
build/checks/motion
