# RPM LEARN — Legal Product Blueprint, candidate v1.0 (28.12.2026)

STATUS: DRAFT FOR LEGAL REVIEW · NOT APPROVED · NO COMPLIANCE OR CERTIFICATE AUTHORITY.
Owner-approved UX remains unchanged. This design does not interpret mere app usage as legally sufficient training.

## 1. Source registry, hierarchy and exact verification limits

1. **OUG nr. 32/23.04.2026**, Monitorul Oficial nr. 335/27.04.2026, Titlul I, art. 7 alin. (1) lit. g), i), plus art. 7 alin. (1) lit. f): official Monitorul Oficial scan hosted by Romania's Ministry of Foreign Affairs: https://eviza.mae.ro/media/3502/11-anexa-i-monitorul-oficial-oug-32-2026html.pdf (printed pp. 7–8). Verified 28.12.2026 against the published original.
2. **Ordinul MMFTSS nr. 655/26.05.2026**, published Monitorul Oficial nr. 484/11.06.2026, art. 1–5, Annex 3 art. 17. Portal Legislativ primary target: https://legislatie.just.ro/Public/DetaliiDocument/311310 . Direct portal request was unavailable on 28.12.2026. Text and publication details cross-checked from the published-form transcription https://latermen.ro/legal/document/205823 and https://legis.medleg.ro/legislatie/2026-ordin-mmss-655 ; MUST reconfirm against an updated official consolidated version before a legal release.
3. Portal Legislativ OUG landing target https://legislatie.just.ro/Public/DetaliiDocument/309832 was likewise not reachable at this verification; the official MAE scan is evidence of the original published wording, not proof that no amendments have occurred since publication.
4. Related changes, transitional rules, case law, methodological orders and any changes by Parliament: NOT independently cleared in this candidate. Official legal-review gate mandatory.

## 2. Legal facts derived from published legislation — not app rules

- Art. 7(1)(g) addresses employers hiring foreign nationals in Romania; the exact scope, exclusions and transition cases must be interpreted by a jurist. Employers must make available Romanian-language courses including cultural/social integration for **at least six calendar months** from commencement of work in Romania registered in REGES-ONLINE, with **at least six hours per week**. Delivery routes mentioned: directly, through accredited providers, or in collaboration with public institutions, NGOs, international organisations or educational institutions. Do not silently interpret these alternatives to mean every route requires its own separate accreditation.
- Art. 7(1)(f): provide competent authorities the documents and information necessary for checks of employment conditions.
- Art. 7(1)(i): retain at the registered office or working premises copies of specified identity/residence evidence and documents substantiating duties under art. 7 for **at least five years after employment ends**. This duty is for the employer. It is not carte blanche for an unbounded app retention period or for storing passport documents in RPM.
- Annex 3 art. 17 of Ordin 655 includes contract fields for **modality of course organisation, provider/institution, and course schedule** and repeats the six-month/six-hour provision. The ordinance contains transitional rules for contracts in progress. RPM should collect documentary references but must not act as the contracting party or submit forms.
- Neither cited passage gives an explicit universal approval for unattended self-study, autoplay, logged-in time, XP, or automated screen timers as statutory course attendance. Nor does it specify a universally binding conversion of six months into 26 weeks or a fixed 156-hour total.

## 3. Product policy (conservative proposed design, NOT enacted law)

### Applicability and enrollment
- Each learner is linked to exactly one employer tenant for a given enrollment, with contractual basis, legal category, employment activity start from verified REGES-ONLINE evidence, course version, provider, teacher and modality.
- Set statutory-applicability state UNKNOWN until a human legal reviewer determines IN_SCOPE / OUT_OF_SCOPE and documents legal basis, relevant cutover date and amendments.
- Start date must be verified by employer/authorised staff. No learner-provided date can make an employer COMPLIANT.
- Training plan spans at least six actual calendar months; month-end rollover and employment termination need separately reviewed policy. Never derive 6 months = 26 weeks by default.

