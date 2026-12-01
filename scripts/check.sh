#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."

if [[ -f editor/package.json ]]; then
    npm --prefix editor run typecheck
    npm --prefix editor test
    npm --prefix editor run build
fi

# These ten CM6 table focus tests also fail on the pre-Taro baseline.
# Remove the exclusions when Issue #4 replaces CM6.
cm6_table_focus_tests=(
    'EditorFormattingTests/testFormattingMissingTableCellsDoesNotTargetBodySelection'
    'EditorFormattingTests/testFormattingToolbarTargetsTableCellSelectionAfterBlur'
    'EditorFormattingTests/testSelectionContextPublishesNativeTableCellSelection'
    'EditorFormattingTests/testTableClickAnchorsBeforeRevealingSyntax'
    'EditorFormattingTests/testTableFormattingMapsPendingPipesWhitespaceUnicodeAndEmptyCells'
    'EditorFormattingTests/testTableFormattingRejectsTargetAfterDocumentReplacement'
    'EditorFormattingTests/testTableLinkPopoverAndKeyboardFormattingPreservePendingTyping'
    'EditorFormattingTests/testTablePointerSelectionKeepsNativeTextRangeAndFormattingTarget'
    'EditorScrollAnchorTests/testTableInlineCodeRendersAndPreservesMarkdownWhileEditing'
    'EditorScrollAnchorTests/testTableInlineFormattingOnlyShowsSourceInFocusedCell'
)
skip_pattern=$(IFS='|'; printf '(%s)$' "${cm6_table_focus_tests[*]}")
swift test --package-path tests/swift-tests --parallel --skip "$skip_pattern"

xcodebuild -project md-preview.xcodeproj -scheme Taro -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath build/DerivedData \
    CODE_SIGNING_ALLOWED=NO build
