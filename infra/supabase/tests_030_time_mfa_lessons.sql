-- TEST ONLY: server time, two-step sign-in and draft lessons, through the functions the browser calls.
\set ON_ERROR_STOP on
CREATE FUNCTION public.t_as(n int, aal text DEFAULT 'aal1') RETURNS void LANGUAGE sql AS
 $$ SELECT set_config('request.jwt.claims', '{"sub":"a1000000-0000-4000-8000-00000000000' || n || '","aal":"' || aal || '"}', false) $$;
CREATE FUNCTION public.t_fails(q text, expected text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%' || expected || '%' THEN RETURN; END IF;
    RAISE EXCEPTION 'WRONG ERROR for %: % (expected %)', left(q, 90), SQLERRM, expected; END;
  RAISE EXCEPTION 'NOT REFUSED: %', left(q, 160);
END $$;
CREATE FUNCTION public.t_is(actual text, expected text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF actual IS DISTINCT FROM expected THEN RAISE EXCEPTION 'EXPECTED % BUT GOT %', expected, actual; END IF; END $$;
CREATE TABLE public.t_ids AS SELECT e.tenant_id AS tenant, e.enrollment_id AS enrollment, e.learner_id AS learner FROM rpm.enrollments e;
GRANT SELECT ON public.t_ids TO anon, authenticated;
INSERT INTO rpm.lessons(lesson_id, content_version, course_code, manifest) VALUES
 ('L', 'V', 'RLS-07', '{"items":[{"id":"Q1","correctAnswer":"da"},{"id":"Q2","correctAnswer":"da"},{"id":"Q3","correctAnswer":"da"}]}'),
 ('M', 'V', 'RLS-07', '{"items":[{"id":"Q1","correctAnswer":"da"}]}');
CREATE FUNCTION public.t_put(lesson text, seq int, type text, item text, payload jsonb) RETURNS text LANGUAGE sql AS $$
 SELECT public.rpm_append_event(tenant, enrollment, jsonb_build_object('schemaVersion',2,'eventId','event-' || lesson || seq,'sessionId','s',
 'subjectId',learner,'organisationId',tenant,'role','LEARNER','seq',seq,'type',type,'lessonId',lesson,'contentVersion','V','itemId',item,
 'ts',floor(extract(epoch FROM now())*1000)::bigint,'payload',payload)::text) FROM public.t_ids $$;
CREATE FUNCTION public.t_answer(lesson text, seq int, item text, good boolean DEFAULT true) RETURNS text LANGUAGE sql AS $$
 SELECT t_put(lesson, seq, 'ITEM_ANSWERED', item, jsonb_build_object('response', CASE WHEN good THEN 'da' ELSE 'nu' END,
  'correct', good, 'humanReviewRequired', false, 'advance', good)) $$;
CREATE FUNCTION public.t_seen(lesson text) RETURNS text LANGUAGE sql AS
 $$ SELECT public.rpm_presence(tenant, enrollment, lesson, 'V') FROM public.t_ids $$;
-- Moves the last signal into the past, as if the time had really gone by. Runs as the owner.
CREATE FUNCTION public.t_wait(seconds int) RETURNS void LANGUAGE sql SECURITY DEFINER AS
 $$ UPDATE rpm.presence SET last_seen = last_seen - make_interval(secs => seconds) $$;
-- Seconds credited to a lesson, rounded, because the test itself takes a few milliseconds.
CREATE FUNCTION public.t_seconds(lesson text) RETURNS text LANGUAGE sql SECURITY DEFINER AS
 $$ SELECT round(coalesce(sum(active_ms), 0) / 1000.0)::text FROM rpm.active_time WHERE lesson_id = lesson $$;

SET ROLE anon;
SELECT t_fails('SELECT public.rpm_presence(NULL,NULL,NULL,NULL)', 'permission denied');
SELECT t_fails('SELECT public.rpm_lessons(NULL,NULL)', 'permission denied');
RESET ROLE; SET ROLE authenticated;
SELECT t_as(1);
SELECT t_fails('SELECT * FROM rpm.active_time', 'permission denied');
SELECT t_fails('SELECT * FROM rpm.presence', 'permission denied');

-- Time.
SELECT t_is(t_seen('L'), 'not_counted');                       -- the lesson was not started
SELECT t_is(t_put('L', 1, 'SESSION_STARTED', NULL, '{"recoveredFromSeq":0}'), 'appended');
SELECT t_is(t_seen('L'), 'counted');
SELECT t_wait(20); SELECT t_is(t_seen('L'), 'counted');
SELECT t_is(t_seconds('L'), '0');                               -- signals alone are not work
SELECT t_wait(10); SELECT t_is(t_answer('L', 2, 'Q1', false), 'appended');
SELECT t_is(t_seconds('L'), '30');                              -- 20 + 10 seconds, confirmed by an answer
SELECT t_wait(41); SELECT t_is(t_answer('L', 3, 'Q1', false), 'appended');
SELECT t_is(t_seconds('L'), '30');                              -- a break is not counted
SELECT t_seen('L'), t_seen('L'), t_seen('L');
SELECT t_is(t_answer('L', 4, 'Q1', false), 'appended');
SELECT t_is(t_seconds('L'), '30');                              -- many signals do not add time
DO $$ BEGIN FOR i IN 1..12 LOOP PERFORM t_wait(35); PERFORM t_seen('L'); END LOOP; END $$;
SELECT t_is(t_answer('L', 5, 'Q1'), 'appended');
SELECT t_is(t_seconds('L'), '330');                             -- at most five minutes for one answer
-- A second lesson in another window takes over the clock instead of running next to it.
SELECT t_is(t_put('M', 1, 'SESSION_STARTED', NULL, '{"recoveredFromSeq":0}'), 'appended');
SELECT t_seen('L'); SELECT t_wait(20); SELECT t_seen('M'); SELECT t_wait(10);
SELECT t_is(t_answer('L', 6, 'Q2'), 'appended'); SELECT t_is(t_seconds('L'), '330');
SELECT t_is(t_answer('M', 2, 'Q1'), 'appended'); SELECT t_is(t_seconds('M'), '10');
SELECT t_is(t_seen('M'), 'not_counted');                        -- nothing left to do
SELECT t_as(3);
SELECT t_fails($$SELECT t_seen('L')$$, 'RPM_ACCESS_DENIED');
SELECT t_fails('SELECT public.rpm_lessons(tenant,enrollment) FROM t_ids', 'RPM_ACCESS_DENIED');
SELECT t_as(5);
SELECT t_fails('SELECT public.rpm_lessons(tenant,enrollment) FROM t_ids', 'RPM_ACCESS_DENIED');
SELECT t_as(2);
SELECT t_fails($$SELECT t_seen('L')$$, 'RPM_ACCESS_DENIED');
SELECT t_is((SELECT public.rpm_publish_summary(tenant,enrollment,'L','V') FROM t_ids), 'published');
SELECT t_as(3);
SELECT t_is((SELECT public.rpm_employer_learners(tenant)->0->'summaries'->0->>'validatedLearningTimeMs' FROM t_ids)::int / 1000 || '', '330');

-- Drafts: a demo organisation sees them, a real one does not.
SELECT t_as(1);
SELECT t_is((SELECT count(*) FILTER (WHERE x->>'draft' = 'true') || ' of ' || count(*) FROM t_ids, json_array_elements(public.rpm_lessons(tenant,enrollment)) x), '6 of 9');
SELECT t_is((SELECT x->>'status' || ' ' || (x->>'completedItems') FROM t_ids, json_array_elements(public.rpm_lessons(tenant,enrollment)) x WHERE x->>'lessonId' = 'L'), 'IN_PROGRESS 2');
RESET ROLE; UPDATE rpm.tenants SET is_demo = false; SET ROLE authenticated;
SELECT t_is((SELECT count(*) FILTER (WHERE x->>'draft' = 'true') || ' of ' || count(*) FROM t_ids, json_array_elements(public.rpm_lessons(tenant,enrollment)) x), '0 of 3');
SELECT t_fails($$SELECT public.rpm_append_event(tenant, enrollment, jsonb_build_object('schemaVersion',2,'eventId','event-draft','sessionId','s',
 'subjectId',learner,'organisationId',tenant,'role','LEARNER','seq',1,'type','SESSION_STARTED','lessonId','RLS07-P0-PAGE-01',
 'contentVersion','rpm-rls07-p0-page-01@0.1.0-draft.1','itemId',NULL,'ts',1,'payload','{"recoveredFromSeq":0}'::jsonb)::text) FROM t_ids$$, 'RPM_LESSON_NOT_APPROVED');

-- Two-step sign-in. The organisation is a real one now, so the teacher must turn it on first.
SELECT t_as(2);
SELECT t_is((SELECT public.rpm_my_context()->0->>'stepUp'), 'ENROLL');
SELECT t_fails('SELECT public.rpm_teacher_learners(tenant) FROM t_ids', 'RPM_MFA_REQUIRED');
SELECT t_fails($$SELECT public.rpm_publish_summary(tenant,enrollment,'L','V') FROM t_ids$$, 'RPM_MFA_REQUIRED');
SELECT t_fails('SELECT public.rpm_lessons(tenant,enrollment) FROM t_ids', 'RPM_MFA_REQUIRED');
SELECT t_as(2, 'aal2');
SELECT t_is((SELECT public.rpm_my_context()->0->>'stepUp'), 'NONE');
SELECT t_is((SELECT json_array_length(public.rpm_teacher_learners(tenant))::text FROM t_ids), '1');
SELECT t_as(1); SELECT t_is((SELECT public.rpm_my_context()->0->>'stepUp'), 'NONE');  -- learners are not forced
-- In a demo organisation it is optional, but whoever turned it on needs it from then on.
RESET ROLE; UPDATE rpm.tenants SET is_demo = true;
INSERT INTO auth.mfa_factors(user_id, status) VALUES ('a1000000-0000-4000-8000-000000000002', 'unverified'); SET ROLE authenticated;
SELECT t_as(2);
SELECT t_is((SELECT json_array_length(public.rpm_teacher_learners(tenant))::text FROM t_ids), '1');
RESET ROLE; UPDATE auth.mfa_factors SET status = 'verified';
INSERT INTO auth.mfa_factors(user_id, status) VALUES ('a1000000-0000-4000-8000-000000000001', 'verified'); SET ROLE authenticated;
SELECT t_is((SELECT public.rpm_my_context()->0->>'stepUp'), 'VERIFY');
SELECT t_fails('SELECT public.rpm_teacher_learners(tenant) FROM t_ids', 'RPM_MFA_REQUIRED');
SELECT t_as(1);
SELECT t_is((SELECT json_array_length(public.rpm_my_context()->0->'enrollments')::text), '0');
SELECT t_fails($$SELECT t_answer('L', 7, 'Q3')$$, 'RPM_MFA_REQUIRED');
SELECT t_as(1, 'aal2'); SELECT t_is(t_answer('L', 7, 'Q3'), 'appended');
RESET ROLE;
SELECT 'RPM_TIME_MFA_LESSONS_PASS' AS result;
