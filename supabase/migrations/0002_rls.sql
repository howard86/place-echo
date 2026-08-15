-- 地方記憶地圖 (place_echo) — Row Level Security
--
-- RLS matrix — I=insert, S=select, U=update, D=delete, "-" = no grant at all
-- (the table-level GRANT is withheld, so even a permissive policy couldn't
-- open the door; PostgREST returns 401/403 before RLS is ever evaluated).
-- "own" = row-level predicate scoped to auth.uid(); "via RPC" = the only path
-- is a security definer function in 0003_rpc.sql, which bypasses RLS as the
-- function/table owner and performs its own role/ownership/state checks.
--
-- | table                     | anon | user (own)      | admin            |
-- |----------------------------|------|------------------|------------------|
-- | profiles                  | -    | S, U(name only)  | S (all rows)     |
-- | stories                   | -    | S,I (own)        | S (all rows)     |
-- | story_revisions           | -    | S,I,U*,D (own, draft only for I/U/D) | S (all rows) |
-- | story_images              | -    | S,I,D (own draft revision) | S (all rows) |
-- | content_reports           | -    | S,I (own)        | S (all); U via RPC |
-- | user_blocks                | -    | S,I,D (own)      | S,I,D (own)      |
-- | moderation_actions         | -    | -                | S (all); I via RPC only |
-- | account_deletion_requests  | -    | S (own); I via RPC | S (all)        |
-- | user_consents              | -    | S,I (own)        | S (all)          |
--
-- * story_revisions UPDATE is column-restricted (title/body/era_text/
--   location_name/exact_location/location_precision only) so an author can
--   never write moderation_status, submitted_at, moderation_note, story_id,
--   revision_no or created_by — see the REVOKE/GRANT pair below.
--
-- Public/guest reads (map pins, published story detail) are NOT a row of
-- this matrix: they go through map_features() / get_public_story() in
-- 0003_rpc.sql, both security definer, both callable by anon. Direct table
-- access for anon is zero everywhere, which is what "anon may read nothing
-- directly" means in practice here.
--
-- Every mutation an admin performs (approve/reject/suspend/restore/
-- soft-delete/resolve/dismiss/suspend-user/restore-user) is a security
-- definer RPC in 0003_rpc.sql, not a table grant — so a normal authenticated
-- user cannot self-grant the admin role, and there is no UPDATE policy on
-- profiles.role at all, for anyone, ever (not even admins update it via the
-- table; there is no "become admin" RPC in this schema — role is assigned
-- only by handle_new_user() in 0001_schema.sql based on the seeded admin
-- email).
--
-- Postgres note: table owners bypass their own tables' RLS by default (no
-- FORCE ROW LEVEL SECURITY is set anywhere in this schema), which is what
-- lets the security definer functions in 0003_rpc.sql — created by the same
-- migration role that owns these tables — read/write freely inside their
-- own re-checked transaction while PostgREST callers stay fully fenced in.

revoke all on all tables in schema public from anon, authenticated;

-- Gotcha: PostGIS (installed `with schema public` in 0001_schema.sql) ships
-- its own reference table, spatial_ref_sys, normally left PUBLIC-readable
-- by the extension's own install script. The blanket REVOKE above strips
-- that too. blur_location()/its trigger (0003_rpc.sql) are `security
-- invoker` and run as `authenticated` on an ordinary client
-- INSERT/UPDATE — if a geography/geometry cast or SRID-aware call in that
-- path ever needs to consult spatial_ref_sys, losing this grant would break
-- every draft save with a location, not just something exotic. Restoring it
-- explicitly costs nothing (it's reference data, not app data) and avoids
-- chasing that failure mode later.
grant select on public.spatial_ref_sys to anon, authenticated;

-- ---------------------------------------------------------------------------
-- helpers — used inside policy USING/WITH CHECK expressions, so each needs
-- its own EXECUTE grant to `authenticated` (Postgres grants EXECUTE on a new
-- function to PUBLIC by default; every function in this schema explicitly
-- revokes that and grants only the specific role(s) that need it — skipping
-- this step is a well-known way to accidentally let anon call things it
-- shouldn't).
--
-- Both read only the caller's own profiles row (id = auth.uid()), so they
-- are safe as SECURITY INVOKER: evaluating them from inside another table's
-- RLS policy does not recurse into profiles' own RLS in an unbounded way —
-- "id = auth.uid()" is exactly the row profiles_select already allows every
-- authenticated user to read.
-- ---------------------------------------------------------------------------

create or replace function public.is_admin()
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin' and p.suspended = false and p.deleted_at is null
  );
$$;
revoke execute on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;

-- Mirrors LocalBackend._requireActiveProfile: signed in, not suspended, not
-- deleted.
create or replace function public.is_active_profile()
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.suspended = false and p.deleted_at is null
  );