### Week/6-hour handling
- Store each interval as [start_at,end_at) in UTC plus Europe/Bucharest display timezone and declared week calendar; do not aggregate arbitrary weeks into one monthly total.
- Keep observed online interaction, scheduled teacher-led time, student attendance, and teacher-approved eligible instructional time in separate fields/tables. XP, idle/screen time, autoplay, raw login time and generated feedback are ALWAYS ineligible for legal hours by themselves.
- A session is ELIGIBILITY_PENDING until supported by trusted identity, planned course session, teacher-supervised or legally accepted mode, signed/recorded attendance evidence, start/end timestamps, no overlap/double count, source provenance and authorised reviewer decision. These controls are product safeguards, not legal proof of every session.
- Do not display 'week compliant' unless the legal blueprint specifies: week start/boundaries, unit of instructional hour (60 or 50 minutes or other), online asynchronous eligibility, cumulative vs non-cumulative handling, holidays/leave/absence, remedial sessions and documentary standard. Until then state LEGAL_CONFIG_REQUIRED. A provisional '6 h' may be shown only as statutory text with no automatic compliance calculation.
- The six-month window and weekly threshold are independent validations; both must be satisfied under an approved legal interpretation. Gap weeks must be visible, not compensated by automatic carry-over.
- Attendance is auditable: roster/enrollment, course/date/time/modality, teacher id, evidence ID/checksum, participant identity assurance, participant action, justified/unjustified absence, review status, reason code, supervisor signature/provenance, versioned course syllabus.
- An unattended self-paced activity is learning progress (Learning Engine); it cannot be promoted to statutory hours unless independent legal signoff on the mode, method and evidence policy explicitly allows it.

### Content and didactic review
- Adult AM22N RLS-07 (preA1 16+), RLS-08 (A1 16+), RLS-09 (A2 16+) only, and only locked source-approved revisions. P7–P10 of RLS-07 learner manuscript remain assembly/not released; no production generation from unapproved draft text.
- Romanian communication plus real workplace contexts, safety, navigation, cultural/social integration. Every learning activity links to a named outcome and source artifact. No false promises of CEFR/ANC attainment or state certification.
- Speaking evidence always has human review; STT scores are assistance only. Teacher VALID does not imply legal weekly compliance.

### Evidence and retention
- Maintain append-only, tamper-evident source event records; separate lesson-events, teacher-attendance, statutory time credits, and legal assessments. Include actor ID, tenant, timestamp, source/content version, session, decision, policy version, hash and correction trail; avoid collecting raw biometric voice unless necessary.
- Employers can see tenant-scoped attendance/completion aggregates, instructor validation and the necessary official evidence package. Employers must not see pronunciation recordings, raw answers, ability/skill diagnostics or unrelated personal details by default.
- In production, store evidence privately with encryption at rest/in transit, no public object URLs, object hashes, retention schedule and access audit. Attendance or legal evidence remains UNVERIFIED until trusted review.
- Keep employers' statutory five-year document retention requirement separate from RPM's processor storage: define retention contract, DPA, deletion/return export and legal hold after employment termination; do not permanently retain all voice or app telemetry. GDPR purpose limitation, minimisation and data-subject rights remain mandatory.
- Reports explicitly print 'learning activity / teacher-validated attendance / compliance not determined' until legal parameters and appropriate signoff exist.

## 4. Decision states, approvals, and fail-closed rules

- LEGAL_CONFIG_REQUIRED (default), NOT_APPLICABLE (documented human review), EVIDENCE_INCOMPLETE, HUMAN_REVIEW_REQUIRED, ELIGIBLE_FOR_LEGAL_ASSESSMENT, LEGAL_REVIEW_APPROVED. COMPLIANT is *disabled* in this release.
- Technical S10 can simulate inputs but cannot load an active policy without a versioned legal approval ID, signature, effective date, scope, approved counting method, evidence requirements and successful regression.
- Any unknown statutory category, missing REGES provenance, undocumented supplier, nonapproved modality, absence in weekly evidence, chain integrity error, cross-tenant access or revised law => fail closed.
- S11 real certificate issuance OFF (autoIssued=false). Internal teacher course-completion acknowledgement only in test; do not claim state-recognised qualification or legally sufficient compliance.

## 5. Contract and audit export blueprint

Minimum fields: tenant and learner identifiers (redacted/pseudonymous in shared views); legal category/applicability and review basis; employment/REGES evidence reference; provider and organisation method; curriculum/version and cultural/social modules; timetable and calendar; weekly scheduled vs attended vs teacher-validated minutes; exceptions/absence and decisions; evidence inventory (hash/URI access-controlled); teacher identities; date/time; policy version; reviewer signature; document retention/extraction logs; explicit 'legal status unassessed' marker.

Export must be reproducible with a unique ID and immutable snapshot; activity changes create an amended version rather than overwriting evidence. Weekly export must show gaps, not just totals.

## 6. Release checklist

Legal counsel confirms applicability + transitional law + accepted delivery modality + definition of six eligible hours/week + six-month handling + evidentiary sufficiency + legal wording. Privacy officer approves roles/controller-processor relationship, DPIA threshold, retention/deletion, transfers and security. Owner signs final legal config; only then implement approved rules and tests. Must repeat statutory source verification at rollout. No autopublish, no certificate, no real learner data in public preview.

Prepared for review, not legal advice and not an opinion of Romanian counsel.
