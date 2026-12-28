# RPM LEARN — pilot, criteria și release decision candidate (28.12.2026)

STATUS: PLAN ONLY. No invitations, contact, real identities, employer data, public release, or certifications. TEST uses synthetic identities only.

## 1. Conditional pilot population and governance

- Proposed controlled pilot: 18–24 adult learners (16+ RLS-07, preferably 18+ for the actual employment pilot), split across 2–3 willing employers, with 2 trained Romanian-language teachers and 1 employer administrator per tenant; include diverse native languages, devices, literacy and shift patterns. Actual selection needs lawful basis/consent process and accessibility screening.
- Each employer remains responsible for statutory obligations; pilot app must not replace any mandatory real training until counsel signs conditions. Separate real courses managed outside the TEST app if legal obligations are live.
- Named roles before recruiting: pilot owner, privacy lead, technical operations lead, education QA lead, independent legal reviewer and incident contact. No one has been contacted.

## 2. Pilot stages

G0 prerequisites: approved Legal Product Blueprint, rights-cleared curriculum, signed DPA and privacy notices, operational tenant backend/OIDC, backup restore test, security/RLS and GDPR review, teacher attendance protocol, accessible voice. Without G0, run only synthetic TEST.
G1 internal dry-run (5 working days): 2 teachers + 2 staff simulate complete learner/teacher/employer path, offline refresh, retry, rejected teacher review, deletion request, export, backup restoration; no personal data.
G2 consented limited pilot (proposed 3–4 weeks): onboard 18–24 learner volunteers and 2–3 employers only after G0; observe weekly scheduled sessions, teacher review, comprehension, reports, support, audit logs, retention and accessibility.
G3 independent audit (5 working days): verify evidence pack against raw source hashes, sample every tenant, run penetration/security and recovery drills, legal and pedagogical acceptance.
G4 documented owner go/no-go: no auto-promote. Production deployment, domain, account provisioning, paid services, legal compliance messaging and certificates require separate explicit authorization.

## 3. Acceptance gates and thresholds (proposed, measurable)

SAFETY — hard zero-tolerance: 0 cross-tenant/cross-role leaks; 0 unreviewed speaking auto approvals; 0 XP/screen-time converted into statutory time; 0 unauthorized compliance/real certificate issuance; 0 P0/P1 security flaws; 0 child-lane content in adult tracks; no unauthorised data retention; every denied action leaves audit evidence.
FUNCTIONAL — >=95% invited learners finish the first guided lesson without staff rescue; >=90% correctly understand the next learner action; 100% correct resume after page reload in deterministic browser test set; >=99.5% crash-free pilot sessions; 100% teacher decisions reflected in replay and learner state; 100% report totals reconcile with approved session logs (sample every tenant).
AUDIO — 100% source-locked scripts and human approved assets, >=95% blind phrase comprehension from a representative bilingual sample at normal speed (predefine sample size), slow-mode judged intelligible, zero foreign or clipped phonemes, 100% offline replay on selected Android/iOS builds.
PRIVACY/OPS — 100% tenant membership and privilege-revocation test cases PASS; data export/erasure work only per legal schedule; backup restoration verified against audit hashes within pilot RPO 24h / RTO 24h targets; incident drills logged; signed DPA and processor region evidence.
ACCESSIBILITY — no critical WCAG 2.2 AA blocker, keyboard/touch/screen-reader path test with assisted onboarding where required.
LEGAL — lawyer confirms applicability, online-mode and weekly-count rules, accepted attendance/evidence threshold, documents and contract wording, and that actual prototype does not declare compliance before verification.

A metric marked 'PASS' must have an evidence ID, cohort denominator, test owner, date and source. If denominators are too small, describe only pilot observation, not statistical proof. No claims of course effectiveness or legal compliance based on these acceptance numbers alone.

## 4. Required incident and fallback response

- Severity 0/1 data leak, evidence mismatch, unlawfully claimed compliance or missed legal attendance -> STOP pilot, contain access, preserve audit trail, notify responsible controller under applicable rules, revert to validated supervised/manual training process, decide legal reporting obligations.
- Audio failure -> accessible transcript + teacher-led alternatives, but not unverified statutory hour credit.
- Offline failure -> stop credit, queue learning-only events, reconcile signed server evidence; never infer valid time from missed tracking.
- Student dropout/absence -> teacher case handling; no automatic recovery of weekly statutory threshold.
- Unavailable platform -> employer maintains statutory responsibilities off platform.

## 5. Decision record template

Date; release candidate SHA; exact successful QA run IDs; source manifest hashes; legal blueprint version and lawyer signoff; DPA/security approval; backup/restore evidence; audio QA ledger; pilot metrics and incidents; outstanding defects; release owner decision GO / CONDITIONAL NO-GO / NO-GO; conditions and rollback owner.
Default as of 28.12.2026: **NO-GO for real production**. All technical work in work/prod-readiness-blueprint-20261228 is proposed and can be merged only with explicit user approval; publish requires separate approval.
