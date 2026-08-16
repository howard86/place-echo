-- 地方記憶地圖 (place_echo) — 收藏 bookmarks (記憶牆規格 §6.1)
--
-- Bookmarks are private data: no count is ever exposed to anyone but the
-- owner, and nothing here writes a moderation_actions row (unlike every
-- admin action in 0003_rpc.sql). LocalBackend keeps the same relation as a
-- Set<String> of "userId|storyId".
--
-- Error convention and grant discipline are 0003_rpc.sql's — see its header.

-- Table DDL verbatim from the spec. Note it references auth.users rather
-- than public.profiles, unlike user_blocks; the two are the same uuid
-- (profiles.id references auth.users.id, 0001_schema.sql) and both cascade
-- on user deletion, so the distinction is cosmetic here.
create table public.bookmarks (
  user_id uuid not null references auth.users(id) on delete cascade,
  story_id uuid not null references public.stories(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, story_id)
);
alter table public.bookmarks enable row level security;
create policy bookmarks_own on public.bookmarks
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());
create index bookmarks_user_created on public.bookmarks (user_id, created_at desc);

-- listBookmarkIds() is a plain `select story_id from bookmarks` — the policy
-- above already scopes it to the caller, so it needs no RPC. Only SELECT is
-- granted directly: inserting/deleting goes through toggle_bookmark() below,
-- which is what enforces "you may only bookmark something you can actually
-- read". A permissive `for all` policy without this grant split would let a
-- client bookmark a suspended or blocked story.
grant select on public.bookmarks to authenticated;

-- Callable by signed-in users only. Toggles, and re-checks visibility on
-- every call with exactly the predicate get_public_story() uses — active
-- story, published revision, author not deleted, author not blocked by the
-- caller — so a bookmark can never be created for something the caller
-- cannot read. Ported from LocalBackend.toggleBookmark.
create or replace function public.toggle_bookmark(p_story_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.profiles := public._require_active_profile();
  v_visible boolean;
  v_removed int;
begin
  select exists (
    select 1
    from public.stories s
    join public.story_revisions sr on sr.id = s.current_published_revision_id
    join public.profiles a on a.id = s.author_id
    where s.id = p_story_id
      and s.lifecycle_status = 'active'
      and a.deleted_at is null
      and not exists (
        select 1 from public.user_blocks b
        where b.blocker_id = v_me.id and b.blocked_id = s.author_id
      )
  ) into v_visible;
  if not v_visible then
    raise exception 'NOT_FOUND: 找不到這篇故事，或它已不再公開。';
  end if;

  delete from public.bookmarks where user_id = v_me.id and story_id = p_story_id;
  get diagnostics v_removed = row_count;
  if v_removed = 0 then
    insert into public.bookmarks (user_id, story_id) values (v_me.id, p_story_id);
  end if;
end;
$$;
revoke execute on function public.toggle_bookmark(uuid) from public;
grant execute on function public.toggle_bookmark(uuid) to authenticated;

-- list_bookmarks() returns setof public.public_story, and 0006 adds an
-- attribute to that composite type — so it is defined there, after the
-- ALTER TYPE, rather than here.
