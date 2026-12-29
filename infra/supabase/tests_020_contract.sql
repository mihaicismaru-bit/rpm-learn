-- TEST ONLY: role isolation, forged-write and forged-progress checks through the functions the browser calls.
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
CREATE FUNCTION public.t_is(actual text, expected text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF actual IS DISTINCT FROM expected THEN RAISE EXCEPTION 'EXPECTED % BUT GOT %', expected, actual; END IF; END $$;
CREATE TABLE public.t_ids AS SELECT 'd0000000-0000-4000-8000-000000000001'::uuid AS tenant,
  e.enrollment_id AS enrollment, e.learner_id AS learner, p.principal_id AS teacher
  FROM rpm.enrollments e, rpm.principals p WHERE p.oidc_subject = 'a1000000-0000-4000-8000-000000000002';
-- A short lesson, a second employer with its own learner, and a teacher of tenant 1 without assignments.
INSERT INTO rpm.lessons(lesson_id, content_version, course_code, manifest) VALUES ('L', 'V', 'RLS-07', '{"source":{"lane":"RLS-07",
 "artifactIds":["a"],"sourceObserved":"2026-01-01"},"items":[{"id":"Q1","correctAnswer":"da"},
 {"id":"Q2","evidenceClass":"speaking_submission","scoringRule":{"kind":"human_review"}},
 {"id":"Q3","scoringRule":{"kind":"min_correct","answers":["x","y","z"],"minCorrect":2}}]}'),
 ('OTHER', 'V', 'RLS-08', '{"items":[]}');
INSERT INTO rpm.tenants(tenant_id, legal_name) VALUES ('d0000000-0000-4000-8000-000000000002', 'Alt angajator (fictiv)');
SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000002', 'strain@rpm-demo.test', 'LEARNER', 'Strain');
SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000001', 'profesor2@rpm-demo.test', 'TEACHER');
CREATE FUNCTION public.t_event(seq int, type text, id text, item text, payload jsonb, patch jsonb DEFAULT '{}') RETURNS text
 LANGUAGE sql AS $$ SELECT (jsonb_build_object('schemaVersion',2,'eventId',id,'sessionId','s','subjectId',learner,
 'organisationId',tenant,'role','LEARNER','seq',seq,'type',type,'lessonId','L','contentVersion','V','itemId',item,
 'ts',floor(extract(epoch FROM now())*1000)::bigint,'payload',payload) || patch)::text FROM public.t_ids $$;
CREATE FUNCTION public.t_start(seq int, id text, patch jsonb DEFAULT '{}') RETURNS text LANGUAGE sql AS
 $$ SELECT t_event(seq, 'SESSION_STARTED', id, NULL, jsonb_build_object('recoveredFromSeq', seq - 1), patch) $$;
CREATE FUNCTION public.t_answer(seq int, id text, item text, response jsonb, correct boolean, patch jsonb DEFAULT '{}') RETURNS text LANGUAGE sql AS
 $$ SELECT t_event(seq, 'ITEM_ANSWERED', id, item, jsonb_build_object('response', response, 'correct', correct,
   'humanReviewRequired', false, 'advance', correct), patch) $$;
CREATE FUNCTION public.t_speak(seq int, id text, change jsonb DEFAULT '{}') RETURNS text LANGUAGE sql AS
 $$ SELECT t_event(seq, 'SPEAKING_SUBMITTED', id, 'Q2', '{"speakingSubmissionVersion":1,"clientSubmissionId":"c","mediaRef":"demo://no-recording",
 "evidenceClass":"speaking_submission","teacherReviewRequired":true,"reviewPolicy":"HUMAN_REVIEW_REQUIRED","reviewState":"PENDING_HUMAN_REVIEW",
 "sourceLane":"RLS-07","sourceArtifactIds":["a"],"sourceObserved":"2026-01-01","autoApproved":false,"advance":false,"xpDelta":0,"masteryDelta":0,
 "validatedTimeAuthority":false,"certificateAuthority":false,"legalAuthority":false}'::jsonb || change) $$;
