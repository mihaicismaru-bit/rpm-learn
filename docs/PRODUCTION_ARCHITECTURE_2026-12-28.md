# RPM LEARN — arhitectură candidată de producție, v1 (28.12.2026)

STATUS: design + migrație SQL de evaluare; no deployment, no real data, no production identity. User's UX remains locked. Main unchanged.

## 1. System diagram

Learner/Teacher/Employer browser PWA (offline lesson shell only)
 -> HTTPS API / OIDC session + CSRF/session binding + rate limiting
 -> central authorization middleware (tenant membership check at EACH request)
 -> PostgreSQL 16+ in EU region with RLS and tenant-aware keys
 -> private encrypted blob storage for speaking/evidence, signed short-lived read URLs
 -> queue/background reconciler for human review, report snapshots, backups.
No direct browser SQL credentials. Public gh-pages is DEMO ONLY. Server API authenticates with OIDC subject, verifies role membership and sets the DB transaction context. Untrusted org_id from client is never an authority source.

Recommended pilot operator option (pending approval): managed Supabase Postgres/Auth/Storage in EU plus isolated server API (Cloudflare Workers paid or another EU processor with verified DPA). Supabase Auth is an implementation option, NOT an account created here; self-hosted OIDC is alternative, needing operations/security capacity. Production should not use browser localStorage as legal SSOT.

## 2. Identity and access

- Identities: external OIDC subject -> principal UUID; MFA for teacher, employer admin and operators; passkeys/TOTP where supported, learner accessibility-safe alternatives; session refresh + revocation + device logout.
- Roles: PLATFORM_OPERATOR (restricted cross-tenant support with ticket/audit, no raw speaking by default); TENANT_ADMIN; EMPLOYER_VIEWER; TEACHER; LEARNER.
- A principal may belong to multiple tenants but every request must bind to ONE explicitly selected, active membership. Tenant ownership checked against database, not against mutable claims alone.
- LEARNER can view own lessons/enrollment, own activity, own submitted evidence; cannot access other learners, teacher decisions before released or legal assessment.
- TEACHER may read scoped assigned learners and speaking evidence, approve/reject teacher reviews; cannot approve legal compliance or issue certificates.
- EMPLOYER_VIEWER sees assigned tenant learner enrolment/progress/verified attendance totals and evidence pack metadata, not speaking media or raw answers.
- TENANT_ADMIN can invite/manage own tenant memberships and view approved aggregate records, cannot bypass GDPR or legal issuance gates.
- PLATFORM_OPERATOR must use break-glass separate logged procedures for support, with least privilege; no platform-wide SELECT by default.
- Production writes are service-mediated, validated, append-only. A DB role with arbitrary SQL is never exposed to browsers. Runtime RLS implemented in infra/postgres/001_rpm_schema.sql for read isolation; privileged write endpoints, identity integration, database provisioning and audit-signed ingestion are NOT YET IMPLEMENTED.

## 3. Schema and tenant isolation

Migration infra/postgres/001_rpm_schema.sql creates: tenants, principals, memberships, learners, enrollments, lesson_events, attendance_sessions, validated_time_credits, speaking_evidence, teacher_reviews, legal_assessments, evidence_artifacts, audit_log. Every tenant-scoped table stores tenant_id as first part of primary/foreign-key links. Foreign keys match tenant_id and entity ID: one tenant cannot point to another's events/evidence. Mutations are disabled to the restricted rpm_runtime role; all runtime SELECT RLS policies are restrictive to active membership and role. Session context is SET LOCAL by trusted backend per transaction; DB connection pooling must clear it on transaction end.

- No learner events or validated time may confer legal status. legal_assessments starts LEGAL_CONFIG_REQUIRED, with CHECK forbidding COMPLIANT in this candidate.
- Sensitive speaking_evidence blobs never publicly addressable; metadata only in DB, bytes in private store.
- Force RLS on tables; runtime cannot bypass own-tenant and role policies even if an attacker sends foreign tenant_id.
- Future write API must explicitly verify membership, employer/learner assignment, sequence integrity, immutable content hash, idempotency, external uploads and teacher signatures.

