-- RPM LEARN — Supabase Free candidate. Synthetic data only; no legal or certificate authority.
-- Prerequisite: infra/postgres/001_rpm_schema.sql. Run both in the Supabase SQL Editor as `postgres`.
-- Browsers never read or write rpm.* tables. They only call the public.rpm_* functions below, and each
-- function derives the caller from the verified Supabase session (auth.uid()), never from a parameter.
-- The owner of these functions needs BYPASSRLS, which the Supabase `postgres` role has.
-- Always follow with 004_server_authority.sql, which replaces the write functions with stricter ones.
BEGIN;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user AND (rolbypassrls OR rolsuper)) THEN
    RAISE EXCEPTION 'RPM_MIGRATION_ROLE_NEEDS_BYPASSRLS';
  END IF;
END $$;

ALTER TABLE rpm.learners
  ADD COLUMN display_label text NOT NULL DEFAULT 'Cursant'
  CHECK (length(btrim(display_label)) BETWEEN 1 AND 80);

-- `record` keeps the client's exact JSON text: the canonical modules compare key order on read-back.
ALTER TABLE rpm.lesson_events
  ADD COLUMN lesson_id text NOT NULL DEFAULT 'UNSPECIFIED',
  ADD COLUMN content_version text NOT NULL DEFAULT 'UNSPECIFIED',
  ADD COLUMN client_event_id text,
  ADD COLUMN record text,
  ADD COLUMN received_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE rpm.lesson_events DROP CONSTRAINT lesson_events_tenant_id_enrollment_id_event_seq_key;
ALTER TABLE rpm.lesson_events
  ADD CONSTRAINT lesson_events_chain_key
    UNIQUE (tenant_id, enrollment_id, lesson_id, content_version, event_seq),
  ADD CONSTRAINT lesson_events_client_id_key UNIQUE (tenant_id, enrollment_id, client_event_id);

CREATE TABLE rpm.review_records(
  tenant_id uuid NOT NULL,
  enrollment_id uuid NOT NULL,
  review_id text NOT NULL,
  speaking_event_id text NOT NULL,
  lesson_id text NOT NULL,
  content_version text NOT NULL,
  teacher_id uuid NOT NULL,
  decision text NOT NULL CHECK (decision IN ('VALID','RETRY','NEEDS_SUPPORT')),
  record text NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, enrollment_id, review_id),
  UNIQUE (tenant_id, enrollment_id, speaking_event_id),
  FOREIGN KEY (tenant_id, enrollment_id) REFERENCES rpm.enrollments(tenant_id, enrollment_id),
  FOREIGN KEY (tenant_id, enrollment_id, speaking_event_id)
    REFERENCES rpm.lesson_events(tenant_id, enrollment_id, client_event_id),
  FOREIGN KEY (tenant_id, teacher_id) REFERENCES rpm.memberships(tenant_id, principal_id)
);

CREATE TABLE rpm.validation_records(
  tenant_id uuid NOT NULL,
  enrollment_id uuid NOT NULL,
  validation_id text NOT NULL,
  lesson_id text NOT NULL,
  content_version text NOT NULL,
  teacher_id uuid NOT NULL,
  validation_kind text NOT NULL CHECK (validation_kind IN ('PERIODIC','FINAL')),
  decision text NOT NULL CHECK (decision IN ('VALID','RETRY','NEEDS_SUPPORT')),
  validated_at_ms bigint NOT NULL CHECK (validated_at_ms > 0),
  record text NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, enrollment_id, validation_id),
  FOREIGN KEY (tenant_id, enrollment_id) REFERENCES rpm.enrollments(tenant_id, enrollment_id),
  FOREIGN KEY (tenant_id, teacher_id) REFERENCES rpm.memberships(tenant_id, principal_id)
);

-- The only progress data an employer can read. Published by the assigned teacher.
CREATE TABLE rpm.progress_summaries(
  tenant_id uuid NOT NULL,
  enrollment_id uuid NOT NULL,
  lesson_id text NOT NULL,
  content_version text NOT NULL,
  learner_status text NOT NULL CHECK (learner_status IN
    ('IN_PROGRESS','AWAITING_HUMAN_REVIEW','REVIEW_RESOLVED_PATH_PENDING','COMPLETED')),
  completed_items integer NOT NULL CHECK (completed_items >= 0),
  total_items integer NOT NULL CHECK (total_items BETWEEN 1 AND 500 AND completed_items <= total_items),
  validated_ms bigint NOT NULL CHECK (validated_ms >= 0),
  event_head bigint NOT NULL CHECK (event_head >= 0),
  published_by uuid NOT NULL,
  published_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, enrollment_id, lesson_id, content_version),
  FOREIGN KEY (tenant_id, enrollment_id) REFERENCES rpm.enrollments(tenant_id, enrollment_id),
  FOREIGN KEY (tenant_id, published_by) REFERENCES rpm.memberships(tenant_id, principal_id)
);

