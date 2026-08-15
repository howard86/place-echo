-- ============================================================================
-- TEST HARNESS ONLY — NOT PART OF THE REAL DEPLOYMENT.
--
-- A real Supabase project provisions roles (anon/authenticated/service_role/
-- supabase_auth_admin), the `auth` schema (auth.users, auth.uid(), Auth
-- itself), and the `storage` schema (storage.buckets, storage.objects,
-- storage.foldername(), the Storage API) automatically. This script fakes
-- the minimum slice of that scaffolding by hand so that
-- supabase/migrations/000{1,2,3,4}_*.sql — written to run unmodified against
-- a real Supabase project — can also be exercised against a bare
-- postgis/postgis Postgres container for local verification.
--
-- Do NOT run this against a real Supabase project: every object it creates
-- either already exists there (and this would conflict) or is a stand-in
-- that is deliberately far less capable than the real thing (auth.uid()
-- here just reads a GUC a test sets by hand; the real one reads a verified
-- JWT). See supabase/README.md and docs/KNOWN_LIMITATIONS.md for exactly
-- what this harness does and does not prove.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- roles — nologin stand-ins for the roles PostgREST/Storage/Auth assume
-- exist. The migrations GRANT to these by name; without them every GRANT
-- statement in 0002_rls.sql/0003_rpc.sql/0004_storage.sql fails outright.
-- ---------------------------------------------------------------------------

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'supabase_auth_admin') then
    create role supabase_auth_admin nologin;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- auth schema — minimal auth.users + auth.uid(). Supabase's real auth.uid()
-- reads the `sub` claim off the request's verified JWT; this stand-in reads
-- a plain session GUC that a test sets directly with set_config(), which is
-- exactly what makes this a test harness rather than a security boundary.
-- ---------------------------------------------------------------------------

create schema if not exists auth;

create table if not exists auth.users (
  id uuid primary key default gen_random_uuid(),
  email text,
  created_at timestamptz not null default now()
);

create or replace function auth.uid()
returns uuid
language sql
stable
as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

grant usage on schema auth to anon, authenticated, service_role;
grant select on auth.users to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- storage schema — minimal storage.buckets / storage.objects /
-- storage.foldername() for 0004_storage.sql's bucket row + object policies.
-- Real Supabase Storage has many more columns and an actual object-storage
-- backend behind this table; this is just enough surface for the policies'
-- USING/WITH CHECK expressions and the bucket insert to run.
-- ---------------------------------------------------------------------------

create schema if not exists storage;

create table if not exists storage.buckets (
  id text primary key,
  name text not null,
  public boolean not null default false,
  file_size_limit bigint,
  allowed_mime_types text[],
  created_at timestamptz not null default now()
);

create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets (id),
  name text,
  owner uuid,
  created_at timestamptz not null default now()
);

-- Real implementation: supabase/storage-api's storage.foldername — splits
-- the object path on '/' and returns every segment but the last (the file
-- name itself) as a text[].
create or replace function storage.foldername(name text)
returns text[]
language plpgsql
immutable
as $$
declare
  _parts text[];
begin
  select string_to_array(name, '/') into _parts;
  return _parts[1:array_length(_parts, 1) - 1];
end;
$$;

-- Matches the real platform: RLS is enabled on storage.objects and
-- INSERT/SELECT/DELETE privileges are granted to anon/authenticated before
-- any project-specific policy is added (0004_storage.sql's own header notes
-- this is normally infrastructure, not project schema).
grant usage on schema storage to anon, authenticated, service_role;
grant select, insert, update, delete on storage.buckets to anon, authenticated, service_role;
grant select, insert, update, delete on storage.objects to anon, authenticated, service_role;
