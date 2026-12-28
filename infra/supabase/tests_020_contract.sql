-- TEST ONLY: role isolation and forged-write checks through the same functions that the browser calls.
\set ON_ERROR_STOP on
CREATE FUNCTION public.t_as(n int) RETURNS void LANGUAGE sql AS
 $$ SELECT set_config('request.jwt.claims', CASE WHEN n = 0 THEN '' ELSE '{"sub":"a1000000-0000-4000-8000-00000000000' || n || '"}' END, false) $$;
CREATE FUNCTION public.t_fails(q text, expected text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%' || expected || '%' THEN RETURN; END IF;
    RAISE EXCEPTION 'WRONG ERROR for %: % (expected %)', left(q, 90), SQLERRM, expected; END;
  RAISE EXCEPTION 'NOT REFUSED: %', left(q, 160);
END $$;
CREATE TABLE public.t_ids AS SELECT 'd0000000-0000-4000-8000-000000000001'::uuid AS tenant,
  e.enrollment_id AS enrollment, e.learner_id AS learner, p.principal_id AS teacher
  FROM rpm.enrollments e, rpm.principals p WHERE p.oidc_subject = 'a1000000-0000-4000-8000-000000000002';
-- A second employer with its own learner, and a teacher of tenant 1 without assignments.
INSERT INTO rpm.tenants VALUES ('d0000000-0000-4000-8000-000000000002', 'Alt angajator (fictiv)');
SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000002', 'strain@rpm-demo.test', 'LEARNER', 'Strain');
SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000001', 'profesor2@rpm-demo.test', 'TEACHER');
CREATE FUNCTION public.t_event(seq int, type text, id text, payload text DEFAULT '{}', patch jsonb DEFAULT '{}') RETURNS text
 LANGUAGE sql AS $$ SELECT (jsonb_build_object('schemaVersion',2,'eventId',id,'sessionId','s','subjectId',learner,
 'organisationId',tenant,'role','LEARNER','seq',seq,'type',type,'lessonId','L','contentVersion','V','itemId','E06',
 'ts',floor(extract(epoch FROM now())*1000)::bigint,'payload',payload::jsonb) || patch)::text FROM public.t_ids $$;
CREATE FUNCTION public.t_put(rec text) RETURNS text LANGUAGE sql AS
 $$ SELECT public.rpm_append_event(tenant, enrollment, rec) FROM public.t_ids $$;
CREATE FUNCTION public.t_review(patch jsonb DEFAULT '{}') RETURNS text LANGUAGE sql AS $$
 SELECT public.rpm_append_review(tenant, enrollment, (jsonb_build_object('humanReviewBridgeVersion',1,'reviewId','r1',
 'clientReviewId','c1','speakingEventId','event-speaking','speakingEventSeq',2,'learnerSubjectId',learner,'organisationId',tenant,
 'reviewerId',teacher,'reviewerRole','TEACHER','decision','VALID','approvalState','APPROVED','reviewedAt',1,'lessonId','L',
 'contentVersion','V','itemId','E06','sourceLane','RLS-07','sourceObserved','x','sourceArtifactIds','["a"]'::jsonb,
 'submissionClientId','x','reviewPolicy','x','authority',
 '{"pathAdvance":false,"xp":false,"mastery":false,"validatedTime":false,"certificate":false,"legal":false}'::jsonb) || patch)::text) FROM public.t_ids $$;
GRANT SELECT ON public.t_ids TO anon, authenticated;

SET ROLE anon;
SELECT t_fails('SELECT public.rpm_my_context()', 'permission denied');
SELECT t_fails('SELECT * FROM rpm.lesson_events', 'permission denied');
RESET ROLE; SET ROLE authenticated;
SELECT t_as(0);
SELECT t_fails('SELECT public.rpm_my_context()', 'RPM_AUTH_REQUIRED');
SELECT t_as(1);
SELECT t_fails('SELECT * FROM rpm.lesson_events', 'permission denied');
SELECT t_fails('INSERT INTO rpm.memberships SELECT 1', 'permission denied');
SELECT t_fails($$SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000001','cursant@rpm-demo.test','TENANT_ADMIN')$$, 'permission denied');
DO $$ DECLARE r text := t_event(1, 'SESSION_STARTED', 'event-start'); BEGIN
  IF t_put(r) <> 'appended' OR t_put(r) <> 'duplicate' THEN RAISE EXCEPTION 'retry was not idempotent'; END IF; END $$;
SELECT t_fails($$SELECT t_put(t_event(1,'SESSION_STARTED','event-start','{"x":1}'))$$, 'RPM_EVENT_ID_REUSE');
SELECT t_fails($$SELECT t_put(t_event(5,'ITEM_ANSWERED','event-gap'))$$, 'RPM_EVENT_SEQUENCE_CONFLICT');
SELECT t_fails($$SELECT t_put(t_event(1,'ITEM_ANSWERED','event-overwrite'))$$, 'RPM_EVENT_SEQUENCE_CONFLICT');
SELECT t_fails($$SELECT t_put(t_event(2,'MASTERY_APPLIED','event-mastery'))$$, 'RPM_EVENT_TYPE_FORBIDDEN');
SELECT t_fails($$SELECT t_put(t_event(2,'ITEM_ANSWERED','event-scope','{}','{"subjectId":"someone-else"}'))$$, 'RPM_EVENT_SCOPE_MISMATCH');
SELECT t_fails($$SELECT t_put(t_event(2,'ITEM_ANSWERED','event-role','{}','{"role":"TEACHER"}'))$$, 'RPM_EVENT_SCOPE_MISMATCH');
SELECT t_fails($$SELECT t_put(t_event(2,'ITEM_ANSWERED','event-extra','{}','{"legal":true}'))$$, 'RPM_RECORD_SHAPE_INVALID');
SELECT t_fails($$SELECT t_put(t_event(2,'ITEM_ANSWERED','event-future','{}','{"ts":99999999999999}'))$$, 'RPM_EVENT_CLOCK_AHEAD');
SELECT t_fails($$SELECT t_put(t_event(2,'TIME_SLICE','event-time','{"durationMs":45000}'))$$, 'RPM_TIME_EXCEEDS_SERVER_CLOCK');
SELECT t_fails($$SELECT t_put(t_event(2,'TIME_SLICE','event-time','{"durationMs":-5}'))$$, 'RPM_TIME_SLICE_INVALID');
SELECT t_fails($$SELECT t_put('not json')$$, 'RPM_RECORD_JSON_INVALID');
SELECT t_put(t_event(2, 'SPEAKING_SUBMITTED', 'event-speaking'));
SELECT t_fails('SELECT t_review()', 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT public.rpm_teacher_learners(tenant) FROM t_ids', 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT public.rpm_employer_learners(tenant) FROM t_ids', 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT public.rpm_employer_learners('d0000000-0000-4000-8000-000000000002')$$, 'RPM_ACCESS_DENIED');
-- Another employer's learner.
SELECT t_as(4);
SELECT t_fails($$SELECT public.rpm_lesson_state(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT public.rpm_lesson_state('d0000000-0000-4000-8000-000000000002',enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT t_put(t_event(3,'ITEM_ANSWERED','event-stranger'))$$, 'RPM_ACCESS_DENIED');
-- A teacher of the same employer who is not assigned to this learner.
SELECT t_as(5);
SELECT t_fails($$SELECT public.rpm_lesson_state(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT t_review()', 'RPM_ACCESS_DENIED');
DO $$ BEGIN IF (SELECT json_array_length(public.rpm_teacher_learners(tenant)) FROM t_ids) <> 0 THEN RAISE EXCEPTION 'unassigned teacher sees learners'; END IF; END $$;
-- The employer.
SELECT t_as(3);
SELECT t_fails($$SELECT public.rpm_lesson_state(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT t_review()', 'RPM_ACCESS_DENIED');
DO $$ DECLARE r text; BEGIN SELECT public.rpm_employer_learners(tenant)::text INTO r FROM t_ids;
  IF r LIKE '%event-speaking%' OR r LIKE '%payload%' OR r LIKE '%Strain%' OR r LIKE '%rpm-demo.test%' THEN RAISE EXCEPTION 'employer sees too much: %', r; END IF; END $$;
-- The assigned teacher.
SELECT t_as(2);
SELECT t_fails($$SELECT t_review('{"authority":{"pathAdvance":false,"xp":false,"mastery":false,"validatedTime":false,"certificate":true,"legal":false}}')$$, 'RPM_AUTHORITY_ESCALATION');
SELECT t_fails($$SELECT t_review('{"reviewerId":"someone-else"}')$$, 'RPM_REVIEW_SCOPE_MISMATCH');
SELECT t_fails($$SELECT t_review('{"speakingEventId":"event-start"}')$$, 'RPM_REVIEW_SOURCE_MISMATCH');
SELECT t_review();
SELECT t_fails($$SELECT t_review('{"decision":"RETRY","approvalState":"REJECTED"}')$$, 'RPM_REVIEW_ALREADY_DECIDED');
SELECT t_fails($$SELECT t_put(t_event(3,'ITEM_ANSWERED','event-teacher'))$$, 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT public.rpm_publish_summary(tenant,enrollment,'{"lessonId":"L","contentVersion":"V","learnerStatus":"IN_PROGRESS","completedItems":1,"totalItems":8,"validatedLearningTimeMs":0,"eventHead":1}') FROM t_ids$$, 'RPM_SUMMARY_STALE');
SELECT t_fails($$SELECT public.rpm_publish_summary(tenant,enrollment,'{"lessonId":"L","contentVersion":"V","learnerStatus":"IN_PROGRESS","completedItems":1,"totalItems":8,"validatedLearningTimeMs":999,"eventHead":2}') FROM t_ids$$, 'RPM_SUMMARY_TIME_INVALID');
RESET ROLE;
UPDATE rpm.memberships SET active = false WHERE member_role = 'TEACHER';
SET ROLE authenticated;
SELECT t_fails($$SELECT public.rpm_lesson_state(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
RESET ROLE;
SELECT 'RPM_SUPABASE_CONTRACT_PASS' AS result;
