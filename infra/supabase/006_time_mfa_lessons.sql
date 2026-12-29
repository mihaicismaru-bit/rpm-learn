-- RPM LEARN — time measured by the server, two-step sign-in for staff, and a list of lessons.
-- Run after 005 and before 007_draft_lessons.sql, as `postgres`. Works on a database that already has data,
-- and the older version of the web page keeps working with it.
BEGIN;

-- ---------------------------------------------------------------- two-step sign-in
-- Teachers and administrators need it in every real organisation. In a demo organisation it is optional.
-- Whoever has turned it on needs it everywhere: a stolen password alone is then not enough.
CREATE FUNCTION rpm.step_up(p_tenant uuid, p_role text) RETURNS text
  LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT CASE
    WHEN coalesce(auth.jwt()->>'aal', '') = 'aal2' THEN 'NONE'
    WHEN EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = auth.uid() AND f.status = 'verified') THEN 'VERIFY'
    WHEN p_role IN ('TEACHER','TENANT_ADMIN')
      AND NOT EXISTS (SELECT 1 FROM rpm.tenants t WHERE t.tenant_id = p_tenant AND t.is_demo) THEN 'ENROLL'
    ELSE 'NONE' END
$$;

CREATE OR REPLACE FUNCTION rpm.require_role(p_tenant uuid, p_roles text[]) RETURNS uuid
  LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid; v_role text;
BEGIN
  IF auth.uid() IS NULL THEN PERFORM rpm.deny('RPM_AUTH_REQUIRED'); END IF;
  SELECT m.principal_id, m.member_role INTO v_actor, v_role
    FROM rpm.principals p JOIN rpm.memberships m ON m.principal_id = p.principal_id
   WHERE p.oidc_subject = auth.uid()::text AND m.tenant_id = p_tenant
     AND m.active AND m.member_role = ANY (p_roles);
  IF v_actor IS NULL THEN PERFORM rpm.deny('RPM_ACCESS_DENIED'); END IF;
  IF rpm.step_up(p_tenant, v_role) <> 'NONE' THEN PERFORM rpm.deny('RPM_MFA_REQUIRED'); END IF;
  RETURN v_actor;
END $$;

-- The page asks here what to show. Before the second step it learns only the organisation and the role.
CREATE OR REPLACE FUNCTION public.rpm_my_context() RETURNS json
  LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  IF auth.uid() IS NULL THEN PERFORM rpm.deny('RPM_AUTH_REQUIRED'); END IF;
  RETURN (
    SELECT coalesce(json_agg(json_build_object(
      'tenantId', m.tenant_id, 'tenantName', t.legal_name, 'role', m.member_role,
      'actorId', m.principal_id, 'stepUp', s.step,
      'mfaActive', EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = auth.uid() AND f.status = 'verified'),
      'enrollments', CASE WHEN m.member_role = 'LEARNER' AND s.step = 'NONE' THEN (
        SELECT coalesce(json_agg(json_build_object('enrollmentId', e.enrollment_id,
          'learnerId', e.learner_id, 'courseCode', e.course_code) ORDER BY e.created_at), '[]'::json)
        FROM rpm.learners l JOIN rpm.enrollments e
          ON e.tenant_id = l.tenant_id AND e.learner_id = l.learner_id
        WHERE l.tenant_id = m.tenant_id AND l.principal_id = m.principal_id)
      ELSE '[]'::json END) ORDER BY t.legal_name), '[]'::json)
    FROM rpm.principals p
    JOIN rpm.memberships m ON m.principal_id = p.principal_id AND m.active
    JOIN rpm.tenants t ON t.tenant_id = m.tenant_id
    CROSS JOIN LATERAL (SELECT rpm.step_up(m.tenant_id, m.member_role) AS step) s
    WHERE p.oidc_subject = auth.uid()::text);
END $$;

