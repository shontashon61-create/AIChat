# AIChat — reliability update

- Migrated legacy chat history, atomic saves and recovery backups.
- Bound streamed replies to chat/message IDs; cancellation and deletion no longer redirect replies.
- Three answer modes, retained photo captions, explicit unreadable-task instructions.
- Real provider reasoning, bounded transient retries, explicit truncated-stream errors.
- Corrected multiplication alignment, decimal percentages and fraction validation.
- Multipage text PDF export and aspect-preserving photo PDF export.
- Real Mellstroy photo assets and notebook annotations.
- Rebuilt Windows app with Qt: history/search/pins, photos, streaming, study tools, archive, PDF export, voice playback and embedded МЭШ website.

## Checks

Windows: ten automated regression checks pass, including localhost HTTP/SSE, native UI checks and a multipage PDF with its final line retained. Packaged executable launches successfully and loads a local page in bundled QtWebEngine.

## Installation

- **Windows:** download and launch `AIChat.exe`. Enter your API key and choose a model in the app. No separate Python installation is needed.
- **iPhone:** `AIChat-unsigned.ipa` is unsigned and requires your usual signing/sideloading setup.

## Verification boundaries

МЭШ account access and CDZ submission have not been verified with a real account. Windows is a native port, not a pixel-identical SwiftUI copy; the full iOS settings and camera workflow are not all ported. Model accuracy and photo recognition depend on the selected provider/model.