$$;
revoke execute on function public.is_active_profile() from public;
grant execute on function public.is_active_profile() to authenticated;

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------

alter table public.profiles enable row level security;

grant select on public.profiles to authenticated;
-- Column-restricted: an authenticated user can UPDATE their own row, but the
-- privilege system itself only ever exposes the display_name column to
-- them — role/suspended/suspended_reason/deleted_at are unreachable from a
-- client UPDATE statement no matter what the RLS predicate says, matching
-- "they can never write role/suspended/moderation state".
grant update (display_name) on public.profiles to authenticated;

create policy profiles_select on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_admin());

create policy profiles_update_own_name on public.profiles
  for update to authenticated
  using (id = auth.uid() and suspended = false and deleted_at is null)
  with check (id = auth.uid());

-- No INSERT/DELETE policy for anyone: rows are created by handle_new_user()
-- (0001_schema.sql) and never hard-deleted by the app (account deletion sets
-- deleted_at — see request_account_deletion() in 0003_rpc.sql).

-- ---------------------------------------------------------------------------
-- stories
-- ---------------------------------------------------------------------------

alter table public.stories enable row level security;

grant select, insert on public.stories to authenticated;

create policy stories_select on public.stories
  for select to authenticated
  using (author_id = auth.uid() or public.is_admin());

-- The only direct INSERT is the nested one story_revisions_before_insert
-- (0001_schema.sql) performs when a caller starts a brand-new story; this
-- check is what actually enforces "must be an active profile" for that
-- path — a rejection here rolls back the trigger's insert too, since a
-- failing statement undoes everything its triggers did.
create policy stories_insert on public.stories
  for insert to authenticated
  with check (author_id = auth.uid() and public.is_active_profile());

-- No UPDATE/DELETE policy: lifecycle_status, current_published_revision_id,
-- pending_revision_id, deleted_at and suspended_reason are only ever changed
-- by the security definer RPCs in 0003_rpc.sql (submit/approve/reject/
-- suspend/restore/soft-delete/request_account_deletion).

-- ---------------------------------------------------------------------------
-- story_revisions
-- ---------------------------------------------------------------------------

alter table public.story_revisions enable row level security;

grant select, insert, delete on public.story_revisions to authenticated;
-- See the column-grant note in the matrix above.
grant update (title, body, era_text, location_name, exact_location, location_precision)
  on public.story_revisions to authenticated;

create policy story_revisions_select on public.story_revisions
  for select to authenticated
  using (created_by = auth.uid() or public.is_admin());

-- Ownership check factored into a function (rather than an inline EXISTS,
-- like the rest of this file's policies) because it must be VOLATILE, not
-- STABLE: trg_story_revisions_before_insert (0001_schema.sql) creates the
-- parent stories row inside the SAME statement, as a BEFORE ROW trigger, for
-- a brand-new story (story_id was NULL on entry). An inline EXISTS — or a
-- STABLE function, which the planner is free to evaluate against the same
-- snapshot as the surrounding query — runs against the snapshot taken at
-- the start of the INSERT, before that nested insert happened, and so never
-- sees the just-created story; a VOLATILE function gets its own fresh
-- snapshot per PL/pgSQL statement and does.
create or replace function public.is_story_owner(p_story_id uuid)
returns boolean
language plpgsql
security invoker
set search_path = ''
as $$
begin
  return exists (
    select 1 from public.stories s where s.id = p_story_id and s.author_id = auth.uid()
  );
end;
$$;
revoke execute on function public.is_story_owner(uuid) from public;
grant execute on function public.is_story_owner(uuid) to authenticated;

create policy story_revisions_insert on public.story_revisions
  for insert to authenticated
  with check (
    created_by = auth.uid()
    and moderation_status = 'draft'
    and public.is_active_profile()
    and public.is_story_owner(story_id)
  );

-- Editable only in draft — LocalBackend.updateDraft's `rev.isEditable` gate.
-- WITH CHECK repeats moderation_status = 'draft' so even a client that
-- somehow has UPDATE on that column (it doesn't — see the GRANT above)
-- could not flip a row out of draft this way.
create policy story_revisions_update on public.story_revisions
  for update to authenticated
  using (created_by = auth.uid() and moderation_status = 'draft' and public.is_active_profile())
  with check (created_by = auth.uid() and moderation_status = 'draft');

-- deleteDraft: draft only. story_revisions_after_delete_cleanup
-- (0001_schema.sql) removes the parent story if this was its last revision.
create policy story_revisions_delete on public.story_revisions
  for delete to authenticated
  using (created_by = auth.uid() and moderation_status = 'draft');

-- ---------------------------------------------------------------------------
-- story_images
-- ---------------------------------------------------------------------------

alter table public.story_images enable row level security;

grant select, insert, delete on public.story_images to authenticated;

create policy story_images_select on public.story_images
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.story_revisions r
      where r.id = revision_id and r.created_by = auth.uid()
    )
  );

