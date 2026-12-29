-- RPM LEARN — the server decides progress, completion, time limits and validation dates.
-- Run after 003, as `postgres`. Then run 005_lesson_catalog.sql. Synthetic data only.
-- Closes findings 1, 2, 3, 5 and 7 of the 2026-12-29 security review, and limits 4 and 6.
BEGIN;
DO $$ BEGIN
  -- Older events were not checked by the server, so they must not count as checked history.
  IF EXISTS (SELECT 1 FROM rpm.lesson_events) THEN RAISE EXCEPTION 'RPM_004_NEEDS_EMPTY_EVENT_HISTORY'; END IF;
END $$;

-- Speaking exercises without a recording are accepted only for organisations marked as demo.
ALTER TABLE rpm.tenants ADD COLUMN is_demo boolean NOT NULL DEFAULT false;

-- Approved lessons with their answer keys. A published version is never edited in place.
CREATE TABLE rpm.lessons(
  lesson_id text NOT NULL,
  content_version text NOT NULL,
  course_code text NOT NULL,
  manifest jsonb NOT NULL CHECK (jsonb_typeof(manifest->'items') = 'array'),
  active boolean NOT NULL DEFAULT true,
  PRIMARY KEY (lesson_id, content_version)
);
ALTER TABLE rpm.lessons ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.lessons FORCE ROW LEVEL SECURITY;
REVOKE ALL ON rpm.lessons FROM PUBLIC;

-- Progress derived only from events that rpm_append_event accepted and from teacher reviews.
CREATE FUNCTION rpm.lesson_progress(p_tenant uuid, p_enrollment uuid, p_lesson text, p_version text,
    OUT head bigint, OUT cursor_pos int, OUT total int, OUT pending int, OUT completed boolean,
    OUT active_ms bigint, OUT time_entries int)
  LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_items jsonb;
BEGIN
  SELECT l.manifest->'items' INTO v_items FROM rpm.lessons l
    JOIN rpm.enrollments e ON e.course_code = l.course_code
   WHERE l.lesson_id = p_lesson AND l.content_version = p_version AND l.active
     AND e.tenant_id = p_tenant AND e.enrollment_id = p_enrollment;
  IF v_items IS NULL THEN PERFORM rpm.reject('RPM_LESSON_NOT_APPROVED'); END IF;
  total := jsonb_array_length(v_items);
  SELECT coalesce(max(ev.event_seq), 0),
         coalesce(max(i.pos) FILTER (WHERE (ev.event_type = 'ITEM_ANSWERED' AND ev.payload->'correct' = 'true'::jsonb)
           OR (ev.event_type = 'SPEAKING_SUBMITTED' AND r.decision = 'VALID')), 0),
         count(*) FILTER (WHERE ev.event_type = 'SPEAKING_SUBMITTED' AND r.review_id IS NULL),
         coalesce(bool_or(ev.event_type = 'LESSON_COMPLETED'), false),
         coalesce(sum((ev.payload->>'durationMs')::bigint) FILTER (WHERE ev.event_type = 'TIME_SLICE'), 0),
         count(*) FILTER (WHERE ev.event_type = 'TIME_SLICE' AND (ev.payload->>'durationMs')::bigint > 0)
    INTO head, cursor_pos, pending, completed, active_ms, time_entries
    FROM rpm.lesson_events ev
    LEFT JOIN jsonb_array_elements(v_items) WITH ORDINALITY AS i(item, pos) ON i.item->>'id' = ev.record::jsonb->>'itemId'
    LEFT JOIN rpm.review_records r ON r.tenant_id = ev.tenant_id AND r.enrollment_id = ev.enrollment_id
      AND r.speaking_event_id = ev.client_event_id
   WHERE ev.tenant_id = p_tenant AND ev.enrollment_id = p_enrollment
     AND ev.lesson_id = p_lesson AND ev.content_version = p_version;
END $$;

CREATE FUNCTION rpm.has_keys(v jsonb, p_keys text[]) RETURNS boolean
  LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT CASE WHEN jsonb_typeof(v) = 'object' THEN
    (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(v) k)
      IS NOT DISTINCT FROM (SELECT array_agg(k ORDER BY k) FROM unnest(p_keys) k) ELSE false END
$$;

