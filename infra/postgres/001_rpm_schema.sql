-- RPM LEARN candidate schema v1, PostgreSQL 16+, no real learner data.
-- Requires migrations role/DB admin. No public SQL credentials in browser.
-- RLS is defense-in-depth; authoritative OIDC + tenant membership is checked by the server.
BEGIN;
CREATE SCHEMA IF NOT EXISTS rpm;
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='rpm_runtime') THEN
   CREATE ROLE rpm_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
 END IF;
END $$;
CREATE TABLE rpm.tenants(
 tenant_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 legal_name text NOT NULL CHECK(length(btrim(legal_name))>1),
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE rpm.principals(
 principal_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 oidc_subject text UNIQUE NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE rpm.memberships(
 tenant_id uuid NOT NULL REFERENCES rpm.tenants(tenant_id),
 principal_id uuid NOT NULL REFERENCES rpm.principals(principal_id),
 member_role text NOT NULL CHECK(member_role IN ('LEARNER','TEACHER','EMPLOYER_VIEWER','TENANT_ADMIN')),
 active boolean NOT NULL DEFAULT false,
 PRIMARY KEY (tenant_id,principal_id)
);
CREATE TABLE rpm.learners(
 tenant_id uuid NOT NULL REFERENCES rpm.tenants(tenant_id),
 learner_id uuid NOT NULL DEFAULT gen_random_uuid(),
 principal_id uuid NOT NULL,
 reges_start_date date,
 employment_end_date date,
 PRIMARY KEY (tenant_id,learner_id),
 UNIQUE (tenant_id,learner_id,principal_id),
 FOREIGN KEY (tenant_id,principal_id) REFERENCES rpm.memberships(tenant_id,principal_id)
);
CREATE TABLE rpm.teacher_assignments(
 tenant_id uuid NOT NULL,
 teacher_id uuid NOT NULL,
 learner_id uuid NOT NULL,
 active boolean NOT NULL DEFAULT false,
 PRIMARY KEY (tenant_id,teacher_id,learner_id),
 FOREIGN KEY (tenant_id,teacher_id) REFERENCES rpm.memberships(tenant_id,principal_id),
 FOREIGN KEY (tenant_id,learner_id) REFERENCES rpm.learners(tenant_id,learner_id)
);
CREATE TABLE rpm.enrollments(
 tenant_id uuid NOT NULL,
 enrollment_id uuid NOT NULL DEFAULT gen_random_uuid(),
 learner_id uuid NOT NULL,
 course_code text NOT NULL CHECK(course_code IN ('RLS-07','RLS-08','RLS-09')),
 course_version text NOT NULL,
 policy_status text NOT NULL DEFAULT 'LEGAL_CONFIG_REQUIRED'
   CHECK(policy_status IN ('LEGAL_CONFIG_REQUIRED','EVIDENCE_INCOMPLETE','HUMAN_REVIEW_REQUIRED')),
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY (tenant_id,enrollment_id),
 UNIQUE (tenant_id,enrollment_id,learner_id),
 FOREIGN KEY (tenant_id,learner_id) REFERENCES rpm.learners(tenant_id,learner_id)
);
CREATE TABLE rpm.lesson_events(
 tenant_id uuid NOT NULL,
 event_id uuid NOT NULL,
 enrollment_id uuid NOT NULL,
 learner_id uuid NOT NULL,
 event_seq bigint NOT NULL CHECK(event_seq>0),
 event_type text NOT NULL,
 occurred_at timestamptz NOT NULL,
 content_hash text NOT NULL CHECK(content_hash ~ '^[0-9a-f]{64}$'),
 payload jsonb NOT NULL DEFAULT '{}'::jsonb,
 PRIMARY KEY(tenant_id,event_id),
 UNIQUE(tenant_id,enrollment_id,event_seq),
 FOREIGN KEY(tenant_id,enrollment_id,learner_id)
  REFERENCES rpm.enrollments(tenant_id,enrollment_id,learner_id)
);
CREATE TABLE rpm.attendance_sessions(
 tenant_id uuid NOT NULL,
 attendance_id uuid NOT NULL,
 enrollment_id uuid NOT NULL,
 learner_id uuid NOT NULL,
 teacher_id uuid NOT NULL REFERENCES rpm.principals(principal_id),
 starts_at timestamptz NOT NULL,
 ends_at timestamptz NOT NULL,
 delivery_mode text NOT NULL CHECK(delivery_mode IN ('IN_PERSON','LIVE_REMOTE','ASYNC_REVIEWED')),
 review_status text NOT NULL DEFAULT 'PENDING'
   CHECK(review_status IN ('PENDING','TEACHER_VALID','RETRY','NEEDS_SUPPORT')),
 evidence_hash text CHECK(evidence_hash IS NULL OR evidence_hash ~ '^[0-9a-f]{64}$'),
 PRIMARY KEY(tenant_id,attendance_id),
 UNIQUE(tenant_id,attendance_id,enrollment_id,learner_id),
 FOREIGN KEY(tenant_id,enrollment_id,learner_id)
  REFERENCES rpm.enrollments(tenant_id,enrollment_id,learner_id),
 CHECK(ends_at>starts_at)
);
CREATE TABLE rpm.validated_time_credits(
 tenant_id uuid NOT NULL,
 credit_id uuid NOT NULL,
 attendance_id uuid NOT NULL,
 enrollment_id uuid NOT NULL,
 learner_id uuid NOT NULL,
 reviewed_by uuid NOT NULL REFERENCES rpm.principals(principal_id),
 minutes integer NOT NULL CHECK(minutes>0 AND minutes<=1440),
 teacher_decision text NOT NULL CHECK(teacher_decision='TEACHER_VALID'),
 legal_eligibility text NOT NULL DEFAULT 'UNDETERMINED' CHECK(legal_eligibility='UNDETERMINED'),
 policy_version text NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(tenant_id,credit_id),
 UNIQUE(tenant_id,attendance_id),
 FOREIGN KEY(tenant_id,attendance_id,enrollment_id,learner_id)
  REFERENCES rpm.attendance_sessions(tenant_id,attendance_id,enrollment_id,learner_id)
);
CREATE TABLE rpm.speaking_evidence(
 tenant_id uuid NOT NULL,
 speaking_id uuid NOT NULL,
 enrollment_id uuid NOT NULL,
 learner_id uuid NOT NULL,
 private_object_key text NOT NULL CHECK(length(private_object_key)>5 AND private_object_key !~ '^https?://'),
 sha256 text NOT NULL CHECK(sha256 ~ '^[0-9a-f]{64}$'),
 status text NOT NULL DEFAULT 'PENDING_HUMAN_REVIEW'
   CHECK(status IN ('PENDING_HUMAN_REVIEW','VALID','RETRY','NEEDS_SUPPORT')),
 submitted_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(tenant_id,speaking_id),
 FOREIGN KEY(tenant_id,enrollment_id,learner_id)
  REFERENCES rpm.enrollments(tenant_id,enrollment_id,learner_id)
);
CREATE TABLE rpm.teacher_reviews(
 tenant_id uuid NOT NULL,
 review_id uuid NOT NULL,
 speaking_id uuid NOT NULL,
 teacher_id uuid NOT NULL REFERENCES rpm.principals(principal_id),
 decision text NOT NULL CHECK(decision IN ('VALID','RETRY','NEEDS_SUPPORT')),
 reviewed_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(tenant_id,review_id),
 UNIQUE(tenant_id,speaking_id),
 FOREIGN KEY(tenant_id,speaking_id) REFERENCES rpm.speaking_evidence(tenant_id,speaking_id)
);
CREATE TABLE rpm.legal_assessments(
 tenant_id uuid NOT NULL,
 assessment_id uuid NOT NULL,
 enrollment_id uuid NOT NULL,
 status text NOT NULL DEFAULT 'LEGAL_CONFIG_REQUIRED'
   CHECK(status IN ('LEGAL_CONFIG_REQUIRED','EVIDENCE_INCOMPLETE','HUMAN_REVIEW_REQUIRED')),
 policy_version text,
 reviewer_reference text,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(tenant_id,assessment_id),
 FOREIGN KEY(tenant_id,enrollment_id) REFERENCES rpm.enrollments(tenant_id,enrollment_id)
);
CREATE TABLE rpm.evidence_artifacts(
 tenant_id uuid NOT NULL,
 artifact_id uuid NOT NULL,
 enrollment_id uuid NOT NULL,
 artifact_class text NOT NULL,
 private_object_key text NOT NULL CHECK(length(private_object_key)>5 AND private_object_key !~ '^https?://'),
 sha256 text NOT NULL CHECK(sha256 ~ '^[0-9a-f]{64}$'),
 added_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(tenant_id,artifact_id),
 FOREIGN KEY(tenant_id,enrollment_id) REFERENCES rpm.enrollments(tenant_id,enrollment_id)
);
CREATE TABLE rpm.audit_log(
 tenant_id uuid NOT NULL REFERENCES rpm.tenants(tenant_id),
 audit_id uuid NOT NULL,
 actor_id uuid NOT NULL REFERENCES rpm.principals(principal_id),
 action_name text NOT NULL,
 target_id uuid,
 event_at timestamptz NOT NULL DEFAULT now(),
 record_hash text CHECK(record_hash IS NULL OR record_hash ~ '^[0-9a-f]{64}$'),
 PRIMARY KEY(tenant_id,audit_id)
);
CREATE TABLE rpm.data_subject_requests(
 tenant_id uuid NOT NULL REFERENCES rpm.tenants(tenant_id),
 request_id uuid NOT NULL,
 subject_id uuid NOT NULL REFERENCES rpm.principals(principal_id),
 request_kind text NOT NULL CHECK(request_kind IN ('ACCESS','RECTIFY','ERASURE','RESTRICT','PORTABILITY','OBJECT')),
 state text NOT NULL DEFAULT 'OPEN' CHECK(state IN ('OPEN','REVIEW','CLOSED')),
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(tenant_id,request_id)
);
CREATE FUNCTION rpm.current_actor() RETURNS uuid LANGUAGE sql STABLE
 AS $$ SELECT NULLIF(current_setting('rpm.actor_id',true),'')::uuid $$;
CREATE FUNCTION rpm.current_tenant() RETURNS uuid LANGUAGE sql STABLE
 AS $$ SELECT NULLIF(current_setting('rpm.tenant_id',true),'')::uuid $$;
CREATE FUNCTION rpm.has_active_role(allowed text[]) RETURNS boolean LANGUAGE sql STABLE
 SET search_path = rpm, pg_temp
 AS $$ SELECT EXISTS(
   SELECT 1 FROM rpm.memberships m
    WHERE m.tenant_id = rpm.current_tenant()
      AND m.principal_id = rpm.current_actor()
      AND m.active
      AND m.member_role = ANY(allowed)
 ) $$;
-- Membership policy intentionally does not call has_active_role, avoiding recursive RLS.
CREATE FUNCTION rpm.is_assigned_teacher(row_tenant uuid,row_learner uuid) RETURNS boolean LANGUAGE sql STABLE
 SET search_path = rpm, pg_temp
 AS $rpm$ SELECT rpm.has_active_role(ARRAY['TEACHER']) AND EXISTS(
 SELECT 1 FROM rpm.teacher_assignments a WHERE a.tenant_id=row_tenant
 AND a.learner_id=row_learner AND a.teacher_id=rpm.current_actor() AND a.active
 ) $rpm$;
ALTER TABLE rpm.tenants ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.principals ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.learners ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.teacher_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.lesson_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.attendance_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.validated_time_credits ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.speaking_evidence ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.teacher_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.legal_assessments ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.evidence_artifacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.data_subject_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpm.tenants FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.principals FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.memberships FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.learners FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.teacher_assignments FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.enrollments FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.lesson_events FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.attendance_sessions FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.validated_time_credits FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.speaking_evidence FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.teacher_reviews FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.legal_assessments FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.evidence_artifacts FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.audit_log FORCE ROW LEVEL SECURITY;
ALTER TABLE rpm.data_subject_requests FORCE ROW LEVEL SECURITY;
CREATE POLICY principal_self_read ON rpm.principals FOR SELECT TO rpm_runtime
 USING(principal_id=rpm.current_actor());
CREATE POLICY membership_self_read ON rpm.memberships FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND principal_id=rpm.current_actor());
CREATE POLICY teacher_assignment_self_read ON rpm.teacher_assignments FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND teacher_id=rpm.current_actor()
 AND rpm.has_active_role(ARRAY['TEACHER']));
