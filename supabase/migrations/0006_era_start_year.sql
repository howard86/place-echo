-- 地方記憶地圖 (place_echo) — 年代起始年與記憶牆讀取 (記憶牆規格 §6.2/§6.3)
--
-- era_text stays free text and stays the only thing ever displayed; this
-- column exists purely so the wall can group by decade. Parsed with the same
-- expression as parseEraStartYear() in lib/core/models.dart — the two must
-- agree on every string a user can type.
--
-- Error convention and grant discipline are 0003_rpc.sql's — see its header.

alter table public.story_revisions add column era_start_year int;
create index revisions_era_start_year on public.story_revisions (era_start_year);
-- 回填：從 era_text 取第一組四位數年份，1970 年代 → 1970
update public.story_revisions
  set era_start_year = (regexp_match(era_text, '(1[89]\d{2}|20\d{2})'))[1]::int
  where era_text ~ '(1[89]\d{2}|20\d{2})';

alter table public.story_revisions
  add constraint story_revisions_era_start_year_range
  check (era_start_year is null or era_start_year between 1800 and 2100);

-- Authors write this one themselves (the decade chip in 補完並送審 sets
-- era_text and era_start_year together), so it joins the column-restricted
-- UPDATE grant from 0002_rls.sql rather than getting an RPC. The
-- moderation columns stay off that list, unchanged.
grant update (era_start_year) on public.story_revisions to authenticated;

-- ---------------------------------------------------------------------------
-- public_story gains era_start_year — appended, so every existing consumer
-- keeps its column positions.
-- ---------------------------------------------------------------------------

alter type public.public_story add attribute era_start_year int;

-- Re-emitted from 0003_rpc.sql with era_start_year appended; nothing else
-- about it changes. `select ... into v_row` is positional, so the composite
-- and the select list have to be widened together.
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
    ), array[]::text[]),
    sr.era_start_year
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
-- list_wall — WallItem (lib/core/models.dart) as a SQL composite.
-- ---------------------------------------------------------------------------

create type public.wall_item as (
  story_id uuid,
  title text,
  location_name text,
  author_name text,
  era_text text,
  thumbnail_path text,
  era_start_year int,
  cursor text
);

-- Callable by guests. Same visibility predicate as map_features() —
-- deliberately word-for-word, because §5.2「已封鎖作者」requires the wall to
-- apply blocks server-side or the grid shows holes where a blocked author's
-- tiles were. Keyset pagination on (submitted_at, id) rather than OFFSET, so
-- a story approved mid-scroll cannot make a row repeat or vanish.
--
-- thumbnail_path is the full-size storage_path: the Postgres deployment is
-- expected to derive wall thumbnails through Supabase Storage's image
-- transform (spec §6.4 option b), which needs no extra column. LocalBackend
-- takes option (a) and stores a `_thumb.jpg` beside the original instead —
-- that is StoryImage.thumbPath, a local-store-only field.
--
-- The cursor is opaque to the client, and its text encoding is per-backend:
-- LocalBackend emits Dart's ISO-8601, this emits Postgres's timestamptz
-- literal. Neither ever parses the other's.
create or replace function public.list_wall(
  p_decade int default null,
  p_limit int default 30,
  p_cursor text default null
)
returns setof public.wall_item
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_limit int;
  v_cursor_at timestamptz;
  v_cursor_id uuid;
begin
  if p_limit is not null and p_limit < 1 then
    raise exception 'VALIDATION: 每頁筆數需大於 0。';
  end if;
  -- Hard cap shared with map_features (Limits.maxMapFeatures).
  v_limit := least(coalesce(p_limit, 30), 500);

  if p_cursor is not null then
    begin
      v_cursor_at := split_part(p_cursor, '|', 1)::timestamptz;
      v_cursor_id := split_part(p_cursor, '|', 2)::uuid;
    exception when others then
      raise exception 'VALIDATION: 不合法的分頁游標。';
    end;
  end if;

  return query
    select
      s.id,
      sr.title,
      sr.location_name,
      a.display_name,
      nullif(sr.era_text, ''),
      (select si.storage_path from public.story_images si
       where si.revision_id = sr.id and si.processing_status = 'published'
       order by si.sort_order limit 1),
      sr.era_start_year,
      coalesce(sr.submitted_at, sr.created_at)::text || '|' || s.id::text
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
      -- 年代未填 rows appear under 全部年代 only (spec §5.2).
      and (p_decade is null or (sr.era_start_year >= p_decade
                                and sr.era_start_year < p_decade + 10))
      -- Row comparison, so it matches the ORDER BY below exactly.
      and (p_cursor is null
           or (coalesce(sr.submitted_at, sr.created_at), s.id) < (v_cursor_at, v_cursor_id))
    order by coalesce(sr.submitted_at, sr.created_at) desc, s.id desc
    limit v_limit;
end;
$$;
revoke execute on function public.list_wall(int, int, text) from public;
grant execute on function public.list_wall(int, int, text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- random_story — 隨機翻閱. Returns a NULL composite (never an exception)
-- when the decade is empty, matching LocalBackend.randomStory's `null`.
-- ---------------------------------------------------------------------------

create or replace function public.random_story(p_decade int default null)
returns public.public_story
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_story_id uuid;
begin
  select s.id into v_story_id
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
    and (p_decade is null or (sr.era_start_year >= p_decade
                              and sr.era_start_year < p_decade + 10))
  order by random()
  limit 1;

  if v_story_id is null then
    return null;
  end if;
  return public.get_public_story(v_story_id);
end;
$$;
revoke execute on function public.random_story(int) from public;
grant execute on function public.random_story(int) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- list_bookmarks — the 收藏 page (spec §6.1). Defined here rather than in
-- 0005_bookmarks.sql because it returns public.public_story, which this
-- migration widens.
-- ---------------------------------------------------------------------------

-- Newest bookmark first. A suspended or soft-deleted story (or one whose
-- author the caller has since blocked) stays in the bookmarks table but is
-- omitted here — the visibility predicate is the same one every other public
-- read uses.
create or replace function public.list_bookmarks()
returns setof public.public_story
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.profiles := public._require_active_profile();
begin
  return query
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
      ), array[]::text[]),
      sr.era_start_year
    from public.bookmarks bm
    join public.stories s on s.id = bm.story_id
    join public.story_revisions sr on sr.id = s.current_published_revision_id
    join public.profiles a on a.id = s.author_id
    where bm.user_id = v_me.id
      and s.lifecycle_status = 'active'
      and a.deleted_at is null
      and not exists (
        select 1 from public.user_blocks b
        where b.blocker_id = v_me.id and b.blocked_id = s.author_id
      )
    order by bm.created_at desc;
end;
$$;
revoke execute on function public.list_bookmarks() from public;
grant execute on function public.list_bookmarks() to authenticated;
