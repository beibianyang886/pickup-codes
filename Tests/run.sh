#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

swiftc -swift-version 5 PickupCodes/Models/PickupPlatform.swift \
    PickupCodes/Services/PickupCodeParser.swift Tests/PickupCodeParserTests.swift \
    -o "$test_dir/parser-tests"
"$test_dir/parser-tests"

swiftc -swift-version 5 PickupCodes/Models/PickupPlatform.swift \
    PickupCodes/Models/PickupRecords.swift PickupCodes/Services/BackupService.swift \
    Tests/PickupRecordsTests.swift -o "$test_dir/records-tests"
"$test_dir/records-tests"

if [ "$(uname -s)" = Darwin ]; then
    swiftc -swift-version 5 PickupCodes/Models/PickupPlatform.swift \
        PickupCodes/Models/PickupRecords.swift PickupCodes/Services/BackupService.swift \
        PickupCodes/Models/PickupCode.swift Tests/PickupStoreTests.swift \
        -o "$test_dir/store-tests"
    "$test_dir/store-tests"
else
    echo '当前平台缺少 Apple 框架，跳过 macOS 存储集成测试。'
fi
