# Swift tests

Run the Swift helper tests from the repository root.

```sh
swift test --package-path tests/swift-tests --parallel
```

The SwiftPM target compiles symlinked app sources. Its tests cover editor bridge payloads, asset paths, outline trees, theme and layout CSS, file watching, and native preferences. TipTap behavior and bundle delivery are covered by Vitest and Playwright under `editor/`.

Set `MDP_TEST_TIMING` to a file path to collect per-test timings. Run `python3 tests/test-timing-report.py "$MDP_TEST_TIMING"` to format them.