CREATE FUNCTION public.t_time(seq int, id text, source text, ms int, change jsonb DEFAULT '{}') RETURNS text LANGUAGE sql AS
 $$ SELECT t_event(seq, 'TIME_SLICE', id, 'Q1', jsonb_build_object('policyVersion',4,'durationMs',ms,'rawDurationMs',ms,'idleGapSuppressed',false,
 'eligible',true,'basis','meaningful_interaction','sourceEventType','ITEM_ANSWERED','sourceEventId',source,'sourceEventSeq',seq - 1,
 'clockBasis','performance.now','wallClockRollbackDetected',false,'fromWallTs',1,'toWallTs',2) || change) $$;
CREATE FUNCTION public.t_put(rec text) RETURNS text LANGUAGE sql AS
 $$ SELECT public.rpm_append_event(tenant, enrollment, rec) FROM public.t_ids $$;
CREATE FUNCTION public.t_review(event text, seq int, patch jsonb DEFAULT '{}') RETURNS text LANGUAGE sql AS $$
 SELECT public.rpm_append_review(tenant, enrollment, (jsonb_build_object('humanReviewBridgeVersion',1,'reviewId',event || ':c1',
 'clientReviewId','c1','speakingEventId',event,'speakingEventSeq',seq,'learnerSubjectId',learner,'organisationId',tenant,
 'reviewerId',teacher,'reviewerRole','TEACHER','decision','VALID','approvalState','APPROVED','reviewedAt',1,'lessonId','L',
 'contentVersion','V','itemId','Q2','sourceLane','RLS-07','sourceObserved','2026-01-01','sourceArtifactIds','["a"]'::jsonb,
 'submissionClientId','c','reviewPolicy','HUMAN_REVIEW_REQUIRED','authority',
 '{"pathAdvance":false,"xp":false,"mastery":false,"validatedTime":false,"certificate":false,"legal":false}'::jsonb) || patch)::text) FROM public.t_ids $$;
CREATE FUNCTION public.t_validate(head int, ms int, slices int, pending int, patch jsonb DEFAULT '{}') RETURNS text LANGUAGE sql AS $$
 SELECT public.rpm_append_validation(tenant, enrollment, (jsonb_build_object('teacherValidationVersion',1,'validationId',learner || ':L:FINAL:v1',
 'clientValidationId','v1','validationKind','FINAL','decision','VALID','teacherId',teacher,'organisationId',tenant,'learnerSubjectId',learner,
 'lessonId','L','contentVersion','V','validatedAt',1000,'masteryRuleVersion',1,'masteryReplayHeadSeq',head,'learningTimeLedgerVersion',1,
 'learningTimeEntryCount',slices,'validatedLearningTimeMs',ms,'speakingPendingCount',pending,'certificateAuthority',false,
 'legalAuthority',false,'complianceAuthority',false) || patch)::text) FROM public.t_ids $$;
CREATE FUNCTION public.t_publish() RETURNS text LANGUAGE sql AS
 $$ SELECT public.rpm_publish_summary(tenant, enrollment, 'L', 'V') FROM public.t_ids $$;
GRANT SELECT ON public.t_ids TO anon, authenticated;

SET ROLE anon;
SELECT t_fails('SELECT public.rpm_my_context()', 'permission denied');
SELECT t_fails('SELECT public.rpm_publish_summary(NULL, NULL, NULL, NULL)', 'permission denied');
SELECT t_fails('SELECT * FROM rpm.lesson_events', 'permission denied');
RESET ROLE; SET ROLE authenticated;
SELECT t_as(0);
SELECT t_fails('SELECT public.rpm_my_context()', 'RPM_AUTH_REQUIRED');

