-- 地方記憶地圖 (place_echo) — RPCs
--
-- Error convention: every RAISE EXCEPTION message below is written as
-- 'CODE: 訊息' where CODE is the upper-snake form of a
-- lib/core/backend.dart BackendErrorCode member (e.g. 'NOT_AUTHORIZED',
-- 'INVALID_STATE'). A future supabase_flutter Backend implementation should
-- catch the PostgrestException, split its message on the first ': ', and
-- reconstruct `BackendException(code, message)` from the two halves — see
-- docs/DEPLOYMENT.md. Table-level rejections that never reach a RAISE
-- (a blocked RLS write, a unique/foreign-key violation) surface as plain
-- Postgres errors instead; that mapping only needs to be exact for the
-- explicit RPC entry points in this file — see the caveat in
-- 0002_rls.sql's header.
--
-- Grant gotcha: Postgres grants EXECUTE on a newly created function to
-- PUBLIC by default, which — because PostgREST calls functions as `anon` or
-- `authenticated` — is an easy way to accidentally expose a privileged RPC
-- to anyone. Every function below explicitly REVOKEs that and GRANTs only
-- the role(s) actually meant to call it.

-- ---------------------------------------------------------------------------
-- shared guards — inlined per LocalBackend's exact branches/messages rather
-- than reusing 0002_rls.sql's is_admin()/is_active_profile() booleans, so
-- these RPCs raise the same 繁體中文 copy LocalBackend does. Not granted to
-- anon/authenticated: only ever called from inside another SECURITY DEFINER
-- function in this file, whose owner-context they inherit for the duration
-- of that call.
-- ---------------------------------------------------------------------------

create or replace function public._require_active_profile()
returns public.profiles
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_profile public.profiles;
begin
  if v_caller is null then
    raise exception 'NOT_AUTHENTICATED: 請先登入。';
  end if;
  select * into v_profile from public.profiles where id = v_caller;
  if v_profile.id is null or v_profile.deleted_at is not null then
    raise exception 'NOT_AUTHENTICATED: 帳號不存在。';
  end if;
  if v_profile.suspended then
    raise exception 'SUSPENDED: 此帳號已被停權：%', coalesce(v_profile.suspended_reason, '');
  end if;
  return v_profile;
end;
$$;
revoke execute on function public._require_active_profile() from public;

create or replace function public._require_admin()
returns public.profiles
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_profile public.profiles;
begin
  select * into v_profile from public.profiles where id = v_caller;
  if v_profile.id is null or v_profile.role <> 'admin' or v_profile.suspended
     or v_profile.deleted_at is not null then
    raise exception 'NOT_AUTHORIZED: 需要管理員權限。';
  end if;
  return v_profile;
end;
$$;
revoke execute on function public._require_admin() from public;

-- ---------------------------------------------------------------------------
-- map_features — MapFeature (lib/core/models.dart) as a SQL composite.
-- ---------------------------------------------------------------------------

create type public.map_feature as (
  feature_type text,
  latitude double precision,
  longitude double precision,
  count int,
  story_id uuid,
  title text,
  thumbnail_path text
);

-- Callable by guests. Zoom-aware viewport query per
-- 03_technical_architecture.md §4: validates bounds/zoom, applies the
-- caller's blocks, returns individual pins above zoom 14 while the result
-- fits under Limits.maxMapFeatures — otherwise grid clusters, widening the
-- cell until the aggregate fits (never truncates, so cluster counts stay
-- truthful — spec §04「超量時不靜默截斷」). Ported 1:1 from
-- LocalBackend.queryMapFeatures/_cluster/_cellSizeDeg.
--
-- Not STABLE: it doesn't modify any table, but recomputing the same
-- filtered set three times per call (once for the count, once for whichever
-- return branch is taken) is deliberately just three plain SELECTs rather
-- than a temp table/view, to avoid DDL-in-a-function altogether.
create or replace function public.map_features(
  p_south double precision,
  p_west double precision,
  p_north double precision,
  p_east double precision,
  p_zoom int
)
returns setof public.map_feature
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_cell double precision;
  v_total int;
  v_buckets int;
  v_guard int;
