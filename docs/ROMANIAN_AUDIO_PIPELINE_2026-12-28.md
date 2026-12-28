# RPM LEARN — Romanian voice/audio pipeline candidate (28.12.2026)

STATUS: PREPARATION ONLY · 0 real audio renders · 0 paid API calls · 0 human-approved voice clips · no publication.
No change to the owner-approved current UI. Browser speechSynthesis is a preview-only fallback.

## 1. Source extraction and actual coverage

- Promoted RPM product: script tools/audio-extract.mjs imports canonical/s2b/v2.6/fixture.mjs and extracts EVERY explicit audioText field, not arbitrary interface text. Current lesson RLS07-P0-HELP-01 has exactly 3 required utterances: E01 "Nu înțeleg.", E04 "Repetați, vă rog.", E06 "Mai încet, vă rog.". Two variants per utterance (slow and normal) = 6 candidate renders. Nothing is claimed as generated.
- Larger adult curriculum is a separate AM22N READ-ONLY source inventory: RLS-07 16+ preA1 learner master P0–P10 (P7–P10 editorial queue in observed manuscript), RLS-08 16+ A1 media-integrated manuscript (states 22 canonical audio scripts and 0/22 accepted final recordings), RLS-09 16+ A2 separate recording ledger/prosody runtime. NO adult source is automatically promoted to the RPM public repository. Private audio inventory must be reconciled with AM22N source Asset Registry and its existing recording ledger. Do not copy entire unpublished manuscript into public repo.
- Extraction of the 3 currently promoted fields is complete. Extraction of all adult manuscript scripts is NOT asserted complete until source registry reconciliation and explicit curriculum-release approval.

## 2. Pricing comparison, list rates verified 28.12.2026

| Candidate | Official list indicator (USD) | Example 100,000 input characters | Notes |
| --- | ---: | ---: | --- |
| Azure Speech Neural HD | $22 / 1,000,000 characters | $2.20 | Romanian HD voice availability and region/SSML support need live verification. |
| Google Cloud Chirp 3 HD | $30 / 1,000,000 characters | $3.00 | ro-RO voices exist; availability and supported style controls depend on model. |
| ElevenLabs multilingual models | $0.08 / 1,000 characters | $8.00 | $0.04 / 1,000 on Flash/Turbo; commercial usage/licensing and plan minimum need review. |

Sources: Microsoft official https://techcommunity.microsoft.com/blog/azure-ai-foundry-blog/azure-speech-%E2%80%93-neural-hd-text-to-speech-recent-voice-updates/4505380 ; Azure Romanian voices https://learn.microsoft.com/en-us/azure/ai-services/speech-service/language-support ; Google https://cloud.google.com/text-to-speech/pricing and https://docs.cloud.google.com/text-to-speech/docs/list-voices-and-types ; ElevenLabs https://elevenlabs.io/pricing/api . Rates exclude taxes, region variance, minimum subscriptions, regenerations, storage, request charges or contract details; not a quote.
- Operational decision: choose 2–3 candidate voices and listen blind to a teacher-reviewed set before selecting provider; price alone cannot determine pronunciation quality.
- No account is created, no API key is requested, no paid generation happens in this PR. Script tools/tts-batch.mjs emits deterministic OFFLINE cost/job plan and fails with exit code 2 on --execute, --generate or --upload.

## 3. Asset production and version lock

Read-only AM22N source -> editorial text+diacritics review -> SHA256 text lock -> script manifest (adult lane and artifact provenance) -> approved commercial voice/rights -> offline TTS render job -> human teacher listens with native speaker -> two approved files slow/normal -> checksum/byte audit -> cache -> controlled pilot -> approved PWA release.
- The teacher must approve EACH audio text and EACH voice render. Signed reviewer, time, source artifact, license basis and SHA256 required. Rejection means no render may play as an approved model.
- Dialogues should use two human/AI voices when pedagogically useful, not arbitrary voice switches. Preserve safe pacing; avoid distorted pseudo-slow audio that changes phonemes.
- Avoid auto-generation of full AM22N content from drafts/release-unaccepted scripts, even when present in Drive. No third-party benchmark copyrighted wording copied.
- Runtime module product/audio-library.mjs is a **prepared** SHA-verified offline loader, not wired to live preview. Manifest default denies (releaseStatus=BLOCKED_NO_APPROVED_AUDIO); no English/foreign voice fallback accepted in release.
- Offline cache test uses synthetic bytes only. Real PWA service-worker pre-caching/manifest version and Safari/Android downloads require later browser testing with licensed accepted MP3 assets.
- Minimum formats: MP3 mono 48–96 kbps for broad offline compatibility, optional Opus for space; sample rate consistent and normalized without clipping. Retain lossless masters and proof of rights in private storage.

## 4. Pronunciation QA checklist (each clip)

1. Native Romanian comprehension without visible transcript, ideally two independent reviewers.
2. Correct diacritics (ă, â, î, ș, ț); non-ASCII input preserved exactly.
3. Stress, vowel length, consonant articulation, elision and natural rhythm for beginner 16+.
4. Distinguish imperative/polite forms: "Repetați, vă rog", "Mai încet, vă rog", "Nu înțeleg".
5. Proper treatment of numerals, time, prices, dates, currency, acronyms, workplace/safety vocabulary.
6. Slow version remains *natural and intelligible*, not time-stretched/distorted; normal is controlled but realistic.
7. Dialogue turn attribution, names and speaker separation are consistent; never synthesize real learner personal details.
8. No clipping, noise, artifacts, click, truncation, long silence or volume spikes; loudness consistent.
9. Files open offline on Android Chrome, iOS Safari and desktop; refresh and airplane-mode tests.
10. Teacher signs approved text/version, performer/model/version/licensing and asset SHA; any later change triggers new QA.

Acceptance: 100% script/asset mapping, 0 missing required clips, 0 unauthorized assets, >=95% beginner comprehension in blind tests on a pre-registered sample, 100% teacher approval, no foreign pronunciation, no autoplay legal-minute credit.

## 5. Next gates

Owner approves ONE provider or a 3-provider short listening sample and its capped external budget; rights terms accepted. AM22N owner/editor releases adult audio scripts for export into RPM. Then generate sample audio, teacher blind review, validate full inventory, test offline service-worker and optionally publish only with explicit owner release approval.
