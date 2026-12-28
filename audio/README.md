# RPM LEARN candidate audio inventory

The public repository deliberately includes ONLY the three audioText items from the currently promoted RLS-07 functional TEST lesson; nothing from unpublished AM22N master manuscripts is published here.

Extraction: node tools/audio-extract.mjs (read-only by default). For a candidate JSON file, node tools/audio-extract.mjs --write (creates audio/rls07-p0-audio-manifest.candidate.json, all status PENDING_HUMAN_QA).

Cost-only preparation: node tools/tts-batch.mjs --dry-run --provider=azure_neural_hd (also google_chirp3_hd / eleven_multilingual_v2). The paid execution flags are forbidden by code.

Integration adapter: product/audio-library.mjs accepts only human-approved, rights-cleared, SHA-checked MP3 references and uses browser CacheStorage for offline use. It is not connected to the public preview and is not a ready media publisher.

Private source-of-truth remains AM22N RLS-07/08/09 + their canonical recording ledgers in Google Drive. Do not import full manuscript texts or unreleased voice assets to this public GitHub repository without editorial and rights approval.