begin
  if p_zoom < 3 or p_zoom > 20 then
    raise exception 'INVALID_ZOOM: 不支援的縮放層級。';
  end if;
  if p_north <= p_south or p_north > 90 or p_south < -90 or p_east < p_west then
    raise exception 'VALIDATION: 不合法的地圖範圍。';
  end if;
  if abs(p_north - p_south) * abs(p_east - p_west) > 40.0 then
    raise exception 'BOUNDS_TOO_LARGE: 地圖範圍過大，請放大後再查詢。';
  end if;

  select count(*) into v_total
  from public.stories s
  join public.story_revisions sr on sr.id = s.current_published_revision_id
  join public.profiles a on a.id = s.author_id
  where s.lifecycle_status = 'active'
    and sr.public_location is not null
    and a.deleted_at is null
    and (v_caller is null or not exists (
      select 1 from public.user_blocks b
      where b.blocker_id = v_caller and b.blocked_id = s.author_id
    ))
    and public.st_intersects(
      sr.public_location::public.geometry,
      public.st_makeenvelope(p_west, p_south, p_east, p_north, 4326)
    );

  if p_zoom >= 14 and v_total <= 500 then
    return query
      select
        'story'::text,
        public.st_y(sr.public_location::public.geometry),
        public.st_x(sr.public_location::public.geometry),
        1,
        s.id,
        sr.title,
        (select si.storage_path from public.story_images si
         where si.revision_id = sr.id and si.processing_status = 'published'
         order by si.sort_order limit 1)
      from public.stories s
      join public.story_revisions sr on sr.id = s.current_published_revision_id
      join public.profiles a on a.id = s.author_id
      where s.lifecycle_status = 'active'
        and sr.public_location is not null
        and a.deleted_at is null
        and (v_caller is null or not exists (
          select 1 from public.user_blocks b
          where b.blocker_id = v_caller and b.blocked_id = s.author_id
        ))
        and public.st_intersects(
          sr.public_location::public.geometry,
          public.st_makeenvelope(p_west, p_south, p_east, p_north, 4326)
        );
    return;
  end if;

  -- Widen the cell until the aggregate fits the cap, same guard-of-24 as
  -- LocalBackend._cluster.
  v_cell := 360.0 / (power(2, p_zoom) * 4);
  for v_guard in 0..23 loop
    select count(*) into v_buckets from (
      select floor(public.st_y(sr.public_location::public.geometry) / v_cell) as gy,
             floor(public.st_x(sr.public_location::public.geometry) / v_cell) as gx
      from public.stories s
      join public.story_revisions sr on sr.id = s.current_published_revision_id
      join public.profiles a on a.id = s.author_id
      where s.lifecycle_status = 'active'
        and sr.public_location is not null
        and a.deleted_at is null
        and (v_caller is null or not exists (
          select 1 from public.user_blocks b
          where b.blocker_id = v_caller and b.blocked_id = s.author_id
        ))
        and public.st_intersects(
          sr.public_location::public.geometry,
          public.st_makeenvelope(p_west, p_south, p_east, p_north, 4326)
        )
      group by 1, 2
    ) g;
    exit when v_buckets <= 500 or v_total = 0;
    v_cell := v_cell * 2;
  end loop;

  return query
    with in_view as (
      select
        s.id as story_id,
        sr.id as revision_id,
        sr.title as title,
        public.st_y(sr.public_location::public.geometry) as lat,
        public.st_x(sr.public_location::public.geometry) as lng
      from public.stories s
      join public.story_revisions sr on sr.id = s.current_published_revision_id
      join public.profiles a on a.id = s.author_id
      where s.lifecycle_status = 'active'
        and sr.public_location is not null
        and a.deleted_at is null
        and (v_caller is null or not exists (
          select 1 from public.user_blocks b
          where b.blocker_id = v_caller and b.blocked_id = s.author_id
        ))
        and public.st_intersects(
          sr.public_location::public.geometry,
          public.st_makeenvelope(p_west, p_south, p_east, p_north, 4326)
        )
    ),
    grouped as (
      select
        floor(lat / v_cell) as gy,
        floor(lng / v_cell) as gx,
        count(*)::int as members,
        avg(lat) as clat,
        avg(lng) as clng,
        -- All members are identical when `members = 1`, so picking "any" one
        -- via array_agg is exactly "the" one in that case.
        (array_agg(story_id))[1] as any_story_id,
        (array_agg(revision_id))[1] as any_revision_id,
        (array_agg(title))[1] as any_title
      from in_view
      group by 1, 2
    )
    select
      case when members = 1 then 'story' else 'cluster' end,
      clat,
      clng,
      members,
      case when members = 1 then any_story_id end,
      case when members = 1 then any_title end,
      case when members = 1 then (
        select si.storage_path from public.story_images si
        where si.revision_id = any_revision_id and si.processing_status = 'published'
        order by si.sort_order limit 1
      ) end
    from grouped;
