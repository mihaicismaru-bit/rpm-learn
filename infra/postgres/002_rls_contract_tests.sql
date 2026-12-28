-- RPM LEARN candidate PostgreSQL 16 actual RLS and constraint assertions.
-- All fixture identifiers and evidence are synthetic. NO REAL DATA.
\set ON_ERROR_STOP on
INSERT INTO rpm.tenants(tenant_id,legal_name) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Synthetic Employer A'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Synthetic Employer B');
INSERT INTO rpm.principals(principal_id,oidc_subject) VALUES
 ('11111111-1111-4111-8111-111111111111','test:learner-a'),
 ('22222222-2222-4222-8222-222222222222','test:teacher-a'),
 ('33333333-3333-4333-8333-333333333333','test:employer-a'),
 ('44444444-4444-4444-8444-444444444444','test:learner-b'),
 ('55555555-5555-4555-8555-555555555555','test:unassigned-teacher-a');
INSERT INTO rpm.memberships(tenant_id,principal_id,member_role,active) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','LEARNER',true),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','22222222-2222-4222-8222-222222222222','TEACHER',true),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','33333333-3333-4333-8333-333333333333','EMPLOYER_VIEWER',true),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','44444444-4444-4444-8444-444444444444','LEARNER',true),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','55555555-5555-4555-8555-555555555555','TEACHER',true);
INSERT INTO rpm.learners(tenant_id,learner_id,principal_id) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-aaaa-4111-8111-111111111111','11111111-1111-4111-8111-111111111111'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','44444444-bbbb-4444-8444-444444444444','44444444-4444-4444-8444-444444444444');
INSERT INTO rpm.teacher_assignments(tenant_id,teacher_id,learner_id,active) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','22222222-2222-4222-8222-222222222222','11111111-aaaa-4111-8111-111111111111',true);
INSERT INTO rpm.enrollments(tenant_id,enrollment_id,learner_id,course_code,course_version) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaa1111-aaaa-4111-8111-aaaaaaaaaaaa','11111111-aaaa-4111-8111-111111111111','RLS-07','test@1'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbb4444-bbbb-4444-8444-bbbbbbbbbbbb','44444444-bbbb-4444-8444-444444444444','RLS-07','test@1');
INSERT INTO rpm.lesson_events(tenant_id,event_id,enrollment_id,learner_id,event_seq,event_type,occurred_at,content_hash) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaa2222-aaaa-4222-8222-aaaaaaaaaaaa','aaaa1111-aaaa-4111-8111-aaaaaaaaaaaa','11111111-aaaa-4111-8111-111111111111',1,'ITEM_ANSWERED',now(),repeat('a',64)),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbb2222-bbbb-4222-8222-bbbbbbbbbbbb','bbbb4444-bbbb-4444-8444-bbbbbbbbbbbb','44444444-bbbb-4444-8444-444444444444',1,'ITEM_ANSWERED',now(),repeat('b',64));
INSERT INTO rpm.speaking_evidence(tenant_id,speaking_id,enrollment_id,learner_id,private_object_key,sha256) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaa3333-aaaa-4333-8333-aaaaaaaaaaaa','aaaa1111-aaaa-4111-8111-aaaaaaaaaaaa','11111111-aaaa-4111-8111-111111111111','private/a/evidence-01',repeat('c',64)),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','bbbb3333-bbbb-4333-8333-bbbbbbbbbbbb','bbbb4444-bbbb-4444-8444-bbbbbbbbbbbb','44444444-bbbb-4444-8444-444444444444','private/b/evidence-01',repeat('d',64));
-- COMPLIANT cannot be persisted in an unapproved legal configuration.
DO $$ BEGIN
 BEGIN
  INSERT INTO rpm.legal_assessments(tenant_id,assessment_id,enrollment_id,status)
   VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaa5555-aaaa-4555-8555-aaaaaaaaaaaa','aaaa1111-aaaa-4111-8111-aaaaaaaaaaaa','COMPLIANT');
  RAISE EXCEPTION 'RPM_TEST_FAIL_COMPLIANT_ACCEPTED';
 EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN
  INSERT INTO rpm.lesson_events(tenant_id,event_id,enrollment_id,learner_id,event_seq,event_type,occurred_at,content_hash)
  VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaa6666-aaaa-4666-8666-aaaaaaaaaaaa','bbbb4444-bbbb-4444-8444-bbbbbbbbbbbb','44444444-bbbb-4444-8444-444444444444',2,'ITEM_ANSWERED',now(),repeat('a',64));
  RAISE EXCEPTION 'RPM_TEST_FAIL_CROSS_TENANT_FK_ACCEPTED';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $$;