ALTER TABLE rpm.review_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.validation_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.progress_summaries ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.review_records FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.validation_records FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.progress_summaries FORCE ROW LEVEL SECURITY;
-- No policy on these three tables: direct access is denied to every role without BYPASSRLS.

CREATE FUNCTION rpm.deny(code text) RETURNS void LANGUAGE plpgsql
  SET search_path = pg_catalog, pg_temp AS $$
BEGIN RAISE EXCEPTION USING MESSAGE = code, ERRCODE = '42501'; END $$;

CREATE FUNCTION rpm.reject(code text) RETURNS void LANGUAGE plpgsql
  SET search_path = pg_catalog, pg_temp AS $$
BEGIN RAISE EXCEPTION USING MESSAGE = code, ERRCODE = 'P0001'; END $$;

-- Returns the caller's principal when they hold an active membership with an allowed role.
CREATE FUNCTION rpm.require_role(p_tenant uuid, p_roles text[]) RETURNS uuid
  LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
  IF auth.uid() IS NULL THEN PERFORM rpm.deny('RPM_AUTH_REQUIRED'); END IF;
  SELECT m.principal_id INTO v_actor
    FROM rpm.principals p JOIN rpm.memberships m ON m.principal_id = p.principal_id
   WHERE p.oidc_subject = auth.uid()::text AND m.tenant_id = p_tenant
     AND m.active AND m.member_role = ANY (p_roles);
  IF v_actor IS NULL THEN PERFORM rpm.deny('RPM_ACCESS_DENIED'); END IF;
  RETURN v_actor;
END $$;

CREATE FUNCTION rpm.require_teacher_of(p_tenant uuid, p_enrollment uuid) RETURNS uuid
  LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_role(p_tenant, ARRAY['TEACHER']);
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM rpm.enrollments e JOIN rpm.teacher_assignments a
      ON a.tenant_id = e.tenant_id AND a.learner_id = e.learner_id
     WHERE e.tenant_id = p_tenant AND e.enrollment_id = p_enrollment
       AND a.teacher_id = v_actor AND a.active)
  THEN PERFORM rpm.deny('RPM_ACCESS_DENIED'); END IF;
  RETURN v_actor;
END $$;

CREATE FUNCTION rpm.audit(p_tenant uuid, p_actor uuid, p_action text, p_target uuid, p_record text)
  RETURNS void LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $$
  INSERT INTO rpm.audit_log(tenant_id, audit_id, actor_id, action_name, target_id, record_hash)
  VALUES (p_tenant, gen_random_uuid(), p_actor, p_action, p_target,
          encode(sha256(convert_to(p_record, 'UTF8')), 'hex'))
$$;

CREATE FUNCTION rpm.parse_record(p_record text, p_keys text[]) RETURNS jsonb
  LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE v jsonb;
BEGIN
  IF p_record IS NULL OR octet_length(p_record) > 16384 THEN PERFORM rpm.reject('RPM_RECORD_SIZE_INVALID'); END IF;
  BEGIN v := p_record::jsonb;
  EXCEPTION WHEN OTHERS THEN PERFORM rpm.reject('RPM_RECORD_JSON_INVALID'); END;
  IF jsonb_typeof(v) <> 'object'
     OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(v) k)
        IS DISTINCT FROM (SELECT array_agg(k ORDER BY k) FROM unnest(p_keys) k)
  THEN PERFORM rpm.reject('RPM_RECORD_SHAPE_INVALID'); END IF;
  RETURN v;
END $$;