end;
$$;
revoke execute on function public.map_features(
  double precision, double precision, double precision, double precision, int
) from public;
grant execute on function public.map_features(
  double precision, double precision, double precision, double precision, int
) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- get_public_story — PublicStory (lib/core/models.dart) as a SQL composite.
-- ---------------------------------------------------------------------------

create type public.public_story as (
  story_id uuid,
  author_id uuid,
  author_name text,
  revision_id uuid,
  revision_no int,
  title text,
  body text,
  era_text text,
  location_name text,
  public_lat double precision,
  public_lng double precision,
  location_precision text,
  submitted_at timestamptz,
  image_paths text[]
);

-- Callable by guests. Published revision only, blocks applied, published
-- images only. No exact_location and no moderation_note in the return shape
-- at all (stronger than LocalBackend.getPublicStory, which hands back the
-- whole StoryRevision object and relies on the UI never rendering those two
-- fields — the brief for this RPC asks for the stricter, defence-in-depth
-- shape instead). Ported from LocalBackend.getPublicStory.
create or replace function public.get_public_story(p_story_id uuid)
returns public.public_story
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_row public.public_story;
begin
  select
    s.id, s.author_id, a.display_name, sr.id, sr.revision_no, sr.title, sr.body,
    sr.era_text, sr.location_name,
    public.st_y(sr.public_location::public.geometry),
    public.st_x(sr.public_location::public.geometry),
    sr.location_precision::text, sr.submitted_at,
    coalesce((
      select array_agg(si.storage_path order by si.sort_order)
      from public.story_images si
      where si.revision_id = sr.id and si.processing_status = 'published'
    ), array[]::text[])
  into v_row
  from public.stories s
  join public.story_revisions sr on sr.id = s.current_published_revision_id
  join public.profiles a on a.id = s.author_id
  where s.id = p_story_id
    and s.lifecycle_status = 'active'
    and a.deleted_at is null
    and (v_caller is null or not exists (
      select 1 from public.user_blocks b
      where b.blocker_id = v_caller and b.blocked_id = s.author_id
    ));

  if v_row.story_id is null then
    raise exception 'NOT_FOUND: 找不到這篇故事，或它已不再公開。';
  end if;

  return v_row;
end;
$$;
revoke execute on function public.get_public_story(uuid) from public;
grant execute on function public.get_public_story(uuid) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- blur_location — fixed-grid snapping, never random jitter (spec §03.5).
-- Ported from LocalBackend._blur/_snap: floor(v / cell) then re-centre on
-- the cell, applied independently to lat and lng with the same cell size.
-- approximate ≈ 300 m, district ≈ 2 km, in degrees — the same coarse,
-- latitude-independent approximation LocalBackend uses (documented there as
-- "~300 m" / "~2 km", not a true metric distance).
-- ---------------------------------------------------------------------------

create or replace function public.blur_location(
  p_location public.geography,
  p_precision public.location_precision
)
returns public.geography
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_lat double precision;
  v_lng double precision;
  v_cell double precision;
