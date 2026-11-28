#!/bin/zsh
# Synthetic fixtures only. Keep logs outside the distributable app.
set -euo pipefail
cd "${0:A:h:h}"
report_dir="${1:-.swift-build/performance}"
mkdir -p "$report_dir"
{
    date -u +'%Y-%m-%dT%H:%M:%SZ'
    sw_vers
    uname -m
    sysctl -n machdep.cpu.brand_string hw.memsize
    xcrun swift --version
    xcodebuild -version
    git rev-parse HEAD
    git status --short
    shasum -a 256 Sources/LDClipboard/**/*.swift Tests/LDClipboardTests/*.swift Makefile Package.swift
} > "$report_dir/environment.txt"
swift test --scratch-path .swift-build -c release --filter 'testHTMLDelimiterScalingBenchmark|testSearchColdAndWarmLatencyForRepresentativeHistories|testStorageBatchBenchmark' 2>&1 | tee "$report_dir/synthetic.log"
