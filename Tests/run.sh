#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

swiftc -swift-version 5 PickupCodes/Models/PickupPlatform.swift \
    PickupCodes/Models/PickupRecords.swift PickupCodes/Models/BetaFeatures.swift \
    PickupCodes/Services/CustomRules.swift PickupCodes/Services/PickupCodeParser.swift Tests/PickupCodeParserTests.swift \
    -o "$test_dir/parser-tests"
"$test_dir/parser-tests"

swiftc -swift-version 5 PickupCodes/Models/PickupPlatform.swift \
    PickupCodes/Models/PickupRecords.swift PickupCodes/Models/BetaFeatures.swift PickupCodes/Services/BackupService.swift \
    Tests/PickupRecordsTests.swift -o "$test_dir/records-tests"
"$test_dir/records-tests"

swiftc -swift-version 5 PickupCodes/Services/PlatformJump.swift \
    PickupCodes/Services/UpdateChecker.swift Tests/ServiceTests.swift \
    -o "$test_dir/service-tests"
"$test_dir/service-tests"

set --
if [ "$(uname -s)" = Linux ]; then
    set -- -I Tests/Linux Tests/Linux/Support.swift
fi
swiftc -swift-version 5 "$@" PickupCodes/Models/PickupPlatform.swift \
    PickupCodes/Models/PickupRecords.swift PickupCodes/Models/BetaFeatures.swift PickupCodes/Services/BackupService.swift \
    PickupCodes/Models/PickupCode.swift Tests/PickupStoreTests.swift \
    -o "$test_dir/store-tests"
"$test_dir/store-tests"
set -- "$@" PickupCodes/Models/PickupPlatform.swift \
    PickupCodes/Models/PickupRecords.swift PickupCodes/Models/BetaFeatures.swift PickupCodes/Services/BackupService.swift \
    PickupCodes/Models/PickupCode.swift PickupCodes/Services/CustomRules.swift PickupCodes/Services/PickupCodeParser.swift \
    PickupCodes/Services/AIParser.swift PickupCodes/Services/AutoImport.swift
for suite in UserJourneyTests RecognitionFlowTests; do
    swiftc -swift-version 5 "$@" "Tests/$suite.swift" -o "$test_dir/$suite"
    "$test_dir/$suite"
done
