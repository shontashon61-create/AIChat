# Verification record

## Automated coverage

Swift regression executable (`Tests/run-swift.sh`, macOS): legacy history defaults, round-trip persistence, message ownership, deleted-session callbacks, damaged-file recovery, stream parsing/errors, final-chunk truncation, answer-mode precedence, image-caption payload, arithmetic edge cases.

Python/Qt (`python -m unittest discover -s Windows -p test_app.py -v`): ten checks covering 401 without retry, partial-stream preservation, SSE and JSON completion, truncation, 15-attempt cap, captions/modes, atomic writes, a real localhost HTTP/SSE round trip, UI switching/cancellation/editing/rendering, and multipage PDF export with the final line retained.

Windows source smoke check: native Qt window and embedded Chromium loaded a local page successfully. The check writes machine-readable results and a screenshot to an isolated data directory. No real API key or МЭШ session is used in tests.

Packaged Windows executable: `Windows/dist/AIChat.exe` (236,880,888 bytes) exited with code 0 under `--smoke-test`; its result contained `webengine: true`. This confirms the bundled Qt/Chromium runtime launches without a Python installation being invoked.

## Manual visual inspection

Windows screenshot inspected at 1180×820. Russian fonts, conversation layout, double underline, diagram arrows and composer controls were visible. An offscreen-platform font failure was isolated to the test platform; the Windows-native rendering check uses the native platform plugin.

## Account-dependent checks

Paid model responses, photo recognition accuracy, МЭШ sign-in with a real student/parent account, profile schema compatibility, homework API access and CDZ website submission have not been verified end to end. Build/test success does not establish those outcomes.