-- ---------------------------------------------------------------- lessons
-- A draft was not checked by a teacher yet, so only demo organisations can open it.
ALTER TABLE rpm.lessons ADD COLUMN is_draft boolean NOT NULL DEFAULT false;
ALTER TABLE rpm.lessons ADD COLUMN sort_order integer NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION rpm.lesson_progress(p_tenant uuid, p_enrollment uuid, p_lesson text, p_version text,
    OUT head bigint, OUT cursor_pos int, OUT total int, OUT pending int, OUT completed boolean,
    OUT active_ms bigint, OUT time_entries int)
  LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_items jsonb;
BEGIN
  SELECT l.manifest->'items' INTO v_items FROM rpm.lessons l
    JOIN rpm.enrollments e ON e.course_code = l.course_code
    JOIN rpm.tenants t ON t.tenant_id = e.tenant_id
   WHERE l.lesson_id = p_lesson AND l.content_version = p_version AND l.active AND (t.is_demo OR NOT l.is_draft)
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

-- The caller is this learner, or a teacher assigned to them.
CREATE FUNCTION rpm.require_reader_of(p_tenant uuid, p_enrollment uuid) RETURNS boolean
  LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_role(p_tenant, ARRAY['LEARNER','TEACHER']);
BEGIN
  IF EXISTS (SELECT 1 FROM rpm.enrollments e JOIN rpm.learners l ON l.tenant_id = e.tenant_id AND l.learner_id = e.learner_id
      WHERE e.tenant_id = p_tenant AND e.enrollment_id = p_enrollment AND l.principal_id = v_actor) THEN RETURN true; END IF;
  PERFORM rpm.require_teacher_of(p_tenant, p_enrollment);
  RETURN false;
END $$;

-- ---------------------------------------------------------------- time
-- The page only says "this lesson is open and in use". The server reads its own clock, and time counts
-- only when an answer follows it. It shows work on the lesson, not who sits at the keyboard.
CREATE TABLE rpm.presence(
  tenant_id uuid NOT NULL,
  learner_id uuid NOT NULL,   -- one row per learner: two open windows never count twice
  enrollment_id uuid NOT NULL,
  lesson_id text NOT NULL,
  content_version text NOT NULL,
  last_seen timestamptz NOT NULL,
  pending_ms bigint NOT NULL DEFAULT 0 CHECK (pending_ms BETWEEN 0 AND 300000),
  PRIMARY KEY (tenant_id, learner_id),
  FOREIGN KEY (tenant_id, enrollment_id, learner_id) REFERENCES rpm.enrollments(tenant_id, enrollment_id, learner_id)
);
CREATE TABLE rpm.active_time(
  tenant_id uuid NOT NULL,
  enrollment_id uuid NOT NULL,
  lesson_id text NOT NULL,
  content_version text NOT NULL,
  work_date date NOT NULL,    -- the day in Romania
  active_ms bigint NOT NULL CHECK (active_ms BETWEEN 0 AND 90000000),
  PRIMARY KEY (tenant_id, enrollment_id, lesson_id, content_version, work_date),
  FOREIGN KEY (tenant_id, enrollment_id) REFERENCES rpm.enrollments(tenant_id, enrollment_id)
);
ALTER TABLE rpm.presence ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.presence FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.active_time ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.active_time FORCE ROW LEVEL SECURITY;
REVOKE ALL ON rpm.presence, rpm.active_time FROM PUBLIC;

-- A gap of more than 40 seconds between two signals is a break and counts as nothing.
CREATE FUNCTION rpm.gap_ms(p_from timestamptz, p_to timestamptz) RETURNS bigint
  LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT CASE WHEN p_to > p_from AND p_to - p_from <= interval '40 seconds'
    THEN floor(extract(epoch FROM p_to - p_from) * 1000)::bigint ELSE 0 END
$$;