begin
  if p_location is null then
    return null;
  end if;
  if p_precision = 'exact' then
    return p_location;
  elsif p_precision = 'approximate' then
    v_cell := 0.003;
  else
    v_cell := 0.02;
  end if;
  v_lat := public.st_y(p_location::public.geometry);
  v_lng := public.st_x(p_location::public.geometry);
  return public.st_setsrid(
    public.st_makepoint(
      (floor(v_lng / v_cell) + 0.5) * v_cell,
      (floor(v_lat / v_cell) + 0.5) * v_cell
    ),
    4326
  )::public.geography;
end;
$$;
revoke execute on function public.blur_location(public.geography, public.location_precision) from public;
grant execute on function public.blur_location(public.geography, public.location_precision) to authenticated;

-- Recomputes story_revisions.public_location whenever exact_location or
-- location_precision changes — the trigger counterpart of
-- LocalBackend.updateDraft's `if (rev.exactLat != null...) rev.publicLat = ...`.
-- Lives here (not 0001_schema.sql) because it depends on blur_location(),
-- which the brief places in this file; a trigger created before its
-- function exists would fail Postgres's check_function_bodies validation at
-- CREATE FUNCTION time.
create or replace function public.trg_story_revisions_blur_location()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  new.public_location := public.blur_location(new.exact_location, new.location_precision);
  return new;
end;
$$;
revoke execute on function public.trg_story_revisions_blur_location() from public;

create trigger story_revisions_blur_location
  before insert or update of exact_location, location_precision on public.story_revisions
  for each row execute function public.trg_story_revisions_blur_location();

-- Carries the previous revision's published images forward into a new draft
-- as staging copies — same storage_path, new story_images row — mirroring
-- LocalBackend.createRevisionForStory's image-copy loop. Fires once per new
-- non-first revision (revision_no > 1 means
-- trg_story_revisions_before_insert in 0001_schema.sql resolved this onto an
-- existing story rather than creating a fresh one).
create or replace function public.trg_copy_forward_images()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_story public.stories;
  v_base_revision_id uuid;
begin
  select * into v_story from public.stories where id = new.story_id;
  v_base_revision_id := coalesce(
    v_story.current_published_revision_id,
    (select id from public.story_revisions
       where story_id = new.story_id and id <> new.id
       order by revision_no desc limit 1)
  );
  if v_base_revision_id is null then
    return new;
  end if;
  insert into public.story_images (
    revision_id, storage_path, sort_order, mime_type, byte_size, width, height, processing_status
  )
  select new.id, storage_path, sort_order, mime_type, byte_size, width, height, 'staging'
  from public.story_images
  where revision_id = v_base_revision_id and processing_status = 'published';
  return new;
end;
$$;
revoke execute on function public.trg_copy_forward_images() from public;

create trigger story_revisions_copy_forward_images
  after insert on public.story_revisions
  for each row when (new.revision_no > 1)
  execute function public.trg_copy_forward_images();

-- ---------------------------------------------------------------------------
-- submit_revision — draft -> pending.
-- ---------------------------------------------------------------------------

create or replace function public.submit_revision(p_revision_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.profiles := public._require_active_profile();
  v_rev public.story_revisions;
  v_story public.stories;
begin
  select * into v_rev from public.story_revisions where id = p_revision_id;
  if v_rev.id is null then
    raise exception 'NOT_FOUND: 找不到版本。';
  end if;
  if v_rev.created_by <> v_me.id then
    raise exception 'NOT_AUTHORIZED: 只能修改自己的投稿。';
  end if;
  if v_rev.moderation_status <> 'draft' then
    raise exception 'INVALID_STATE: 已送審的版本不可修改。';
  end if;

  select * into v_story from public.stories where id = v_rev.story_id;
  if v_story.lifecycle_status <> 'active' then
    raise exception 'INVALID_STATE: 此故事無法送審。';
  end if;
  if trim(v_rev.title) = '' then
    raise exception 'VALIDATION: 請填寫標題。';
  end if;
  if trim(v_rev.body) = '' then
    raise exception 'VALIDATION: 請填寫內文。';
  end if;
  if v_rev.public_location is null then
    raise exception 'VALIDATION: 請選擇故事地點。';
  end if;
  if v_story.pending_revision_id is not null and v_story.pending_revision_id <> v_rev.id then
    raise exception 'INVALID_STATE: 已有版本正在審核中。';
  end if;

  update public.story_revisions
    set moderation_status = 'pending', submitted_at = now(), moderation_note = null
    where id = v_rev.id;
  update public.stories set pending_revision_id = v_rev.id where id = v_story.id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_me.id, 'submit', 'revision', v_rev.id, '');
