# AIChat for Windows

## Run

Open `dist/AIChat.exe`. Python is not required for the packaged app.
Choose **Настройки**, enter your API Base URL and key, then **Обновить модели**.
Settings, photos and history are stored in `%LOCALAPPDATA%\AIChat`.
Existing `settings.json` and `chats.json` beside the old executable are imported on first launch.

## Build and checks

```powershell
python -m pip install -r Windows/requirements.txt
python -m unittest discover -s Windows -p test_app.py -v
python Windows/build.py
```

`AIChat.exe --smoke-test` launches the UI and a local page in bundled QtWebEngine, writes `smoke-result.json` to the data directory, then exits. Set `AICHAT_DATA_DIR` to a temporary directory for this check.

## Included

- Streaming chat, real provider reasoning, three answer formats, five photos per message.
- Search, pin, rename, delete, edit, regenerate, drafts, copying and voice playback.
- Atomic history writes; generation is tied to chat/message UUIDs.
- Up to 15 transient-error attempts; no automatic retry after partial answer text.
- Markdown, tables, arithmetic code blocks, notebook marks, diagrams and questions above words.
- Fractions, percentages, multiplication columns, division with remainder and average grades.
- Text tools, local solution archive, multipage PDF/text/JSON export, photos to PDF.
- Embedded МЭШ website and account-profile/homework retrieval.

## Verification boundaries

МЭШ account login and homework API responses require a real account and have not been verified end to end. CDZ submission is performed on the website. Windows is a native Qt port: pixel-for-pixel equivalence with SwiftUI is not claimed. iOS-only features such as camera capture and the full settings collection are not all ported.