## 4. Attendance, evidence and audit model

Lesson event != attendance session != validated time credit != legal determination. Course hours can only be projected from reviewed, legally eligible sessions with explicit policy version. Every review stores reviewer, decision, source hash, UTC time and correction reason. No client time / XP can increment legal credits. Evidence content is immutable/versioned. File hashes SHA-256 + encrypted storage keys, controlled retention and object versioning. External reports must list gaps and excluded intervals.

## 5. Production security checklist (not yet passed)

- Privacy impact assessment and DPA / SCC if necessary; EU region and subprocessors approved.
- OIDC integration, password reset and anti-enumeration; MFA for privileged roles; role assignment lifecycle and revocation tests.
- API authorization/method-level rate limiting, CSRF/CORS allowlist, CSP, input validation, strict upload type/size, malware checks and log redaction.
- PostgreSQL private network, TLS, encryption at rest, RLS policy review with real Postgres tests, migrations with least privilege and rollback/restore exercises.
- Backups: managed daily encrypted snapshot plus independently encrypted off-provider backup, at least one quarterly restore drill; RPO <= 24h and RTO <= 24h are proposed pilot targets, not provider SLA guarantees. Separate backup retention from statutory evidence retention.
- Data retention: contract-defined and separate by type; session telemetry short-lived, teacher evidence controlled, statutory records per lawyer + data minimisation. Never copy full passports or free-form medical details into learner profiles.
- Logging: who accessed tenant learner records, exported evidence, teacher decisions, exceptions, configuration revisions; no raw audio or answers in app logs.
- Pentest/vulnerability scan, WCAG 2.2 AA accessibility, Android/iOS cross-browser, security incident playbook, signed policy/version release.
- Deployment pipeline: staging first; migration checks and RLS deny tests mandatory; owner approval to activate production secrets, accounts, routing and claims.

## 6. Monthly indicative costing (public list references verified 28.12.2026)

Assumptions: one small early pilot, low concurrency, < 8 GB DB, low media uploads, no heavy real-time STT; USD excl. VAT/tax, usage/region dependent.
Option A — managed Supabase Pro: **$25/mo** includes one Micro project/8 GB DB, auth and baseline storage, daily backup kept 7 days; an API worker can be approximately **$5–$20/mo** on selected paid/serverless provider; independent EU encrypted backup **$5–$15/mo provisional**, transactional SMTP **$0–$10/mo provisional**, domain **$1–$2/mo amortized**. Illustrative planning range **$36–$72/mo** excluding large media, voice generation and paid STT. Worker/backup/SMTP are budget placeholders to be quoted, NOT verified fixed quotes.
Option B — self-managed EU VPS + Postgres/OIDC/object storage: VPS budget roughly **€6–€20/mo** plus backup/storage **€5–€20/mo** and mail/domain, BUT security patching, monitoring and restore on-call cost is unpriced and can dominate. Not recommended for first production pilot without a named operator.
Option C — Azure Postgres B1ms managed compute list reference about **$12.41/mo** in some reference regions before storage/network/backups/API/auth; total cannot be inferred as $12.41. Regional quote required.

Quoted baseline: https://supabase.com/pricing ; https://supabase.com/kb/faqs/platform/database-only-cost ; https://cloud.google.com/text-to-speech/pricing ; https://azure.microsoft.com/en-us/pricing/details/postgresql/flexible-server/ . Budgets exclude VAT, real hosting contract and external audit/legal services.

## 7. Implemented in this branch vs deferred

IMPLEMENTED IN CANDIDATE: SQL schema, composite tenant keys, RLS for read roles, runtime principal/tenant context and deny tests, production gate checklist and budget estimates. NO production API/OIDC integration/deployment, no external database instance, no real data, no legal processing activation. This distinction must be visible in PR/CI.

NEXT: counsel signs legal parameters; owner selects provider/budget, DPA and production infrastructure; implement authenticated API + signed evidence ingestion, test restore and controlled pilot.