SET ROLE rpm_runtime;
-- No authenticated context: fail closed.
DO $$ BEGIN IF (SELECT count(*) FROM rpm.lesson_events) <> 0 THEN
 RAISE EXCEPTION 'RPM_TEST_NO_CONTEXT_DISCLOSED'; END IF; END $$;
SET rpm.tenant_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
SET rpm.actor_id = '11111111-1111-4111-8111-111111111111';
DO $$ BEGIN
 IF (SELECT count(*) FROM rpm.lesson_events)<>1 THEN RAISE EXCEPTION 'RPM_TEST_LEARNER_EVENTS'; END IF;
 IF (SELECT count(*) FROM rpm.speaking_evidence)<>1 THEN RAISE EXCEPTION 'RPM_TEST_LEARNER_SPEAKING'; END IF;
 IF (SELECT count(*) FROM rpm.enrollments)<>1 THEN RAISE EXCEPTION 'RPM_TEST_LEARNER_ENROLLMENT'; END IF;
END $$;
-- Claim foreign tenant ID without membership: zero data.
SET rpm.tenant_id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
DO $$ BEGIN
 IF (SELECT count(*) FROM rpm.enrollments)<>0 OR (SELECT count(*) FROM rpm.lesson_events)<>0
 OR (SELECT count(*) FROM rpm.speaking_evidence)<>0
 THEN RAISE EXCEPTION 'RPM_TEST_TENANT_SPOOF_LEAK'; END IF;
END $$;
-- Employer sees tenant learner/progress metadata but no raw events/media/teacher-review.
SET rpm.tenant_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
SET rpm.actor_id = '33333333-3333-4333-8333-333333333333';
DO $$ BEGIN
 IF (SELECT count(*) FROM rpm.learners)<>1 OR (SELECT count(*) FROM rpm.enrollments)<>1
 THEN RAISE EXCEPTION 'RPM_TEST_EMPLOYER_TENANT_METADATA'; END IF;
 IF (SELECT count(*) FROM rpm.lesson_events)<>0 OR (SELECT count(*) FROM rpm.speaking_evidence)<>0
 OR (SELECT count(*) FROM rpm.teacher_reviews)<>0
 THEN RAISE EXCEPTION 'RPM_TEST_EMPLOYER_SENSITIVE_EXPOSURE'; END IF;
END $$;
-- Teacher can review only their own active tenant.
SET rpm.actor_id = '22222222-2222-4222-8222-222222222222';
DO $$ BEGIN
 IF (SELECT count(*) FROM rpm.lesson_events)<>1 OR (SELECT count(*) FROM rpm.speaking_evidence)<>1
 THEN RAISE EXCEPTION 'RPM_TEST_TEACHER_ROLE_ACCESS'; END IF;
END $$;
-- Unassigned teacher in same tenant must NOT see any learner data or recordings.
SET rpm.actor_id = '55555555-5555-4555-8555-555555555555';
DO $teacher$ BEGIN
 IF (SELECT count(*) FROM rpm.learners)<>0 OR
 (SELECT count(*) FROM rpm.enrollments)<>0 OR
 (SELECT count(*) FROM rpm.lesson_events)<>0 OR
 (SELECT count(*) FROM rpm.speaking_evidence)<>0
 THEN RAISE EXCEPTION 'RPM_TEST_UNASSIGNED_TEACHER_DATA_LEAK'; END IF;
END $teacher$;
SET rpm.actor_id = '22222222-2222-4222-8222-222222222222';
-- Client/runtime cannot modify authoritative evidence or membership tables directly.
DO $$ BEGIN
 BEGIN
  INSERT INTO rpm.memberships(tenant_id,principal_id,member_role,active)
   VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','44444444-4444-4444-8444-444444444444','TEACHER',true);
  RAISE EXCEPTION 'RPM_TEST_RUNTIME_MEMBER_WRITE_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  DELETE FROM rpm.lesson_events;
  RAISE EXCEPTION 'RPM_TEST_RUNTIME_EVENT_DELETE_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
SELECT 'RPM_POSTGRES_RLS_REAL_DB_PASS role-tenant-isolation teacher-assignment employer-privacy deny-writes course-compliance-disabled composite-fks' AS result;