CREATE FUNCTION public.rpm_my_context() RETURNS json
  LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL THEN PERFORM rpm.deny('RPM_AUTH_REQUIRED'); END IF;
  RETURN (
    SELECT coalesce(json_agg(json_build_object(
      'tenantId', m.tenant_id, 'tenantName', t.legal_name, 'role', m.member_role,
      'actorId', m.principal_id,
      'enrollments', CASE WHEN m.member_role = 'LEARNER' THEN (
        SELECT coalesce(json_agg(json_build_object('enrollmentId', e.enrollment_id,
          'learnerId', e.learner_id, 'courseCode', e.course_code) ORDER BY e.created_at), '[]'::json)
        FROM rpm.learners l JOIN rpm.enrollments e
          ON e.tenant_id = l.tenant_id AND e.learner_id = l.learner_id
        WHERE l.tenant_id = m.tenant_id AND l.principal_id = m.principal_id)
      ELSE '[]'::json END) ORDER BY t.legal_name), '[]'::json)
    FROM rpm.principals p
    JOIN rpm.memberships m ON m.principal_id = p.principal_id AND m.active
    JOIN rpm.tenants t ON t.tenant_id = m.tenant_id
    WHERE p.oidc_subject = auth.uid()::text);
END $$;

CREATE FUNCTION public.rpm_teacher_learners(p_tenant uuid) RETURNS json
  LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_role(p_tenant, ARRAY['TEACHER']);
BEGIN
  RETURN (
    SELECT coalesce(json_agg(json_build_object('enrollmentId', e.enrollment_id, 'learnerId', l.learner_id,
      'label', l.display_label, 'courseCode', e.course_code) ORDER BY l.display_label, e.created_at), '[]'::json)
    FROM rpm.teacher_assignments a
    JOIN rpm.learners l ON l.tenant_id = a.tenant_id AND l.learner_id = a.learner_id
    JOIN rpm.enrollments e ON e.tenant_id = l.tenant_id AND e.learner_id = l.learner_id
    WHERE a.tenant_id = p_tenant AND a.teacher_id = v_actor AND a.active);
END $$;

CREATE FUNCTION public.rpm_lesson_state(p_tenant uuid, p_enrollment uuid, p_lesson text, p_version text)
  RETURNS json LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_role(p_tenant, ARRAY['LEARNER','TEACHER']);
        v_learner uuid; v_owner uuid; v_is_owner boolean;
BEGIN
  SELECT l.learner_id, l.principal_id INTO v_learner, v_owner
    FROM rpm.enrollments e JOIN rpm.learners l ON l.tenant_id = e.tenant_id AND l.learner_id = e.learner_id
   WHERE e.tenant_id = p_tenant AND e.enrollment_id = p_enrollment;
  v_is_owner := v_owner IS NOT DISTINCT FROM v_actor AND v_owner IS NOT NULL;
  IF NOT v_is_owner THEN PERFORM rpm.require_teacher_of(p_tenant, p_enrollment); END IF;
  RETURN json_build_object(
    'learnerId', v_learner,
    'events', (SELECT coalesce(json_agg(ev.record ORDER BY ev.event_seq), '[]'::json) FROM rpm.lesson_events ev
      WHERE ev.tenant_id = p_tenant AND ev.enrollment_id = p_enrollment
        AND ev.lesson_id = p_lesson AND ev.content_version = p_version AND ev.record IS NOT NULL),
    'reviews', (SELECT coalesce(json_agg(r.record ORDER BY r.received_at, r.review_id), '[]'::json)
      FROM rpm.review_records r WHERE r.tenant_id = p_tenant AND r.enrollment_id = p_enrollment
        AND r.lesson_id = p_lesson AND r.content_version = p_version),
    'validations', CASE WHEN v_is_owner THEN '[]'::json ELSE
      (SELECT coalesce(json_agg(v.record ORDER BY v.received_at, v.validation_id), '[]'::json)
      FROM rpm.validation_records v WHERE v.tenant_id = p_tenant AND v.enrollment_id = p_enrollment
        AND v.lesson_id = p_lesson AND v.content_version = p_version) END);
END $$;