-- addImage: revision must be the caller's own draft. processing_status must
-- start 'staging' — approve_revision() (0003_rpc.sql) is the only thing that
-- ever flips it to 'published'.
create policy story_images_insert on public.story_images
  for insert to authenticated
  with check (
    processing_status = 'staging'
    and public.is_active_profile()
    and exists (
      select 1 from public.story_revisions r
      where r.id = revision_id and r.created_by = auth.uid() and r.moderation_status = 'draft'
    )
  );

-- removeImage: same ownership/draft gate. Matches LocalBackend.removeImage
-- exactly in scope, though note it — like this policy — only removes the
-- metadata row, never the underlying Storage object (see
-- docs/KNOWN_LIMITATIONS.md).
create policy story_images_delete on public.story_images
  for delete to authenticated
  using (
    exists (
      select 1 from public.story_revisions r
      where r.id = revision_id and r.created_by = auth.uid() and r.moderation_status = 'draft'
    )
  );

-- ---------------------------------------------------------------------------
-- content_reports
-- ---------------------------------------------------------------------------

alter table public.content_reports enable row level security;

grant select, insert on public.content_reports to authenticated;

create policy content_reports_select on public.content_reports
  for select to authenticated
  using (reporter_id = auth.uid() or public.is_admin());

-- reportStory: only publicly visible stories, one open report per reporter
-- (the second half is the partial unique index in 0001_schema.sql).
create policy content_reports_insert on public.content_reports
  for insert to authenticated
  with check (
    reporter_id = auth.uid()
    and public.is_active_profile()
    and exists (
      select 1 from public.stories s
      where s.id = story_id
        and s.lifecycle_status = 'active'
        and s.current_published_revision_id is not null
    )
  );

-- No UPDATE/DELETE grant: resolve_report/dismiss_report (0003_rpc.sql) only.

-- ---------------------------------------------------------------------------
-- user_blocks
-- ---------------------------------------------------------------------------

alter table public.user_blocks enable row level security;

grant select, insert, delete on public.user_blocks to authenticated;

create policy user_blocks_select on public.user_blocks
  for select to authenticated
  using (blocker_id = auth.uid());

create policy user_blocks_insert on public.user_blocks
  for insert to authenticated
  with check (blocker_id = auth.uid() and public.is_active_profile());

create policy user_blocks_delete on public.user_blocks
  for delete to authenticated
  using (blocker_id = auth.uid());

-- ---------------------------------------------------------------------------
-- moderation_actions — insert-only from security definer functions.
-- ---------------------------------------------------------------------------

alter table public.moderation_actions enable row level security;

grant select on public.moderation_actions to authenticated;

create policy moderation_actions_select on public.moderation_actions
  for select to authenticated
  using (public.is_admin());

-- Deliberately no INSERT/UPDATE/DELETE grant to anon or authenticated at
-- all: every audit row is written by the RPCs in 0003_rpc.sql as the table
-- owner, which needs no grant of its own.

-- ---------------------------------------------------------------------------
-- account_deletion_requests
-- ---------------------------------------------------------------------------

alter table public.account_deletion_requests enable row level security;

grant select on public.account_deletion_requests to authenticated;

create policy account_deletion_requests_select on public.account_deletion_requests
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- No INSERT grant: request_account_deletion() (0003_rpc.sql) only — it also
-- performs the retention cascade over the caller's stories/revisions/images,
-- which a plain table INSERT could never do atomically.

-- ---------------------------------------------------------------------------
-- user_consents — unused by the current client (see 0001_schema.sql); RLS
-- included now so the table isn't an open door if the consent screen ships
-- later without anyone revisiting this file.
-- ---------------------------------------------------------------------------

alter table public.user_consents enable row level security;

grant select, insert on public.user_consents to authenticated;

create policy user_consents_select on public.user_consents
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

create policy user_consents_insert on public.user_consents
  for insert to authenticated
  with check (user_id = auth.uid());
