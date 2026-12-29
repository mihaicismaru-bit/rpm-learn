-- FICTITIOUS DATA ONLY. First create these three users in Supabase > Authentication > Users,
-- each with its own strong password, then run this file in the SQL Editor.
BEGIN;
INSERT INTO rpm.tenants(tenant_id, legal_name, is_demo)
  VALUES ('d0000000-0000-4000-8000-000000000001', 'Angajator Demo (fictiv)', true);
SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000001', 'cursant@rpm-demo.test', 'LEARNER', 'Cursant 01');
SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000001', 'profesor@rpm-demo.test', 'TEACHER');
SELECT rpm.provision_member('d0000000-0000-4000-8000-000000000001', 'angajator@rpm-demo.test', 'EMPLOYER_VIEWER');
INSERT INTO rpm.teacher_assignments(tenant_id, teacher_id, learner_id, active)
  SELECT m.tenant_id, m.principal_id, l.learner_id, true
    FROM rpm.memberships m JOIN rpm.learners l ON l.tenant_id = m.tenant_id
   WHERE m.tenant_id = 'd0000000-0000-4000-8000-000000000001' AND m.member_role = 'TEACHER';
COMMIT;