-- Same rules as scoreItem() in canonical/s2b/v2.6/model.mjs.
CREATE FUNCTION rpm.score_answer(p_item jsonb, p_response jsonb) RETURNS boolean
  LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT CASE p_item->'scoringRule'->>'kind'
    WHEN 'all_of' THEN p_response = p_item->'scoringRule'->'answers'
    WHEN 'min_correct' THEN CASE WHEN jsonb_typeof(p_response) = 'array' THEN
      (SELECT count(*) FROM jsonb_array_elements(p_item->'scoringRule'->'answers') WITH ORDINALITY a(answer, n)
        WHERE a.answer = p_response->(a.n::int - 1)) >= (p_item->'scoringRule'->>'minCorrect')::int ELSE false END
    WHEN 'human_review' THEN NULL
    ELSE p_response = p_item->'correctAnswer' END
$$;

CREATE OR REPLACE FUNCTION public.rpm_append_event(p_tenant uuid, p_enrollment uuid, p_record text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  v_actor uuid := rpm.require_role(p_tenant, ARRAY['LEARNER']);
  v_now timestamptz; v_now_ms bigint; v_learner uuid; v jsonb; p jsonb; v_id text; v_type text; v_seq bigint; v_ts bigint;
  v_existing text; s record; v_lesson jsonb; v_item jsonb; v_correct boolean; v_source record; v_before timestamptz;
  v_first timestamptz; v_ms int;
BEGIN
  SELECT l.learner_id INTO v_learner
    FROM rpm.enrollments e JOIN rpm.learners l ON l.tenant_id = e.tenant_id AND l.learner_id = e.learner_id
   WHERE e.tenant_id = p_tenant AND e.enrollment_id = p_enrollment AND l.principal_id = v_actor;
  IF v_learner IS NULL THEN PERFORM rpm.deny('RPM_ACCESS_DENIED'); END IF;
  IF octet_length(p_record) > 4096 THEN PERFORM rpm.reject('RPM_RECORD_SIZE_INVALID'); END IF;
  v := rpm.parse_record(p_record, ARRAY['schemaVersion','eventId','sessionId','subjectId','organisationId',
    'role','seq','type','lessonId','contentVersion','itemId','ts','payload']);
  v_id := v->>'eventId'; v_type := v->>'type'; p := v->'payload';
  IF v->>'subjectId' IS DISTINCT FROM v_learner::text OR v->>'organisationId' IS DISTINCT FROM p_tenant::text
     OR v->>'role' IS DISTINCT FROM 'LEARNER' THEN PERFORM rpm.deny('RPM_EVENT_SCOPE_MISMATCH'); END IF;
  -- Only what the cloud lesson player writes. Everything else is refused.
  IF coalesce(v_type, '') NOT IN ('SESSION_STARTED','ITEM_ANSWERED','SPEAKING_SUBMITTED','TIME_SLICE','LESSON_COMPLETED')
  THEN PERFORM rpm.reject('RPM_EVENT_TYPE_FORBIDDEN'); END IF;
  IF v->'schemaVersion' IS DISTINCT FROM '2'::jsonb OR jsonb_typeof(p) <> 'object'
     OR jsonb_typeof(v->'eventId') <> 'string' OR length(v_id) NOT BETWEEN 8 AND 200
     OR jsonb_typeof(v->'sessionId') <> 'string' OR length(btrim(v->>'sessionId')) NOT BETWEEN 1 AND 200
     OR jsonb_typeof(v->'lessonId') <> 'string' OR jsonb_typeof(v->'contentVersion') <> 'string'
     OR jsonb_typeof(v->'seq') <> 'number' OR v->>'seq' !~ '^[1-9][0-9]{0,8}$'
     OR jsonb_typeof(v->'ts') <> 'number' OR v->>'ts' !~ '^[1-9][0-9]{0,14}$'
  THEN PERFORM rpm.reject('RPM_EVENT_FIELD_INVALID'); END IF;
  v_seq := (v->>'seq')::bigint; v_ts := (v->>'ts')::bigint;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  v_now := clock_timestamp(); v_now_ms := floor(extract(epoch FROM v_now) * 1000);
  IF v_ts > v_now_ms + 300000 THEN PERFORM rpm.reject('RPM_EVENT_CLOCK_AHEAD'); END IF;
  SELECT record INTO v_existing FROM rpm.lesson_events
   WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment AND client_event_id = v_id;
  IF FOUND THEN
    IF v_existing IS DISTINCT FROM p_record THEN PERFORM rpm.reject('RPM_EVENT_ID_REUSE'); END IF;
    RETURN 'duplicate';
  END IF;
  IF (SELECT count(*) FROM rpm.lesson_events WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment
        AND received_at > v_now - interval '1 minute') >= 90 THEN PERFORM rpm.reject('RPM_RATE_LIMIT'); END IF;

  SELECT * INTO s FROM rpm.lesson_progress(p_tenant, p_enrollment, v->>'lessonId', v->>'contentVersion');
  SELECT manifest INTO v_lesson FROM rpm.lessons
   WHERE lesson_id = v->>'lessonId' AND content_version = v->>'contentVersion';
  IF v_seq <> s.head + 1 THEN PERFORM rpm.reject('RPM_EVENT_SEQUENCE_CONFLICT'); END IF;
  IF v_seq > 2000 THEN PERFORM rpm.reject('RPM_EVENT_LIMIT'); END IF;
  IF (v_seq = 1) AND v_type <> 'SESSION_STARTED' THEN PERFORM rpm.reject('RPM_SESSION_NOT_STARTED'); END IF;

  IF v_type = 'SESSION_STARTED' THEN
    IF v->'itemId' <> 'null'::jsonb OR NOT rpm.has_keys(p, ARRAY['recoveredFromSeq'])
       OR p->'recoveredFromSeq' IS DISTINCT FROM to_jsonb(s.head) THEN PERFORM rpm.reject('RPM_SESSION_START_INVALID'); END IF;
    IF EXISTS (SELECT 1 FROM rpm.lesson_events WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment
        AND lesson_id = v->>'lessonId' AND content_version = v->>'contentVersion'
        AND event_type = 'SESSION_STARTED' AND record::jsonb->>'sessionId' = v->>'sessionId')
    THEN PERFORM rpm.reject('RPM_SESSION_ALREADY_STARTED'); END IF;

  ELSIF v_type IN ('ITEM_ANSWERED','SPEAKING_SUBMITTED') THEN
    -- The current exercise comes from the server state, so nothing can be skipped or answered twice.
    v_item := v_lesson->'items'->s.cursor_pos;
    IF v_item IS NULL OR v->>'itemId' IS DISTINCT FROM v_item->>'id' THEN PERFORM rpm.reject('RPM_ITEM_PATH_MISMATCH'); END IF;
    IF s.pending > 0 THEN PERFORM rpm.reject('RPM_SPEAKING_REVIEW_PENDING'); END IF;
    v_correct := rpm.score_answer(v_item, p->'response');
    IF v_type = 'ITEM_ANSWERED' THEN
      IF v_item->'scoringRule'->>'kind' = 'human_review'
         OR NOT rpm.has_keys(p, ARRAY['response','correct','humanReviewRequired','advance'])
      THEN PERFORM rpm.reject('RPM_ANSWER_INVALID'); END IF;
      IF p->'correct' IS DISTINCT FROM to_jsonb(coalesce(v_correct, false)) OR p->'advance' IS DISTINCT FROM p->'correct'
         OR p->'humanReviewRequired' <> 'false'::jsonb THEN PERFORM rpm.reject('RPM_ANSWER_SCORE_MISMATCH'); END IF;
    ELSE
      IF v_item->'scoringRule'->>'kind' IS DISTINCT FROM 'human_review'
         OR jsonb_typeof(p->'clientSubmissionId') IS DISTINCT FROM 'string' OR length(btrim(p->>'clientSubmissionId')) NOT BETWEEN 1 AND 128
         OR (p - 'clientSubmissionId' - 'mediaRef') IS DISTINCT FROM jsonb_build_object('speakingSubmissionVersion', 1,
           'evidenceClass', v_item->'evidenceClass', 'teacherReviewRequired', true, 'reviewPolicy', 'HUMAN_REVIEW_REQUIRED',
           'reviewState', 'PENDING_HUMAN_REVIEW', 'sourceLane', v_lesson->'source'->'lane',
           'sourceArtifactIds', v_lesson->'source'->'artifactIds', 'sourceObserved', v_lesson->'source'->'sourceObserved',
           'autoApproved', false, 'advance', false, 'xpDelta', 0, 'masteryDelta', 0, 'validatedTimeAuthority', false,
           'certificateAuthority', false, 'legalAuthority', false)
      THEN PERFORM rpm.reject('RPM_SPEAKING_INVALID'); END IF;
      -- Private recordings do not exist yet. Only a demo organisation may continue without one.
      IF p->'mediaRef' IS DISTINCT FROM '"demo://no-recording"'::jsonb
         OR NOT (SELECT is_demo FROM rpm.tenants WHERE tenant_id = p_tenant)
      THEN PERFORM rpm.reject('RPM_SPEAKING_RECORDING_REQUIRED'); END IF;
    END IF;

  ELSIF v_type = 'TIME_SLICE' THEN
    IF NOT rpm.has_keys(p, ARRAY['policyVersion','durationMs','rawDurationMs','idleGapSuppressed','eligible','basis',
         'sourceEventType','sourceEventId','sourceEventSeq','clockBasis','wallClockRollbackDetected','fromWallTs','toWallTs'])
       OR jsonb_typeof(p->'durationMs') <> 'number' OR p->>'durationMs' !~ '^[1-9][0-9]{0,4}$'
       OR (p->>'durationMs')::int > 45000 OR p->'rawDurationMs' <> p->'durationMs'
       OR p->'policyVersion' <> '4'::jsonb OR p->'idleGapSuppressed' <> 'false'::jsonb OR p->'eligible' <> 'true'::jsonb
       OR p->'basis' <> '"meaningful_interaction"'::jsonb OR p->'clockBasis' <> '"performance.now"'::jsonb
       OR jsonb_typeof(p->'wallClockRollbackDetected') <> 'boolean'
       OR jsonb_typeof(p->'fromWallTs') <> 'number' OR jsonb_typeof(p->'toWallTs') <> 'number'
    THEN PERFORM rpm.reject('RPM_TIME_SLICE_INVALID'); END IF;
    v_ms := (p->>'durationMs')::int;
    -- Time belongs to the answer written just before it, and is credited once.
    SELECT client_event_id, event_type, received_at, record::jsonb AS r INTO v_source FROM rpm.lesson_events
     WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment AND lesson_id = v->>'lessonId'
       AND content_version = v->>'contentVersion' AND event_seq = v_seq - 1;
    IF v_source.event_type NOT IN ('ITEM_ANSWERED','SPEAKING_SUBMITTED')
       OR p->>'sourceEventId' IS DISTINCT FROM v_source.client_event_id OR p->'sourceEventSeq' <> to_jsonb(v_seq - 1)
       OR p->>'sourceEventType' IS DISTINCT FROM v_source.event_type OR v->'itemId' IS DISTINCT FROM v_source.r->'itemId'
       OR v->'sessionId' IS DISTINCT FROM v_source.r->'sessionId' THEN PERFORM rpm.reject('RPM_TIME_SOURCE_INVALID'); END IF;
    -- It cannot be longer than the server saw pass before that answer. It is still self-reported, not attendance.
    SELECT received_at INTO v_before FROM rpm.lesson_events
     WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment AND lesson_id = v->>'lessonId'
       AND content_version = v->>'contentVersion' AND event_seq = v_seq - 2;
    SELECT min(received_at) INTO v_first FROM rpm.lesson_events
     WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment AND lesson_id = v->>'lessonId'
       AND content_version = v->>'contentVersion';
    IF v_ms > extract(epoch FROM v_source.received_at - v_before) * 1000 + 2000
       OR s.active_ms + v_ms > extract(epoch FROM v_now - v_first) * 1000 + 2000
    THEN PERFORM rpm.reject('RPM_TIME_EXCEEDS_SERVER_CLOCK'); END IF;

  ELSE -- LESSON_COMPLETED
    IF v->'itemId' <> 'null'::jsonb OR p <> '{"speakingPending":[]}'::jsonb THEN PERFORM rpm.reject('RPM_COMPLETION_INVALID'); END IF;
    IF s.completed OR s.pending > 0 OR s.cursor_pos < s.total THEN PERFORM rpm.reject('RPM_COMPLETION_NOT_ALLOWED'); END IF;
  END IF;

  INSERT INTO rpm.lesson_events(tenant_id, event_id, enrollment_id, learner_id, event_seq, event_type,
    occurred_at, content_hash, payload, lesson_id, content_version, client_event_id, record, received_at)
  VALUES (p_tenant, gen_random_uuid(), p_enrollment, v_learner, v_seq, v_type,
    to_timestamp(v_ts / 1000.0), encode(sha256(convert_to(p_record, 'UTF8')), 'hex'), p,
    v->>'lessonId', v->>'contentVersion', v_id, p_record, v_now);
  RETURN 'appended';
END $$;

CREATE OR REPLACE FUNCTION public.rpm_append_review(p_tenant uuid, p_enrollment uuid, p_record text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_teacher_of(p_tenant, p_enrollment); v jsonb; v_event record; v_existing text;
BEGIN
  v := rpm.parse_record(p_record, ARRAY['humanReviewBridgeVersion','reviewId','clientReviewId','speakingEventId',
    'speakingEventSeq','learnerSubjectId','organisationId','reviewerId','reviewerRole','decision','approvalState',
    'reviewedAt','lessonId','contentVersion','itemId','sourceLane','sourceObserved','sourceArtifactIds',
    'submissionClientId','reviewPolicy','authority']);
  IF v->>'reviewerId' IS DISTINCT FROM v_actor::text OR v->>'reviewerRole' IS DISTINCT FROM 'TEACHER'
     OR v->>'organisationId' IS DISTINCT FROM p_tenant::text THEN PERFORM rpm.deny('RPM_REVIEW_SCOPE_MISMATCH'); END IF;
  IF v->'authority' IS DISTINCT FROM '{"pathAdvance":false,"xp":false,"mastery":false,"validatedTime":false,"certificate":false,"legal":false}'::jsonb
  THEN PERFORM rpm.deny('RPM_AUTHORITY_ESCALATION'); END IF;
  IF coalesce(v->>'decision','') NOT IN ('VALID','RETRY','NEEDS_SUPPORT')
     OR v->>'approvalState' IS DISTINCT FROM (CASE WHEN v->>'decision' = 'VALID' THEN 'APPROVED' ELSE 'REJECTED' END)
  THEN PERFORM rpm.reject('RPM_REVIEW_DECISION_INVALID'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  SELECT learner_id, event_seq, lesson_id, content_version, record::jsonb AS r INTO v_event
    FROM rpm.lesson_events WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment
     AND client_event_id = v->>'speakingEventId' AND event_type = 'SPEAKING_SUBMITTED';
  -- Every copied field must match, because a wrong record would block the learner's lesson later.
  IF NOT FOUND OR v_event.learner_id::text IS DISTINCT FROM v->>'learnerSubjectId'
     OR v->'speakingEventSeq' IS DISTINCT FROM to_jsonb(v_event.event_seq)
     OR v_event.lesson_id IS DISTINCT FROM v->>'lessonId'
     OR v_event.content_version IS DISTINCT FROM v->>'contentVersion'
     OR v->'itemId' IS DISTINCT FROM v_event.r->'itemId'
     OR v->'sourceLane' IS DISTINCT FROM v_event.r->'payload'->'sourceLane'
     OR v->'sourceObserved' IS DISTINCT FROM v_event.r->'payload'->'sourceObserved'
     OR v->'sourceArtifactIds' IS DISTINCT FROM v_event.r->'payload'->'sourceArtifactIds'
     OR v->'submissionClientId' IS DISTINCT FROM v_event.r->'payload'->'clientSubmissionId'
     OR v->'reviewPolicy' IS DISTINCT FROM v_event.r->'payload'->'reviewPolicy'
  THEN PERFORM rpm.reject('RPM_REVIEW_SOURCE_MISMATCH'); END IF;
  IF v->'humanReviewBridgeVersion' <> '1'::jsonb OR jsonb_typeof(v->'clientReviewId') <> 'string'
     OR length(btrim(v->>'clientReviewId')) NOT BETWEEN 1 AND 128
     OR v->'reviewId' IS DISTINCT FROM to_jsonb((v->>'speakingEventId') || ':' || (v->>'clientReviewId'))
     OR jsonb_typeof(v->'reviewedAt') <> 'number' OR v->>'reviewedAt' !~ '^[1-9][0-9]{0,14}$'
  THEN PERFORM rpm.reject('RPM_REVIEW_FIELD_INVALID'); END IF;
  IF EXISTS (SELECT 1 FROM rpm.learners WHERE tenant_id = p_tenant AND learner_id = v_event.learner_id AND principal_id = v_actor)
  THEN PERFORM rpm.deny('RPM_SELF_REVIEW_FORBIDDEN'); END IF;
  SELECT record INTO v_existing FROM rpm.review_records WHERE tenant_id = p_tenant
     AND enrollment_id = p_enrollment AND speaking_event_id = v->>'speakingEventId';
  IF FOUND THEN
    IF v_existing IS DISTINCT FROM p_record THEN PERFORM rpm.reject('RPM_REVIEW_ALREADY_DECIDED'); END IF;
    RETURN 'duplicate';
  END IF;
  INSERT INTO rpm.review_records(tenant_id, enrollment_id, review_id, speaking_event_id, lesson_id,
    content_version, teacher_id, decision, record)
  VALUES (p_tenant, p_enrollment, v->>'reviewId', v->>'speakingEventId', v->>'lessonId',
    v->>'contentVersion', v_actor, v->>'decision', p_record);
  PERFORM rpm.audit(p_tenant, v_actor, 'TEACHER_REVIEW_' || (v->>'decision'), p_enrollment, p_record);
  RETURN 'appended';
END $$;

CREATE OR REPLACE FUNCTION public.rpm_append_validation(p_tenant uuid, p_enrollment uuid, p_record text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_teacher_of(p_tenant, p_enrollment); v jsonb; v_existing text; v_learner uuid; s record;
BEGIN
  v := rpm.parse_record(p_record, ARRAY['teacherValidationVersion','validationId','clientValidationId',
    'validationKind','decision','teacherId','organisationId','learnerSubjectId','lessonId','contentVersion',
    'validatedAt','masteryRuleVersion','masteryReplayHeadSeq','learningTimeLedgerVersion','learningTimeEntryCount',
    'validatedLearningTimeMs','speakingPendingCount','certificateAuthority','legalAuthority','complianceAuthority']);
  SELECT learner_id INTO v_learner FROM rpm.enrollments WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment;
  IF v->>'teacherId' IS DISTINCT FROM v_actor::text OR v->>'organisationId' IS DISTINCT FROM p_tenant::text
     OR v->>'learnerSubjectId' IS DISTINCT FROM v_learner::text THEN PERFORM rpm.deny('RPM_VALIDATION_SCOPE_MISMATCH'); END IF;
  IF v->'certificateAuthority' <> 'false'::jsonb OR v->'legalAuthority' <> 'false'::jsonb
     OR v->'complianceAuthority' <> 'false'::jsonb THEN PERFORM rpm.deny('RPM_AUTHORITY_ESCALATION'); END IF;
  IF v->'teacherValidationVersion' <> '1'::jsonb OR jsonb_typeof(v->'clientValidationId') <> 'string'
     OR length(btrim(v->>'clientValidationId')) NOT BETWEEN 1 AND 128
     OR coalesce(v->>'validationKind','') NOT IN ('PERIODIC','FINAL')
     OR coalesce(v->>'decision','') NOT IN ('VALID','RETRY','NEEDS_SUPPORT')
     OR v->'validationId' IS DISTINCT FROM to_jsonb(concat_ws(':', v_learner, v->>'lessonId', v->>'validationKind', v->>'clientValidationId'))
     OR jsonb_typeof(v->'validatedAt') <> 'number' OR v->>'validatedAt' !~ '^[1-9][0-9]{0,14}$'
  THEN PERFORM rpm.reject('RPM_VALIDATION_FIELD_INVALID'); END IF;
  IF EXISTS (SELECT 1 FROM rpm.learners WHERE tenant_id = p_tenant AND learner_id = v_learner AND principal_id = v_actor)
  THEN PERFORM rpm.deny('RPM_SELF_REVIEW_FORBIDDEN'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  SELECT record INTO v_existing FROM rpm.validation_records WHERE tenant_id = p_tenant
     AND enrollment_id = p_enrollment AND validation_id = v->>'validationId';
  IF FOUND THEN
    IF v_existing IS DISTINCT FROM p_record THEN PERFORM rpm.reject('RPM_VALIDATION_ID_REUSE'); END IF;
    RETURN 'duplicate';
  END IF;
  -- The teacher confirms what the server computed. They cannot state other numbers.
  SELECT * INTO s FROM rpm.lesson_progress(p_tenant, p_enrollment, v->>'lessonId', v->>'contentVersion');
  IF s.head = 0 OR v->'masteryReplayHeadSeq' IS DISTINCT FROM to_jsonb(s.head)
     OR v->'validatedLearningTimeMs' IS DISTINCT FROM to_jsonb(s.active_ms)
     OR v->'learningTimeEntryCount' IS DISTINCT FROM to_jsonb(s.time_entries)
     OR v->'speakingPendingCount' IS DISTINCT FROM to_jsonb(s.pending)
  THEN PERFORM rpm.reject('RPM_VALIDATION_STATE_MISMATCH'); END IF;
  IF v->>'validationKind' = 'FINAL' AND NOT (s.completed AND s.pending = 0 AND s.cursor_pos = s.total)
  THEN PERFORM rpm.reject('RPM_FINAL_VALIDATION_LESSON_INCOMPLETE'); END IF;
  IF (SELECT count(*) FROM rpm.validation_records WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment) >= 200
  THEN PERFORM rpm.reject('RPM_VALIDATION_LIMIT'); END IF;
  -- The official date is the server's. The browser's date stays only inside `record`.
  INSERT INTO rpm.validation_records(tenant_id, enrollment_id, validation_id, lesson_id, content_version,
    teacher_id, validation_kind, decision, validated_at_ms, record)
  VALUES (p_tenant, p_enrollment, v->>'validationId', v->>'lessonId', v->>'contentVersion', v_actor,
    v->>'validationKind', v->>'decision', floor(extract(epoch FROM clock_timestamp()) * 1000), p_record);
  PERFORM rpm.audit(p_tenant, v_actor, 'TEACHER_VALIDATION_' || (v->>'validationKind'), p_enrollment, p_record);
  RETURN 'appended';
END $$;

-- The teacher chooses when to publish. The numbers come only from the server.
DROP FUNCTION public.rpm_publish_summary(uuid, uuid, text);
CREATE FUNCTION public.rpm_publish_summary(p_tenant uuid, p_enrollment uuid, p_lesson text, p_version text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_teacher_of(p_tenant, p_enrollment); s record; v_status text;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  SELECT * INTO s FROM rpm.lesson_progress(p_tenant, p_enrollment, p_lesson, p_version);
  IF s.head = 0 THEN PERFORM rpm.reject('RPM_SUMMARY_NOT_STARTED'); END IF;
  v_status := CASE WHEN s.completed THEN 'COMPLETED' WHEN s.pending > 0 THEN 'AWAITING_HUMAN_REVIEW' ELSE 'IN_PROGRESS' END;
  INSERT INTO rpm.progress_summaries AS t (tenant_id, enrollment_id, lesson_id, content_version, learner_status,
    completed_items, total_items, validated_ms, event_head, published_by)
  VALUES (p_tenant, p_enrollment, p_lesson, p_version, v_status, s.cursor_pos, s.total, s.active_ms, s.head, v_actor)
  ON CONFLICT (tenant_id, enrollment_id, lesson_id, content_version) DO UPDATE SET
    learner_status = excluded.learner_status, completed_items = excluded.completed_items,
    total_items = excluded.total_items, validated_ms = excluded.validated_ms, event_head = excluded.event_head,
    published_by = excluded.published_by, published_at = now();
  PERFORM rpm.audit(p_tenant, v_actor, 'PROGRESS_SUMMARY_PUBLISHED', p_enrollment, to_jsonb(s)::text);
  RETURN 'published';
END $$;

REVOKE ALL ON FUNCTION rpm.lesson_progress(uuid, uuid, text, text), rpm.has_keys(jsonb, text[]),
  rpm.score_answer(jsonb, jsonb) FROM PUBLIC;
-- An explicit list: a new public function is closed until it is added here.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpm_publish_summary(uuid, uuid, text, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.rpm_my_context(), public.rpm_teacher_learners(uuid),
  public.rpm_lesson_state(uuid, uuid, text, text), public.rpm_append_event(uuid, uuid, text),
  public.rpm_append_review(uuid, uuid, text), public.rpm_append_validation(uuid, uuid, text),
  public.rpm_publish_summary(uuid, uuid, text, text), public.rpm_employer_learners(uuid) TO authenticated;
COMMIT;