CREATE FUNCTION public.rpm_presence(p_tenant uuid, p_enrollment uuid, p_lesson text, p_version text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_role(p_tenant, ARRAY['LEARNER']); v_learner uuid; v_now timestamptz; s record;
BEGIN
  SELECT l.learner_id INTO v_learner
    FROM rpm.enrollments e JOIN rpm.learners l ON l.tenant_id = e.tenant_id AND l.learner_id = e.learner_id
   WHERE e.tenant_id = p_tenant AND e.enrollment_id = p_enrollment AND l.principal_id = v_actor;
  IF v_learner IS NULL THEN PERFORM rpm.deny('RPM_ACCESS_DENIED'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  SELECT * INTO s FROM rpm.lesson_progress(p_tenant, p_enrollment, p_lesson, p_version);
  IF s.head = 0 OR s.completed OR s.pending > 0 OR s.cursor_pos >= s.total THEN
    DELETE FROM rpm.presence WHERE tenant_id = p_tenant AND learner_id = v_learner;
    RETURN 'not_counted';
  END IF;
  v_now := clock_timestamp();
  INSERT INTO rpm.presence AS p (tenant_id, learner_id, enrollment_id, lesson_id, content_version, last_seen)
  VALUES (p_tenant, v_learner, p_enrollment, p_lesson, p_version, v_now)
  ON CONFLICT (tenant_id, learner_id) DO UPDATE SET
    pending_ms = CASE WHEN (p.enrollment_id, p.lesson_id, p.content_version)
        = (excluded.enrollment_id, excluded.lesson_id, excluded.content_version)
      THEN least(p.pending_ms + rpm.gap_ms(p.last_seen, excluded.last_seen), 300000) ELSE 0 END,
    enrollment_id = excluded.enrollment_id, lesson_id = excluded.lesson_id,
    content_version = excluded.content_version, last_seen = greatest(p.last_seen, excluded.last_seen);
  RETURN 'counted';
END $$;

-- An accepted answer confirms the time before it, at most five minutes for one answer.
CREATE FUNCTION rpm.credit_time() RETURNS trigger
  LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_ms bigint;
BEGIN
  SELECT least(p.pending_ms + rpm.gap_ms(p.last_seen, NEW.received_at), 300000) INTO v_ms FROM rpm.presence p
   WHERE p.tenant_id = NEW.tenant_id AND p.learner_id = NEW.learner_id AND p.enrollment_id = NEW.enrollment_id
     AND p.lesson_id = NEW.lesson_id AND p.content_version = NEW.content_version FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  UPDATE rpm.presence SET pending_ms = 0, last_seen = greatest(last_seen, NEW.received_at)
   WHERE tenant_id = NEW.tenant_id AND learner_id = NEW.learner_id;
  INSERT INTO rpm.active_time AS a (tenant_id, enrollment_id, lesson_id, content_version, work_date, active_ms)
  VALUES (NEW.tenant_id, NEW.enrollment_id, NEW.lesson_id, NEW.content_version,
    (NEW.received_at AT TIME ZONE 'Europe/Bucharest')::date, v_ms)
  ON CONFLICT (tenant_id, enrollment_id, lesson_id, content_version, work_date)
    DO UPDATE SET active_ms = a.active_ms + excluded.active_ms;
  RETURN NULL;
END $$;
CREATE TRIGGER lesson_events_credit_time AFTER INSERT ON rpm.lesson_events
  FOR EACH ROW WHEN (NEW.event_type IN ('ITEM_ANSWERED','SPEAKING_SUBMITTED')) EXECUTE FUNCTION rpm.credit_time();

CREATE FUNCTION rpm.server_ms(p_tenant uuid, p_enrollment uuid, p_lesson text, p_version text) RETURNS bigint
  LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT coalesce(sum(active_ms), 0)::bigint FROM rpm.active_time WHERE tenant_id = p_tenant
    AND enrollment_id = p_enrollment AND lesson_id = p_lesson AND content_version = p_version
$$;

-- A validation keeps the server's time next to the teacher's record.
ALTER TABLE rpm.validation_records ADD COLUMN server_active_ms bigint;
CREATE FUNCTION rpm.stamp_validation_time() RETURNS trigger
  LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  NEW.server_active_ms := rpm.server_ms(NEW.tenant_id, NEW.enrollment_id, NEW.lesson_id, NEW.content_version);
  RETURN NEW;
END $$;
CREATE TRIGGER validation_records_server_time BEFORE INSERT ON rpm.validation_records
  FOR EACH ROW EXECUTE FUNCTION rpm.stamp_validation_time();

-- ---------------------------------------------------------------- what the pages read
CREATE FUNCTION public.rpm_lessons(p_tenant uuid, p_enrollment uuid) RETURNS json
  LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  PERFORM rpm.require_reader_of(p_tenant, p_enrollment);
  RETURN (SELECT coalesce(json_agg(json_build_object('lessonId', l.lesson_id, 'contentVersion', l.content_version,
      'draft', l.is_draft, 'completedItems', s.cursor_pos, 'totalItems', s.total,
      'status', CASE WHEN s.head = 0 THEN 'NOT_STARTED' WHEN s.completed THEN 'COMPLETED'
        WHEN s.pending > 0 THEN 'AWAITING_HUMAN_REVIEW' ELSE 'IN_PROGRESS' END,
      'serverActiveMs', rpm.server_ms(p_tenant, p_enrollment, l.lesson_id, l.content_version))
      ORDER BY l.sort_order, l.lesson_id), '[]'::json)
    FROM rpm.enrollments e JOIN rpm.tenants t ON t.tenant_id = e.tenant_id
    JOIN rpm.lessons l ON l.course_code = e.course_code AND l.active AND (t.is_demo OR NOT l.is_draft)
    CROSS JOIN LATERAL rpm.lesson_progress(p_tenant, p_enrollment, l.lesson_id, l.content_version) s
    WHERE e.tenant_id = p_tenant AND e.enrollment_id = p_enrollment);
END $$;

-- The employer report now carries the server's time. Nothing the browser says about time reaches it.
CREATE OR REPLACE FUNCTION public.rpm_publish_summary(p_tenant uuid, p_enrollment uuid, p_lesson text, p_version text) RETURNS text
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE v_actor uuid := rpm.require_teacher_of(p_tenant, p_enrollment); s record; v_status text; v_ms bigint;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || p_enrollment::text, 0));
  SELECT * INTO s FROM rpm.lesson_progress(p_tenant, p_enrollment, p_lesson, p_version);
  IF s.head = 0 THEN PERFORM rpm.reject('RPM_SUMMARY_NOT_STARTED'); END IF;
  v_ms := rpm.server_ms(p_tenant, p_enrollment, p_lesson, p_version);
  v_status := CASE WHEN s.completed THEN 'COMPLETED' WHEN s.pending > 0 THEN 'AWAITING_HUMAN_REVIEW' ELSE 'IN_PROGRESS' END;
  INSERT INTO rpm.progress_summaries AS t (tenant_id, enrollment_id, lesson_id, content_version, learner_status,
    completed_items, total_items, validated_ms, event_head, published_by)
  VALUES (p_tenant, p_enrollment, p_lesson, p_version, v_status, s.cursor_pos, s.total, v_ms, s.head, v_actor)
  ON CONFLICT (tenant_id, enrollment_id, lesson_id, content_version) DO UPDATE SET
    learner_status = excluded.learner_status, completed_items = excluded.completed_items,
    total_items = excluded.total_items, validated_ms = excluded.validated_ms, event_head = excluded.event_head,
    published_by = excluded.published_by, published_at = now();
  PERFORM rpm.audit(p_tenant, v_actor, 'PROGRESS_SUMMARY_PUBLISHED', p_enrollment, (to_jsonb(s) || jsonb_build_object('server_ms', v_ms))::text);
  RETURN 'published';
END $$;

REVOKE ALL ON FUNCTION rpm.step_up(uuid, text), rpm.require_reader_of(uuid, uuid), rpm.gap_ms(timestamptz, timestamptz),
  rpm.credit_time(), rpm.server_ms(uuid, uuid, text, text), rpm.stamp_validation_time() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rpm_presence(uuid, uuid, text, text), public.rpm_lessons(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpm_presence(uuid, uuid, text, text), public.rpm_lessons(uuid, uuid) TO authenticated;
COMMIT;