CREATE FUNCTION public.rpm_append_event(p_tenant uuid, p_enrollment uuid, p_record text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  v_actor uuid := rpm.require_role(p_tenant, ARRAY['LEARNER']);
  v_learner uuid; v jsonb; v_existing text; v_head bigint; v_seq bigint; v_ts bigint;
  v_credit numeric; v_first timestamptz; v_id text; v_now_ms bigint := floor(extract(epoch FROM clock_timestamp())*1000);
BEGIN
  SELECT l.learner_id INTO v_learner
    FROM rpm.enrollments e JOIN rpm.learners l ON l.tenant_id = e.tenant_id AND l.learner_id = e.learner_id
   WHERE e.tenant_id = p_tenant AND e.enrollment_id = p_enrollment AND l.principal_id = v_actor;
  IF v_learner IS NULL THEN PERFORM rpm.deny('RPM_ACCESS_DENIED'); END IF;
  v := rpm.parse_record(p_record, ARRAY['schemaVersion','eventId','sessionId','subjectId','organisationId',
    'role','seq','type','lessonId','contentVersion','itemId','ts','payload']);
  v_id := v->>'eventId';
  IF v->>'subjectId' IS DISTINCT FROM v_learner::text OR v->>'organisationId' IS DISTINCT FROM p_tenant::text
     OR v->>'role' IS DISTINCT FROM 'LEARNER' THEN PERFORM rpm.deny('RPM_EVENT_SCOPE_MISMATCH'); END IF;
  IF coalesce(v->>'type','') NOT IN ('SESSION_STARTED','ITEM_PRESENTED','ITEM_ANSWERED','AUDIO_STARTED',
     'AUDIO_ENDED','SPEAKING_SUBMITTED','TIME_SLICE','LESSON_COMPLETED')
  THEN PERFORM rpm.reject('RPM_EVENT_TYPE_FORBIDDEN'); END IF;
  IF jsonb_typeof(v->'eventId') <> 'string' OR length(v_id) NOT BETWEEN 8 AND 200
     OR jsonb_typeof(v->'lessonId') <> 'string' OR length(v->>'lessonId') NOT BETWEEN 1 AND 200
     OR jsonb_typeof(v->'contentVersion') <> 'string' OR length(v->>'contentVersion') NOT BETWEEN 1 AND 200
     OR v->>'seq' !~ '^[1-9][0-9]{0,8}$' OR v->>'ts' !~ '^[1-9][0-9]{0,14}$'
     OR jsonb_typeof(v->'payload') <> 'object'
  THEN PERFORM rpm.reject('RPM_EVENT_FIELD_INVALID'); END IF;
  v_seq := (v->>'seq')::bigint; v_ts := (v->>'ts')::bigint;
  IF v_ts > v_now_ms + 300000 THEN PERFORM rpm.reject('RPM_EVENT_CLOCK_AHEAD'); END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  SELECT record INTO v_existing FROM rpm.lesson_events
   WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment AND client_event_id = v_id;
  IF FOUND THEN
    IF v_existing IS DISTINCT FROM p_record THEN PERFORM rpm.reject('RPM_EVENT_ID_REUSE'); END IF;
    RETURN 'duplicate';
  END IF;
  SELECT coalesce(max(event_seq), 0), min(received_at) INTO v_head, v_first FROM rpm.lesson_events
   WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment
     AND lesson_id = v->>'lessonId' AND content_version = v->>'contentVersion';
  IF v_seq <> v_head + 1 THEN PERFORM rpm.reject('RPM_EVENT_SEQUENCE_CONFLICT'); END IF;
  IF v_seq > 5000 THEN PERFORM rpm.reject('RPM_EVENT_LIMIT'); END IF;

  -- Learning time can never exceed the time that passed on the server since the lesson began.
  IF v->>'type' = 'TIME_SLICE' THEN
    IF coalesce(v->'payload'->>'durationMs','') !~ '^[0-9]{1,5}$'
       OR (v->'payload'->>'durationMs')::int > 45000 THEN PERFORM rpm.reject('RPM_TIME_SLICE_INVALID'); END IF;
    SELECT coalesce(sum((record::jsonb->'payload'->>'durationMs')::numeric), 0) INTO v_credit
      FROM rpm.lesson_events WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment
       AND lesson_id = v->>'lessonId' AND content_version = v->>'contentVersion' AND event_type = 'TIME_SLICE';
    IF v_credit + (v->'payload'->>'durationMs')::numeric
       > extract(epoch FROM clock_timestamp() - coalesce(v_first, clock_timestamp())) * 1000 + 5000
    THEN PERFORM rpm.reject('RPM_TIME_EXCEEDS_SERVER_CLOCK'); END IF;
  END IF;

  INSERT INTO rpm.lesson_events(tenant_id, event_id, enrollment_id, learner_id, event_seq, event_type,
    occurred_at, content_hash, payload, lesson_id, content_version, client_event_id, record, received_at)
  VALUES (p_tenant, gen_random_uuid(), p_enrollment, v_learner, v_seq, v->>'type',
    to_timestamp(v_ts / 1000.0), encode(sha256(convert_to(p_record, 'UTF8')), 'hex'), v->'payload',
    v->>'lessonId', v->>'contentVersion', v_id, p_record, clock_timestamp());
  RETURN 'appended';
END $$;

CREATE FUNCTION public.rpm_append_review(p_tenant uuid, p_enrollment uuid, p_record text) RETURNS text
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
  SELECT learner_id, event_seq, lesson_id, content_version, record::jsonb->>'itemId' AS item_id INTO v_event
    FROM rpm.lesson_events WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment
     AND client_event_id = v->>'speakingEventId' AND event_type = 'SPEAKING_SUBMITTED';
  IF NOT FOUND OR v_event.learner_id::text IS DISTINCT FROM v->>'learnerSubjectId'
     OR v_event.event_seq::text IS DISTINCT FROM v->>'speakingEventSeq'
     OR v_event.lesson_id IS DISTINCT FROM v->>'lessonId'
     OR v_event.content_version IS DISTINCT FROM v->>'contentVersion'
     OR v_event.item_id IS DISTINCT FROM v->>'itemId'
  THEN PERFORM rpm.reject('RPM_REVIEW_SOURCE_MISMATCH'); END IF;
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

CREATE FUNCTION public.rpm_append_validation(p_tenant uuid, p_enrollment uuid, p_record text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_teacher_of(p_tenant, p_enrollment); v jsonb; v_existing text; v_learner uuid;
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
  IF coalesce(v->>'validatedAt','') !~ '^[1-9][0-9]{0,14}$' THEN PERFORM rpm.reject('RPM_VALIDATION_TIME_INVALID'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  SELECT record INTO v_existing FROM rpm.validation_records WHERE tenant_id = p_tenant
     AND enrollment_id = p_enrollment AND validation_id = v->>'validationId';
  IF FOUND THEN
    IF v_existing IS DISTINCT FROM p_record THEN PERFORM rpm.reject('RPM_VALIDATION_ID_REUSE'); END IF;
    RETURN 'duplicate';
  END IF;
  IF v->>'validationKind' = 'FINAL' AND NOT EXISTS (SELECT 1 FROM rpm.lesson_events
      WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment AND lesson_id = v->>'lessonId'
        AND content_version = v->>'contentVersion' AND event_type = 'LESSON_COMPLETED')
  THEN PERFORM rpm.reject('RPM_FINAL_VALIDATION_LESSON_INCOMPLETE'); END IF;
  INSERT INTO rpm.validation_records(tenant_id, enrollment_id, validation_id, lesson_id, content_version,
    teacher_id, validation_kind, decision, validated_at_ms, record)
  VALUES (p_tenant, p_enrollment, v->>'validationId', v->>'lessonId', v->>'contentVersion', v_actor,
    v->>'validationKind', v->>'decision', (v->>'validatedAt')::bigint, p_record);
  PERFORM rpm.audit(p_tenant, v_actor, 'TEACHER_VALIDATION_' || (v->>'validationKind'), p_enrollment, p_record);
  RETURN 'appended';
END $$;

CREATE FUNCTION public.rpm_publish_summary(p_tenant uuid, p_enrollment uuid, p_record text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_teacher_of(p_tenant, p_enrollment); v jsonb; v_head bigint; v_credit numeric;
BEGIN
  v := rpm.parse_record(p_record, ARRAY['lessonId','contentVersion','learnerStatus','completedItems','totalItems',
    'validatedLearningTimeMs','eventHead']);
  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  SELECT coalesce(max(event_seq), 0),
         coalesce(sum(CASE WHEN event_type = 'TIME_SLICE' THEN (record::jsonb->'payload'->>'durationMs')::numeric END), 0)
    INTO v_head, v_credit FROM rpm.lesson_events WHERE tenant_id = p_tenant AND enrollment_id = p_enrollment
     AND lesson_id = v->>'lessonId' AND content_version = v->>'contentVersion';
  IF v_head = 0 OR v->>'eventHead' IS DISTINCT FROM v_head::text THEN PERFORM rpm.reject('RPM_SUMMARY_STALE'); END IF;
  IF (v->>'validatedLearningTimeMs')::numeric > v_credit THEN PERFORM rpm.reject('RPM_SUMMARY_TIME_INVALID'); END IF;
  INSERT INTO rpm.progress_summaries AS s (tenant_id, enrollment_id, lesson_id, content_version, learner_status,
    completed_items, total_items, validated_ms, event_head, published_by)
  VALUES (p_tenant, p_enrollment, v->>'lessonId', v->>'contentVersion', v->>'learnerStatus',
    (v->>'completedItems')::int, (v->>'totalItems')::int, (v->>'validatedLearningTimeMs')::bigint, v_head, v_actor)
  ON CONFLICT (tenant_id, enrollment_id, lesson_id, content_version) DO UPDATE SET
    learner_status = excluded.learner_status, completed_items = excluded.completed_items,
    total_items = excluded.total_items, validated_ms = excluded.validated_ms, event_head = excluded.event_head,
    published_by = excluded.published_by, published_at = now();
  PERFORM rpm.audit(p_tenant, v_actor, 'PROGRESS_SUMMARY_PUBLISHED', p_enrollment, p_record);
  RETURN 'published';
END $$;

CREATE FUNCTION public.rpm_employer_learners(p_tenant uuid) RETURNS json
  LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  PERFORM rpm.require_role(p_tenant, ARRAY['EMPLOYER_VIEWER','TENANT_ADMIN']);
  RETURN (
    SELECT coalesce(json_agg(json_build_object(
      'enrollmentId', e.enrollment_id, 'learnerId', l.learner_id, 'label', l.display_label,
      'courseCode', e.course_code, 'policyStatus', e.policy_status,
      'summaries', (SELECT coalesce(json_agg(json_build_object('lessonId', s.lesson_id,
          'contentVersion', s.content_version, 'learnerStatus', s.learner_status,
          'completedItems', s.completed_items, 'totalItems', s.total_items,
          'validatedLearningTimeMs', s.validated_ms, 'publishedAt', s.published_at) ORDER BY s.lesson_id), '[]'::json)
        FROM rpm.progress_summaries s WHERE s.tenant_id = e.tenant_id AND s.enrollment_id = e.enrollment_id),
      'validations', (SELECT coalesce(json_agg(json_build_object('organisationId', v.tenant_id,
          'learnerSubjectId', e.learner_id, 'lessonId', v.lesson_id, 'contentVersion', v.content_version,
          'validationKind', v.validation_kind, 'decision', v.decision, 'validatedAt', v.validated_at_ms)
          ORDER BY v.validated_at_ms), '[]'::json)
        FROM rpm.validation_records v WHERE v.tenant_id = e.tenant_id AND v.enrollment_id = e.enrollment_id)
    ) ORDER BY l.display_label, e.created_at), '[]'::json)
    FROM rpm.enrollments e JOIN rpm.learners l ON l.tenant_id = e.tenant_id AND l.learner_id = e.learner_id
    WHERE e.tenant_id = p_tenant);
END $$;

-- Operator-only helper for the SQL Editor. Create the login in Supabase Auth first.
CREATE FUNCTION rpm.provision_member(p_tenant uuid, p_email text, p_role text, p_label text DEFAULT NULL)
  RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_subject text; v_principal uuid; v_learner uuid;
BEGIN
  SELECT id::text INTO v_subject FROM auth.users WHERE lower(email) = lower(p_email);
  IF v_subject IS NULL THEN RAISE EXCEPTION 'RPM_AUTH_USER_NOT_FOUND: %', p_email; END IF;
  INSERT INTO rpm.principals(oidc_subject) VALUES (v_subject)
    ON CONFLICT (oidc_subject) DO UPDATE SET oidc_subject = excluded.oidc_subject
    RETURNING principal_id INTO v_principal;
  INSERT INTO rpm.memberships(tenant_id, principal_id, member_role, active)
    VALUES (p_tenant, v_principal, p_role, true);
  IF p_role = 'LEARNER' THEN
    INSERT INTO rpm.learners(tenant_id, principal_id, display_label)
      VALUES (p_tenant, v_principal, coalesce(p_label, 'Cursant')) RETURNING learner_id INTO v_learner;
    INSERT INTO rpm.enrollments(tenant_id, learner_id, course_code, course_version)
      VALUES (p_tenant, v_learner, 'RLS-07', 'rpm-rls07@test');
  END IF;
  RETURN v_principal;
END $$;

-- Supabase grants EXECUTE on new public functions to anon and authenticated by default. Undo that first.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rpm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION rpm.current_actor(), rpm.current_tenant(), rpm.has_active_role(text[]),
  rpm.is_assigned_teacher(uuid, uuid) TO rpm_runtime;
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'rpm\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
REVOKE ALL ON SCHEMA rpm FROM anon, authenticated;
COMMIT;