CREATE POLICY tenant_member_read ON rpm.tenants FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND rpm.has_active_role(ARRAY['LEARNER','TEACHER','EMPLOYER_VIEWER','TENANT_ADMIN']));
CREATE POLICY learner_scoped_read ON rpm.learners FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND (
   rpm.has_active_role(ARRAY['EMPLOYER_VIEWER','TENANT_ADMIN'])
   OR rpm.is_assigned_teacher(learners.tenant_id,learners.learner_id)
   OR (principal_id=rpm.current_actor() AND rpm.has_active_role(ARRAY['LEARNER']))
 ));
CREATE POLICY enrollment_scoped_read ON rpm.enrollments FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND (
   rpm.has_active_role(ARRAY['EMPLOYER_VIEWER','TENANT_ADMIN'])
   OR rpm.is_assigned_teacher(enrollments.tenant_id,enrollments.learner_id)
   OR (rpm.has_active_role(ARRAY['LEARNER']) AND EXISTS (
       SELECT 1 FROM rpm.learners l WHERE l.tenant_id=enrollments.tenant_id
       AND l.learner_id=enrollments.learner_id AND l.principal_id=rpm.current_actor()))
 ));
CREATE POLICY event_privacy_read ON rpm.lesson_events FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND (
   rpm.is_assigned_teacher(lesson_events.tenant_id,lesson_events.learner_id)
   OR (rpm.has_active_role(ARRAY['LEARNER']) AND EXISTS (
      SELECT 1 FROM rpm.learners l WHERE l.tenant_id=lesson_events.tenant_id
      AND l.learner_id=lesson_events.learner_id AND l.principal_id=rpm.current_actor()))
 ));