-- The learner.
SELECT t_as(1);
SELECT t_fails('SELECT * FROM rpm.lesson_events', 'permission denied');
SELECT t_fails('SELECT * FROM rpm.lessons', 'permission denied');
SELECT t_fails('INSERT INTO rpm.memberships SELECT 1', 'permission denied');
SELECT t_fails($$SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000001','cursant@rpm-demo.test','TENANT_ADMIN')$$, 'permission denied');
SELECT t_fails($$SELECT t_put(t_answer(1,'event-early','Q1','"da"',true))$$, 'RPM_SESSION_NOT_STARTED');
SELECT t_fails($$SELECT t_put(t_start(1,'event-lesson','{"lessonId":"INVENTED"}'))$$, 'RPM_LESSON_NOT_APPROVED');
SELECT t_fails($$SELECT t_put(t_start(1,'event-version','{"contentVersion":"INVENTED"}'))$$, 'RPM_LESSON_NOT_APPROVED');
SELECT t_fails($$SELECT t_put(t_start(1,'event-course','{"lessonId":"OTHER"}'))$$, 'RPM_LESSON_NOT_APPROVED');
SELECT t_fails($$SELECT t_put(t_start(1,'event-seqtext','{"seq":"1"}'))$$, 'RPM_EVENT_FIELD_INVALID');
DO $$ DECLARE r text := t_start(1, 'event-start'); BEGIN
  IF t_put(r) <> 'appended' OR t_put(r) <> 'duplicate' THEN RAISE EXCEPTION 'retry was not idempotent'; END IF; END $$;
SELECT t_fails($$SELECT t_put(t_start(1,'event-start','{"sessionId":"x"}'))$$, 'RPM_EVENT_ID_REUSE');
SELECT t_fails($$SELECT t_put(t_start(2,'event-again'))$$, 'RPM_SESSION_ALREADY_STARTED');
SELECT t_fails($$SELECT t_put(t_answer(5,'event-gap','Q1','"da"',true))$$, 'RPM_EVENT_SEQUENCE_CONFLICT');
SELECT t_fails($$SELECT t_put(t_answer(1,'event-overwrite','Q1','"da"',true))$$, 'RPM_EVENT_SEQUENCE_CONFLICT');
SELECT t_fails($$SELECT t_put(t_event(2,'MASTERY_APPLIED','event-mastery','Q1','{}'))$$, 'RPM_EVENT_TYPE_FORBIDDEN');
SELECT t_fails($$SELECT t_put(t_event(2,'AUDIO_ENDED','event-audio1','Q1','{}'))$$, 'RPM_EVENT_TYPE_FORBIDDEN');
SELECT t_fails($$SELECT t_put(t_answer(2,'event-scope','Q1','"da"',true,'{"subjectId":"someone-else"}'))$$, 'RPM_EVENT_SCOPE_MISMATCH');
SELECT t_fails($$SELECT t_put(t_answer(2,'event-role','Q1','"da"',true,'{"role":"TEACHER"}'))$$, 'RPM_EVENT_SCOPE_MISMATCH');
SELECT t_fails($$SELECT t_put(t_answer(2,'event-extra','Q1','"da"',true,'{"legal":true}'))$$, 'RPM_RECORD_SHAPE_INVALID');
SELECT t_fails($$SELECT t_put(t_answer(2,'event-future','Q1','"da"',true,'{"ts":99999999999999}'))$$, 'RPM_EVENT_CLOCK_AHEAD');
SELECT t_fails($$SELECT t_put('not json')$$, 'RPM_RECORD_JSON_INVALID');
SELECT t_fails($$SELECT t_put(repeat('x', 5000))$$, 'RPM_RECORD_SIZE_INVALID');
-- Forged progress: a wrong answer marked right, a skipped exercise, an early finish.
SELECT t_fails($$SELECT t_put(t_answer(2,'event-lie-1','Q1','"nu"',true))$$, 'RPM_ANSWER_SCORE_MISMATCH');
SELECT t_fails($$SELECT t_put(t_answer(2,'event-lie-2','Q1','"da"',false))$$, 'RPM_ANSWER_SCORE_MISMATCH');
SELECT t_fails($$SELECT t_put(t_answer(2,'event-lie-3','Q1','null',true))$$, 'RPM_ANSWER_SCORE_MISMATCH');
SELECT t_fails($$SELECT t_put(t_answer(2,'event-skip','Q3','["x","y","z"]',true))$$, 'RPM_ITEM_PATH_MISMATCH');
SELECT t_fails($$SELECT t_put(t_speak(2,'event-skip-2'))$$, 'RPM_ITEM_PATH_MISMATCH');
SELECT t_fails($$SELECT t_put(t_event(2,'LESSON_COMPLETED','event-finish',NULL,'{"speakingPending":[]}'))$$, 'RPM_COMPLETION_NOT_ALLOWED');
SELECT t_is(t_put(t_answer(2,'event-wrong','Q1','"nu"',false)), 'appended');
SELECT t_fails($$SELECT t_put(t_time(3,'event-time-1','event-wrong',45000))$$, 'RPM_TIME_EXCEEDS_SERVER_CLOCK');
SELECT t_fails($$SELECT t_put(t_time(3,'event-time-2','event-wrong',-5))$$, 'RPM_TIME_SLICE_INVALID');
SELECT t_fails($$SELECT t_put(t_time(3,'event-time-3','event-wrong',46000))$$, 'RPM_TIME_SLICE_INVALID');
SELECT t_fails($$SELECT t_put(t_time(3,'event-time-4','event-start',100))$$, 'RPM_TIME_SOURCE_INVALID');
SELECT t_is(t_put(t_time(3,'event-time-5','event-wrong',100)), 'appended');
SELECT t_fails($$SELECT t_put(t_time(4,'event-time-6','event-wrong',100))$$, 'RPM_TIME_SOURCE_INVALID');
SELECT t_is(t_put(t_answer(4,'event-right','Q1','"da"',true)), 'appended');
SELECT t_fails($$SELECT t_put(t_answer(5,'event-speak-answer','Q2','"da"',true))$$, 'RPM_ANSWER_INVALID');
SELECT t_fails($$SELECT t_put(t_speak(5,'event-fake-audio','{"mediaRef":"https://example.test/a.mp3"}'))$$, 'RPM_SPEAKING_RECORDING_REQUIRED');
SELECT t_fails($$SELECT t_put(t_speak(5,'event-auto','{"autoApproved":true}'))$$, 'RPM_SPEAKING_INVALID');
RESET ROLE; UPDATE rpm.tenants SET is_demo = false WHERE tenant_id = (SELECT tenant FROM t_ids); SET ROLE authenticated;
SELECT t_fails($$SELECT t_put(t_speak(5,'event-speaking'))$$, 'RPM_SPEAKING_RECORDING_REQUIRED');
RESET ROLE; UPDATE rpm.tenants SET is_demo = true WHERE tenant_id = (SELECT tenant FROM t_ids); SET ROLE authenticated;
SELECT t_is(t_put(t_speak(5,'event-speaking')), 'appended');
SELECT t_fails($$SELECT t_put(t_speak(6,'event-speaking-2'))$$, 'RPM_SPEAKING_REVIEW_PENDING');
SELECT t_fails($$SELECT t_review('event-speaking',5)$$, 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT t_publish()', 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT public.rpm_teacher_learners(tenant) FROM t_ids', 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT public.rpm_employer_learners(tenant) FROM t_ids', 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT public.rpm_employer_learners('d0000000-0000-4000-8000-000000000002')$$, 'RPM_ACCESS_DENIED');
-- Another employer's learner.
SELECT t_as(4);
SELECT t_fails($$SELECT public.rpm_lesson_state(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT public.rpm_lesson_state('d0000000-0000-4000-8000-000000000002',enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT t_put(t_answer(6,'event-stranger','Q2','"da"',true))$$, 'RPM_ACCESS_DENIED');
-- A teacher of the same employer who is not assigned to this learner.
SELECT t_as(5);
SELECT t_fails($$SELECT public.rpm_lesson_state(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT t_review('event-speaking',5)$$, 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT t_publish()', 'RPM_ACCESS_DENIED');
SELECT t_is((SELECT json_array_length(public.rpm_teacher_learners(tenant))::text FROM t_ids), '0');
-- The assigned teacher.
SELECT t_as(2);
SELECT t_fails($$SELECT t_review('event-speaking',5,'{"authority":{"pathAdvance":false,"xp":false,"mastery":false,"validatedTime":false,"certificate":true,"legal":false}}')$$, 'RPM_AUTHORITY_ESCALATION');
SELECT t_fails($$SELECT t_review('event-speaking',5,'{"reviewerId":"someone-else"}')$$, 'RPM_REVIEW_SCOPE_MISMATCH');
SELECT t_fails($$SELECT t_review('event-start',1)$$, 'RPM_REVIEW_SOURCE_MISMATCH');
SELECT t_fails($$SELECT t_review('event-speaking',5,'{"submissionClientId":"other"}')$$, 'RPM_REVIEW_SOURCE_MISMATCH');
SELECT t_fails($$SELECT t_review('event-speaking',5,'{"reviewId":"other"}')$$, 'RPM_REVIEW_FIELD_INVALID');
SELECT t_is(t_publish(), 'published');
SELECT t_is(t_review('event-speaking',5), 'appended');
SELECT t_fails($$SELECT t_review('event-speaking',5,'{"decision":"RETRY","approvalState":"REJECTED"}')$$, 'RPM_REVIEW_ALREADY_DECIDED');
SELECT t_fails($$SELECT t_put(t_answer(6,'event-teacher','Q3','["x","y"]',true))$$, 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT t_validate(5,100,1,0)$$, 'RPM_FINAL_VALIDATION_LESSON_INCOMPLETE');
SELECT t_fails($$SELECT public.rpm_publish_summary(tenant,enrollment,'INVENTED','V') FROM t_ids$$, 'RPM_LESSON_NOT_APPROVED');
-- The employer sees what the server computed before the review: 1 of 3, waiting.
SELECT t_as(3);
SELECT t_fails($$SELECT public.rpm_lesson_state(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
SELECT t_fails($$SELECT t_review('event-speaking',5)$$, 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT t_publish()', 'RPM_ACCESS_DENIED');
DO $$ DECLARE r text; s json; BEGIN SELECT public.rpm_employer_learners(tenant)::text INTO r FROM t_ids;
  IF r LIKE '%event-speaking%' OR r LIKE '%payload%' OR r LIKE '%Strain%' OR r LIKE '%rpm-demo.test%' THEN RAISE EXCEPTION 'employer sees too much: %', r; END IF;
  s := r::json->0->'summaries'->0;
  PERFORM t_is(concat_ws(' ', s->>'learnerStatus', s->>'completedItems', s->>'totalItems', s->>'validatedLearningTimeMs'), 'AWAITING_HUMAN_REVIEW 1 3 100'); END $$;
-- The learner finishes honestly; the teacher can confirm only the real state.
SELECT t_as(1);
SELECT t_fails($$SELECT t_put(t_answer(6,'event-low','Q3','["x","n","n"]',true))$$, 'RPM_ANSWER_SCORE_MISMATCH');
SELECT t_is(t_put(t_answer(6,'event-checkpoint','Q3','["x","n","z"]',true)), 'appended');
SELECT t_is(t_put(t_event(7,'LESSON_COMPLETED','event-finish',NULL,'{"speakingPending":[]}')), 'appended');
SELECT t_fails($$SELECT t_put(t_event(8,'LESSON_COMPLETED','event-finish-2',NULL,'{"speakingPending":[]}'))$$, 'RPM_COMPLETION_NOT_ALLOWED');
SELECT t_fails($$SELECT t_put(t_answer(8,'event-after','Q3','["x","y","z"]',true))$$, 'RPM_ITEM_PATH_MISMATCH');
SELECT t_as(2);
SELECT t_fails($$SELECT t_validate(7,99999,1,0)$$, 'RPM_VALIDATION_STATE_MISMATCH');
SELECT t_fails($$SELECT t_validate(6,100,1,0)$$, 'RPM_VALIDATION_STATE_MISMATCH');
SELECT t_fails($$SELECT t_validate(7,100,1,0,'{"legalAuthority":true}')$$, 'RPM_AUTHORITY_ESCALATION');
SELECT t_is(t_validate(7,100,1,0), 'appended');
SELECT t_is(t_publish(), 'published');
-- The browser claimed 1970. The employer gets the server's date.
SELECT t_as(3);
DO $$ DECLARE r json; BEGIN SELECT public.rpm_employer_learners(tenant)->0 INTO r FROM t_ids;
  PERFORM t_is(concat_ws(' ', r->'summaries'->0->>'learnerStatus', r->'summaries'->0->>'completedItems'), 'COMPLETED 3');
  IF abs((r->'validations'->0->>'validatedAt')::numeric - extract(epoch FROM clock_timestamp()) * 1000) > 60000 THEN RAISE EXCEPTION 'validation date is not the server date'; END IF; END $$;
-- Flooding.
SELECT t_as(1);
DO $$ BEGIN FOR i IN 8..100 LOOP PERFORM t_put(t_start(i, 'event-flood-' || i, jsonb_build_object('sessionId', 's' || i))); END LOOP;
  RAISE EXCEPTION 'flood was not limited';
EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%RPM_RATE_LIMIT%' THEN RAISE; END IF; END $$;
RESET ROLE;
UPDATE rpm.memberships SET active = false WHERE member_role = 'TEACHER';
SET ROLE authenticated;
SELECT t_as(2);
SELECT t_fails($$SELECT public.rpm_lesson_state(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_ACCESS_DENIED');
RESET ROLE;
SELECT 'RPM_SUPABASE_CONTRACT_PASS' AS result;
