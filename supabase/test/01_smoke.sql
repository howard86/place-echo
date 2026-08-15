-- ============================================================================
-- TEST HARNESS ONLY — smoke test for the migrations in supabase/migrations/,
-- run against supabase/test/00_prelude.sql's fake Supabase scaffolding. Not
-- part of the deployment; see that file's header before running this
-- anywhere but a throwaway local Postgres.
--
-- Exercises the spec's headline semantics end to end:
--   - approve moves the published pointer; reject does NOT move it back
--   - moderation_actions gets an audit row for every moderation action
--   - map_features returns published stories and validates its inputs
--   - blur_location is a stable (non-random) function of its input
--
-- auth.uid() (00_prelude.sql) reads the `request.jwt.claim.sub` GUC, so each
-- block below sets it with set_config(..., true) (transaction-local) to
-- "become" a given user before calling an RLS-governed statement or RPC.
-- ============================================================================

\set ON_ERROR_STOP on

do $$
declare
  v_admin_id uuid := 'a0000000-0000-4000-8000-000000000001';
  v_user_id uuid := 'a0000000-0000-4000-8000-000000000002';
  v_story_id uuid;
  v_rev1_id uuid;
  v_rev2_id uuid;
  v_published uuid;
  v_pending uuid;
  v_count int;
  v_feature record;
  v_p1 public.geography;
  v_p2 public.geography;
  v_ok boolean;
begin
  -- -------------------------------------------------------------------------
  -- 1. seed auth.users + profiles (admin + normal user)
  -- -------------------------------------------------------------------------
  insert into auth.users (id, email) values
    (v_admin_id, 'admin@example.com'),
    (v_user_id, 'alice@example.com');

  -- 00_prelude.sql's auth.users has no trigger of its own; the real
  -- on_auth_user_created trigger lives on auth.users and was created by
  -- 0001_schema.sql against THIS auth.users table, so it fires for real.
  assert (select role from public.profiles where id = v_admin_id) = 'admin',
    'seeded admin@example.com should get role=admin via handle_new_user()';
  assert (select role from public.profiles where id = v_user_id) = 'user',
    'seeded alice@example.com should get role=user via handle_new_user()';

  -- -------------------------------------------------------------------------
  -- 2. alice creates a story + first revision, submits it, admin approves
  -- -------------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  set local role authenticated;

  insert into public.story_revisions (created_by, story_id, title, body, era_text,
      location_name, exact_location, location_precision)
    values (v_user_id, null, '第一版標題', '第一版內文', '1990s', '某地',
      public.st_setsrid(public.st_makepoint(121.5, 25.05), 4326)::public.geography, 'approximate')
    returning id, story_id into v_rev1_id, v_story_id;

  assert v_rev1_id is not null, 'first revision insert should succeed for the story author';

  perform public.submit_revision(v_rev1_id);
  assert (select moderation_status from public.story_revisions where id = v_rev1_id) = 'pending',
    'submit_revision should move draft -> pending';

  reset role;
  perform set_config('request.jwt.claim.sub', v_admin_id::text, true);
  set local role authenticated;

  perform public.approve_revision(v_rev1_id, '看起來不錯');

  select current_published_revision_id into v_published from public.stories where id = v_story_id;
  assert v_published = v_rev1_id,
    format('approve_revision should set current_published_revision_id to %s, got %s', v_rev1_id, v_published);
  assert (select moderation_status from public.story_revisions where id = v_rev1_id) = 'approved',
    'approved revision should have moderation_status = approved';

  select count(*) into v_count from public.moderation_actions
    where target_type = 'revision' and target_id = v_rev1_id and action = 'approve'
      and actor_id = v_admin_id and reason = '看起來不錯';
  assert v_count = 1, 'approve should leave exactly one moderation_actions row with actor/action/target/reason';

  -- -------------------------------------------------------------------------
  -- 3. alice opens a SECOND revision, submits it, admin REJECTS it — the
  --    live published pointer must stay on revision 1 (the spec's headline
  --    "a rejected edit must leave the live version standing").
  -- -------------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  set local role authenticated;

  insert into public.story_revisions (created_by, story_id)
    values (v_user_id, v_story_id)
    returning id into v_rev2_id;
  assert v_rev2_id is not null, 'second revision insert on an existing story should succeed';
  assert (select revision_no from public.story_revisions where id = v_rev2_id) = 2,
    'second revision should be numbered 2';

  update public.story_revisions set title = '第二版標題（有問題）' where id = v_rev2_id;

  perform public.submit_revision(v_rev2_id);
  select pending_revision_id into v_pending from public.stories where id = v_story_id;
  assert v_pending = v_rev2_id, 'submit_revision should set pending_revision_id to the new revision';

  reset role;
  perform set_config('request.jwt.claim.sub', v_admin_id::text, true);
  set local role authenticated;

  perform public.reject_revision(v_rev2_id, '地點資訊有誤');

  select current_published_revision_id, pending_revision_id
    into v_published, v_pending from public.stories where id = v_story_id;
  assert v_published = v_rev1_id,
    format('reject_revision must leave current_published_revision_id on rev1 (%s), got %s', v_rev1_id, v_published);
  assert v_pending is null, 'reject_revision should clear pending_revision_id';
  assert (select moderation_status from public.story_revisions where id = v_rev2_id) = 'rejected',
    'rejected revision should have moderation_status = rejected';

  select count(*) into v_count from public.moderation_actions
    where target_type = 'revision' and target_id = v_rev2_id and action = 'reject'
      and actor_id = v_admin_id and reason = '地點資訊有誤';
  assert v_count = 1, 'reject should leave exactly one moderation_actions row with actor/action/target/reason';

  -- -------------------------------------------------------------------------
  -- 4. map_features: sane bounds+zoom returns the published story; bad zoom
  --    and an over-large bbox both raise.
  -- -------------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claim.sub', null, true);
  set local role anon;

  select count(*) into v_count
    from public.map_features(24.9, 121.3, 25.2, 121.7, 15) f
    where f.story_id = v_story_id;
  assert v_count = 1, 'map_features with a sane bbox+zoom should return the published story';

  v_ok := false;
  begin
    perform * from public.map_features(24.9, 121.3, 25.2, 121.7, 99);
  exception when others then
    v_ok := sqlerrm like 'INVALID_ZOOM%';
  end;
  assert v_ok, 'map_features with zoom=99 should raise INVALID_ZOOM';

  v_ok := false;
  begin
    perform * from public.map_features(-90, -180, 90, 180, 10);
  exception when others then
    v_ok := sqlerrm like 'BOUNDS_TOO_LARGE%';
  end;
  assert v_ok, 'map_features with an over-large bbox should raise BOUNDS_TOO_LARGE';

  reset role;

  -- -------------------------------------------------------------------------
  -- 5. blur_location is stable: same input -> identical output, twice.
  -- -------------------------------------------------------------------------
  v_p1 := public.blur_location(
    public.st_setsrid(public.st_makepoint(121.53421, 25.04128), 4326)::public.geography, 'approximate');
  v_p2 := public.blur_location(
    public.st_setsrid(public.st_makepoint(121.53421, 25.04128), 4326)::public.geography, 'approximate');
  assert v_p1 is not null, 'blur_location should return a non-null point for a non-null input';
  assert public.st_equals(v_p1::public.geometry, v_p2::public.geometry),
    'blur_location must be stable: the same input point twice should yield the identical output point';

  raise notice 'SMOKE TEST PASSED';
end;
$$;