end;
$$;
revoke execute on function public.submit_revision(uuid) from public;
grant execute on function public.submit_revision(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- approve_revision — atomic publish swap (spec §03.2 發布語意).
-- ---------------------------------------------------------------------------

create or replace function public.approve_revision(p_revision_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.profiles := public._require_admin();
  v_rev public.story_revisions;
begin
  select * into v_rev from public.story_revisions where id = p_revision_id;
  if v_rev.id is null then
    raise exception 'NOT_FOUND: 找不到版本。';
  end if;
  if v_rev.moderation_status <> 'pending' then
    raise exception 'INVALID_STATE: 此版本目前不可核准。';
  end if;

  -- Status flip, published pointer, image publication and audit row all
  -- commit together in this one transaction — a half-applied approval must
  -- never leave the old public version dangling. Note approve_revision, like
  -- LocalBackend.approveRevision, does NOT require a non-empty reason
  -- (unlike reject_revision below) — that asymmetry is intentional, ported
  -- as-is.
  update public.story_revisions
    set moderation_status = 'approved', moderation_note = p_reason
    where id = v_rev.id;
  update public.stories
    set current_published_revision_id = v_rev.id, pending_revision_id = null
    where id = v_rev.story_id;
  update public.story_images set processing_status = 'published' where revision_id = v_rev.id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_admin.id, 'approve', 'revision', v_rev.id, p_reason);
end;
$$;
revoke execute on function public.approve_revision(uuid, text) from public;
grant execute on function public.approve_revision(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- reject_revision — leaves current_published_revision_id untouched.
-- ---------------------------------------------------------------------------

create or replace function public.reject_revision(p_revision_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.profiles := public._require_admin();
  v_rev public.story_revisions;
begin
  if trim(p_reason) = '' then
    raise exception 'VALIDATION: 拒絕時必須填寫理由。';
  end if;
  select * into v_rev from public.story_revisions where id = p_revision_id;
  if v_rev.id is null then
    raise exception 'NOT_FOUND: 找不到版本。';
  end if;
  if v_rev.moderation_status <> 'pending' then
    raise exception 'INVALID_STATE: 此版本目前不可拒絕。';
  end if;

  update public.story_revisions
    set moderation_status = 'rejected', moderation_note = p_reason
    where id = v_rev.id;
  -- current_published_revision_id is deliberately not touched: rejecting a
  -- new revision leaves the live version exactly as it was.
  update public.stories set pending_revision_id = null where id = v_rev.story_id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_admin.id, 'reject', 'revision', v_rev.id, p_reason);
end;
$$;
revoke execute on function public.reject_revision(uuid, text) from public;
grant execute on function public.reject_revision(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- suspend_story / restore_story / soft_delete_story
-- ---------------------------------------------------------------------------

create or replace function public.suspend_story(p_story_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.profiles := public._require_admin();
  v_story public.stories;
begin
  if trim(p_reason) = '' then
    raise exception 'VALIDATION: 下架時必須填寫理由。';
  end if;
  select * into v_story from public.stories where id = p_story_id;
  if v_story.id is null or v_story.lifecycle_status = 'deleted' then
    raise exception 'NOT_FOUND: 找不到故事。';
  end if;
  update public.stories set lifecycle_status = 'suspended', suspended_reason = p_reason
    where id = v_story.id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_admin.id, 'suspend_story', 'story', v_story.id, p_reason);
end;
$$;
revoke execute on function public.suspend_story(uuid, text) from public;
grant execute on function public.suspend_story(uuid, text) to authenticated;

-- No reason-emptiness check and no NOT_FOUND branch for a missing story —
-- ported as-is from LocalBackend.restoreStory, whose single guard
-- (`story == null || story.lifecycleStatus != suspended`) treats "doesn't
-- exist" and "not currently suspended" as the same invalid_state.
create or replace function public.restore_story(p_story_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.profiles := public._require_admin();
  v_story public.stories;
begin
  select * into v_story from public.stories where id = p_story_id;
  if v_story.id is null or v_story.lifecycle_status <> 'suspended' then
    raise exception 'INVALID_STATE: 此故事無法恢復。';
  end if;
  update public.stories set lifecycle_status = 'active', suspended_reason = null
    where id = v_story.id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_admin.id, 'restore_story', 'story', v_story.id, p_reason);
end;
$$;
revoke execute on function public.restore_story(uuid, text) from public;
grant execute on function public.restore_story(uuid, text) to authenticated;

create or replace function public.soft_delete_story(p_story_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.profiles := public._require_admin();
  v_story public.stories;
begin
  if trim(p_reason) = '' then
    raise exception 'VALIDATION: 刪除時必須填寫理由。';
  end if;
  select * into v_story from public.stories where id = p_story_id;
  if v_story.id is null then
    raise exception 'NOT_FOUND: 找不到故事。';
  end if;
  -- current_published_revision_id is deliberately left as-is (matches
  -- LocalBackend.softDeleteStory) — lifecycle_status='deleted' alone is
  -- what makes isPubliclyVisible / map_features / get_public_story stop
  -- surfacing it.
  update public.stories
    set lifecycle_status = 'deleted', deleted_at = now(), pending_revision_id = null
    where id = v_story.id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_admin.id, 'soft_delete_story', 'story', v_story.id, p_reason);
end;
$$;
revoke execute on function public.soft_delete_story(uuid, text) from public;
grant execute on function public.soft_delete_story(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- suspend_user / restore_user
-- ---------------------------------------------------------------------------

create or replace function public.suspend_user(p_user_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.profiles := public._require_admin();
  v_target public.profiles;
begin
  if trim(p_reason) = '' then
    raise exception 'VALIDATION: 停權時必須填寫理由。';
  end if;
  select * into v_target from public.profiles where id = p_user_id;
  if v_target.id is null then
    raise exception 'NOT_FOUND: 找不到使用者。';
  end if;
  if v_target.id = v_admin.id then
    raise exception 'VALIDATION: 不可停權自己。';
  end if;
  update public.profiles set suspended = true, suspended_reason = p_reason where id = v_target.id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_admin.id, 'suspend_user', 'user', v_target.id, p_reason);
end;
$$;
revoke execute on function public.suspend_user(uuid, text) from public;
grant execute on function public.suspend_user(uuid, text) to authenticated;

create or replace function public.restore_user(p_user_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin public.profiles := public._require_admin();
  v_target public.profiles;
begin
  select * into v_target from public.profiles where id = p_user_id;
  if v_target.id is null then
    raise exception 'NOT_FOUND: 找不到使用者。';
  end if;
  update public.profiles set suspended = false, suspended_reason = null where id = v_target.id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_admin.id, 'restore_user', 'user', v_target.id, p_reason);
end;
$$;
revoke execute on function public.restore_user(uuid, text) from public;
grant execute on function public.restore_user(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- resolve_report / dismiss_report — share LocalBackend._closeReport's logic.
-- ---------------------------------------------------------------------------

create or replace function public._close_report(
  p_report_id uuid, p_status public.report_status, p_note text, p_action text
)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_admin public.profiles := public._require_admin();
  v_report public.content_reports;
begin
  if trim(p_note) = '' then
    raise exception 'VALIDATION: 處理檢舉時必須填寫理由。';
  end if;
  select * into v_report from public.content_reports where id = p_report_id;
  if v_report.id is null then
    raise exception 'NOT_FOUND: 找不到檢舉。';
  end if;
  if v_report.status <> 'open' then
    raise exception 'INVALID_STATE: 此檢舉已處理。';
  end if;
  update public.content_reports
    set status = p_status, handled_by = v_admin.id, handled_at = now(), resolution_note = p_note
    where id = v_report.id;
  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_admin.id, p_action, 'report', v_report.id, p_note);
end;
$$;
revoke execute on function public._close_report(uuid, public.report_status, text, text) from public;

create or replace function public.resolve_report(p_report_id uuid, p_note text)
returns void
language sql
security definer
set search_path = ''
as $$
  select public._close_report(p_report_id, 'resolved', p_note, 'resolve_report');
$$;
revoke execute on function public.resolve_report(uuid, text) from public;
grant execute on function public.resolve_report(uuid, text) to authenticated;

create or replace function public.dismiss_report(p_report_id uuid, p_note text)
returns void
language sql
security definer
set search_path = ''
as $$
  select public._close_report(p_report_id, 'dismissed', p_note, 'dismiss_report');
$$;
revoke execute on function public.dismiss_report(uuid, text) from public;
grant execute on function public.dismiss_report(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- request_account_deletion — frozen retention policy (spec §01 P0-3).
-- ---------------------------------------------------------------------------

-- Idempotent (a second call returns the existing pending/processed request
-- rather than erroring), same as LocalBackend.requestAccountDeletion.
-- Unpublished revisions are purged outright (their images cascade via
-- story_images.revision_id -> story_revisions(id) ON DELETE CASCADE,
-- 0001_schema.sql); a story that was published is suspended, not erased,
-- pending an explicit retention decision from the client; a story that was
-- never published survives as an empty, lifecycle_status='deleted' row —
-- see the place_echo.skip_story_cleanup note on
-- trg_story_revisions_after_delete in 0001_schema.sql for why that row
-- isn't swept away by the empty-story cleanup trigger here.
--
-- This RPC cannot end the caller's Supabase Auth session (there is no
-- server-side session object in Postgres to clear, unlike
-- LocalBackend's `_session = null`) — the Flutter client must call
-- `supabase.auth.signOut()` immediately after this call succeeds; see
-- docs/DEPLOYMENT.md.
create or replace function public.request_account_deletion()
returns public.account_deletion_requests
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.profiles := public._require_active_profile();
  v_req public.account_deletion_requests;
  v_story record;
  v_rev record;
begin
  select * into v_req from public.account_deletion_requests
    where user_id = v_me.id and status = 'pending' limit 1;
  if v_req.id is not null then
    return v_req;
  end if;

  insert into public.account_deletion_requests (user_id) values (v_me.id) returning * into v_req;

  perform set_config('place_echo.skip_story_cleanup', 'true', true);

  for v_story in select * from public.stories where author_id = v_me.id loop
    for v_rev in
      select * from public.story_revisions
      where story_id = v_story.id and id is distinct from v_story.current_published_revision_id
    loop
      delete from public.story_revisions where id = v_rev.id;
    end loop;

    update public.stories set pending_revision_id = null where id = v_story.id;

    if v_story.current_published_revision_id is not null then
      update public.stories
        set lifecycle_status = 'suspended', suspended_reason = '作者已申請刪除帳號'
        where id = v_story.id;
    else
      update public.stories
        set lifecycle_status = 'deleted', deleted_at = now()
        where id = v_story.id;
    end if;
  end loop;

  insert into public.moderation_actions (actor_id, action, target_type, target_id, reason)
    values (v_me.id, 'request_account_deletion', 'user', v_me.id, '');

  update public.account_deletion_requests
    set status = 'processed', processed_at = now()
    where id = v_req.id
    returning * into v_req;
  update public.profiles set deleted_at = now() where id = v_me.id;

  return v_req;
end;
$$;
revoke execute on function public.request_account_deletion() from public;
grant execute on function public.request_account_deletion() to authenticated;