CREATE POLICY attendance_privacy_read ON rpm.attendance_sessions FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND (
   rpm.is_assigned_teacher(attendance_sessions.tenant_id,attendance_sessions.learner_id)
   OR (rpm.has_active_role(ARRAY['LEARNER']) AND EXISTS (
     SELECT 1 FROM rpm.learners l WHERE l.tenant_id=attendance_sessions.tenant_id
     AND l.learner_id=attendance_sessions.learner_id AND l.principal_id=rpm.current_actor()))
 ));
CREATE POLICY time_credit_privacy_read ON rpm.validated_time_credits FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND (
   rpm.is_assigned_teacher(validated_time_credits.tenant_id,validated_time_credits.learner_id)
   OR (rpm.has_active_role(ARRAY['LEARNER']) AND EXISTS (
     SELECT 1 FROM rpm.learners l WHERE l.tenant_id=validated_time_credits.tenant_id
     AND l.learner_id=validated_time_credits.learner_id AND l.principal_id=rpm.current_actor()))
 ));
CREATE POLICY speaking_private_read ON rpm.speaking_evidence FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND (
   rpm.is_assigned_teacher(speaking_evidence.tenant_id,speaking_evidence.learner_id)
   OR (rpm.has_active_role(ARRAY['LEARNER']) AND EXISTS (
     SELECT 1 FROM rpm.learners l WHERE l.tenant_id=speaking_evidence.tenant_id
     AND l.learner_id=speaking_evidence.learner_id AND l.principal_id=rpm.current_actor()))
 ));
