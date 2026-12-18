#!/usr/bin/env bash
# Builds and runs the styled-export (backdrop) checks against the app's own
# sources.
#
# Not part of the CI build, for the same reason as its sibling: the app has no
# test target, and this is a standalone executable rather than a scheme
# xcodebuild knows about. Run it when `Backdrop` or `Exporter` is touched.
set -euo pipefail

cd "$(dirname "$0")/.."
out="$(mktemp -d)/verify-backdrop"

xcrun swiftc -O -target "$(uname -m)-apple-macos15.0" -o "$out" \
    Pinpoint/AgentTextFormat.swift \
    Pinpoint/Backdrop.swift \
    Pinpoint/AXSnapshot.swift \
    Pinpoint/CaptureRecord.swift \
    Pinpoint/Exporter.swift \
    Pinpoint/FileHandoff.swift \
    Pinpoint/HandoffContract.swift \
    Pinpoint/HandoffDocument.swift \
    Pinpoint/HandoffDocumentBuilder.swift \
    Pinpoint/Markup.swift \
    Pinpoint/MarkupMetrics.swift \
    Pinpoint/Pin.swift \
    Pinpoint/PinStyle.swift \
    Pinpoint/Redaction.swift \
    Pinpoint/TaskPreset.swift \
    Pinpoint/TextRecognizer.swift \
    Pinpoint/Theme.swift \
    scripts/verify-backdrop.swift

exec "$out"
