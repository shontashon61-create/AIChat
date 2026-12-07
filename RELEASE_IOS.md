# AIChat — iPhone update

## Saved providers
- Add, edit and delete named OpenAI-compatible provider profiles in Settings.
- Each profile retains its endpoint, API key, selected model, checking model and cached model list.
- Switch providers from the chat model menu; selection survives app relaunch.
- The existing single-provider configuration migrates automatically.
- A response from an old model-list request cannot overwrite another provider's models.

## Everyday use
- Text and photo drafts survive chat switching and relaunch.
- Retry targets the selected answer's original question, including its photos.
- A compact actions menu leaves more room for the model name.
- Search the provider model list or enter an exact custom model ID.
- Setup is available directly from the empty-connection banner.
- Error details are shown alongside a partial response.
- Photo selection preserves the order selected in the gallery.

## History and study materials
- Export and restore a JSON backup with chats, photo attachments and drafts.
- Import adds new chat IDs without replacing existing conversations.
- Export a conversation's text as a multipage PDF from its history context menu.
- Textbooks and writing-style preferences are editable in Settings.
- Photo PDF pages have stable identities when rotating and reordering.

## Correctness
- Added the iOS permission description required to save photos to the gallery.
- Improved theme contrast for readable text on message bubbles.
- Kept numbers inside diagram labels instead of treating them as coordinates.
- Reject nonfinite diagram coordinates and clamp invalid sizes.
- Model refresh preserves a manually selected model and ignores results from changed connection settings.

The IPA is unsigned and needs signing/sideloading. МЭШ sign-in and homework access still require real-account verification; no automatic CDZ submission is claimed.