CREATE POLICY teacher_review_private_read ON rpm.teacher_reviews FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND (
   EXISTS(SELECT 1 FROM rpm.speaking_evidence se WHERE se.tenant_id=teacher_reviews.tenant_id
   AND se.speaking_id=teacher_reviews.speaking_id
   AND rpm.is_assigned_teacher(se.tenant_id,se.learner_id))
   OR (rpm.has_active_role(ARRAY['LEARNER']) AND EXISTS (
     SELECT 1 FROM rpm.speaking_evidence s JOIN rpm.learners l
       ON l.tenant_id=s.tenant_id AND l.learner_id=s.learner_id
       WHERE s.tenant_id=teacher_reviews.tenant_id AND s.speaking_id=teacher_reviews.speaking_id
       AND l.principal_id=rpm.current_actor()))
 ));
CREATE POLICY legal_state_read ON rpm.legal_assessments FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND rpm.has_active_role(ARRAY['EMPLOYER_VIEWER','TENANT_ADMIN']));
CREATE POLICY artifact_private_read ON rpm.evidence_artifacts FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND EXISTS(
   SELECT 1 FROM rpm.enrollments e WHERE e.tenant_id=evidence_artifacts.tenant_id
   AND e.enrollment_id=evidence_artifacts.enrollment_id
   AND rpm.is_assigned_teacher(e.tenant_id,e.learner_id)
 ));
CREATE POLICY dsr_self_read ON rpm.data_subject_requests FOR SELECT TO rpm_runtime
 USING(tenant_id=rpm.current_tenant() AND subject_id=rpm.current_actor());
-- No RLS policy grants read access to audit_log via runtime; no sensitive table grants writes.
REVOKE ALL ON SCHEMA rpm FROM PUBLIC;
GRANT USAGE ON SCHEMA rpm TO rpm_runtime;
GRANT SELECT ON rpm.tenants,rpm.principals,rpm.memberships,rpm.learners,rpm.teacher_assignments,
 rpm.enrollments,rpm.lesson_events,rpm.attendance_sessions,
 rpm.validated_time_credits,rpm.speaking_evidence,rpm.teacher_reviews,
 rpm.legal_assessments,rpm.evidence_artifacts,rpm.data_subject_requests
 TO rpm_runtime;
GRANT EXECUTE ON FUNCTION rpm.current_actor(),rpm.current_tenant(),rpm.has_active_role(text[]),rpm.is_assigned_teacher(uuid,uuid) TO rpm_runtime;
REVOKE ALL ON rpm.audit_log FROM rpm_runtime;
COMMIT;
