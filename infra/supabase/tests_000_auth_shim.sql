-- TEST ONLY. Recreates the parts of Supabase that the migration uses. Never run this on Supabase.
CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN;
CREATE ROLE authenticator LOGIN NOINHERIT PASSWORD 'rpm-test-only';
GRANT anon, authenticated TO authenticator;
CREATE ROLE supabase_owner NOLOGIN NOSUPERUSER CREATEROLE BYPASSRLS;
CREATE SCHEMA auth AUTHORIZATION supabase_owner;
GRANT CREATE, USAGE ON SCHEMA public TO supabase_owner;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated;
SET ROLE supabase_owner;
CREATE TABLE auth.users(id uuid PRIMARY KEY, email text UNIQUE NOT NULL);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'sub', '')::uuid $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS
  $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE TABLE auth.mfa_factors(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id), status text NOT NULL);
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated;
RESET ROLE;
DO $$ BEGIN EXECUTE format('GRANT CREATE ON DATABASE %I TO supabase_owner', current_database()); END $$;
INSERT INTO auth.users VALUES
  ('a1000000-0000-4000-8000-000000000001','cursant@rpm-demo.test'),
  ('a1000000-0000-4000-8000-000000000002','profesor@rpm-demo.test'),
  ('a1000000-0000-4000-8000-000000000003','angajator@rpm-demo.test'),
  ('a1000000-0000-4000-8000-000000000004','strain@rpm-demo.test'),
  ('a1000000-0000-4000-8000-000000000005','profesor2@rpm-demo.test');
