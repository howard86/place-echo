-- ============================================================================
-- TEST HARNESS ONLY — smoke test for 0005_bookmarks.sql and
-- 0006_era_start_year.sql, run against supabase/test/00_prelude.sql's fake
-- Supabase scaffolding. Not part of the deployment; see that file's header
-- before running this anywhere but a throwaway local Postgres.
--
-- Exercises the 記憶牆 increment end to end:
--   - list_wall applies the caller's blocks server-side (spec §5.2)
--   - decade filtering, and 年代未填 appearing only under 全部年代
--   - keyset paging: no row repeated, none skipped, limit honoured
--   - toggle_bookmark is a toggle, rejects a non-public story, and a
--     suspended story stays bookmarked but drops out of list_bookmarks
--
-- Run after 01_smoke.sql (or on its own, against a freshly loaded schema).
-- ============================================================================

\set ON_ERROR_STOP on

do $$
declare
  v_admin uuid := 'b0000000-0000-4000-8000-000000000001';
  v_alice uuid := 'b0000000-0000-4000-8000-000000000002';
  v_bob   uuid := 'b0000000-0000-4000-8000-000000000003';
  v_reader uuid := 'b0000000-0000-4000-8000-000000000004';
  v_rev uuid;
  v_story uuid;
  v_story_1975 uuid;
  v_story_undated uuid;
  v_story_bob uuid;
  v_cursor text;
  v_count int;
  v_ids uuid[];
begin
  -- Distinct emails from 01_smoke.sql's, so the two files can run against
  -- the same database in either order. handle_new_user() only auto-promotes
  -- admin@example.com, so this admin is promoted by hand.
  insert into auth.users (id, email) values
    (v_admin, 'wall-admin@example.com'),
    (v_alice, 'alice-wall@example.com'),
    (v_bob, 'bob-wall@example.com'),
    (v_reader, 'reader-wall@example.com');
  update public.profiles set role = 'admin' where id = v_admin;

  -- ---------------------------------------------------------------------
  -- alice publishes three stories: 1970s, 1975 and one with no 年代 at all.
  -- ---------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', v_alice::text, true);
  set local role authenticated;

  insert into public.story_revisions (created_by, story_id, title, body, era_text,
      era_start_year, location_name, exact_location, location_precision)
    values (v_alice, null, '西門紅樓的午後', '內文', '1970 年代', 1970, '西門町',
      public.st_setsrid(public.st_makepoint(121.5069, 25.0421), 4326)::public.geography,
      'approximate')
    returning id, story_id into v_rev, v_story;
  perform public.submit_revision(v_rev);
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform public.approve_revision(v_rev, '核准');

  perform set_config('request.jwt.claim.sub', v_alice::text, true);
  insert into public.story_revisions (created_by, story_id, title, body, era_text,
      era_start_year, location_name, exact_location, location_precision)
    values (v_alice, null, '龍山寺旁的市場', '內文', '1975 年', 1975, '萬華',
      public.st_setsrid(public.st_makepoint(121.4997, 25.0372), 4326)::public.geography,
      'approximate')
    returning id, story_id into v_rev, v_story_1975;
  perform public.submit_revision(v_rev);
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform public.approve_revision(v_rev, '核准');

  perform set_config('request.jwt.claim.sub', v_alice::text, true);
  insert into public.story_revisions (created_by, story_id, title, body, era_text,
      location_name, exact_location, location_precision)
    values (v_alice, null, '南機場公寓的樓梯間', '內文', '', '南機場',
      public.st_setsrid(public.st_makepoint(121.4980, 25.0323), 4326)::public.geography,
      'approximate')
    returning id, story_id into v_rev, v_story_undated;
  perform public.submit_revision(v_rev);
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform public.approve_revision(v_rev, '核准');

  -- bob publishes one, so there is something to block.
  perform set_config('request.jwt.claim.sub', v_bob::text, true);
  insert into public.story_revisions (created_by, story_id, title, body, era_text,
      era_start_year, location_name, exact_location, location_precision)
    values (v_bob, null, '大稻埕碼頭的貨船', '內文', '1960 年代', 1960, '大稻埕',
      public.st_setsrid(public.st_makepoint(121.5090, 25.0561), 4326)::public.geography,
      'approximate')
    returning id, story_id into v_rev, v_story_bob;
  perform public.submit_revision(v_rev);
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform public.approve_revision(v_rev, '核准');

  -- ---------------------------------------------------------------------
  -- 1. decade filtering
  -- ---------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', v_reader::text, true);
  set local role authenticated;

  select array_agg(story_id order by story_id) into v_ids
    from public.list_wall(1970, 500, null);
  assert v_story = any(v_ids) and v_story_1975 = any(v_ids),
    'list_wall(1970) should return both 1970s stories';
  assert not (v_story_undated = any(v_ids)),
    '年代未填 must not appear in a decade filter (spec §5.2)';
  assert not (v_story_bob = any(v_ids)),
    'a 1960s story must not appear under decade 1970';

  select count(*) into v_count from public.list_wall(null, 500, null)
    where story_id = v_story_undated;
  assert v_count = 1, '年代未填 must appear under 全部年代';

  -- ---------------------------------------------------------------------
  -- 2. blocks are applied server-side
  -- ---------------------------------------------------------------------
  insert into public.user_blocks (blocker_id, blocked_id) values (v_reader, v_bob);
  select count(*) into v_count from public.list_wall(null, 500, null)
    where story_id = v_story_bob;
  assert v_count = 0, 'list_wall must hide a blocked author (spec §5.2)';
  delete from public.user_blocks where blocker_id = v_reader and blocked_id = v_bob;

  -- ---------------------------------------------------------------------
  -- 3. keyset paging: limit honoured, no repeats, no gaps
  -- ---------------------------------------------------------------------
  select count(*) into v_count from public.list_wall(null, 2, null);
  assert v_count = 2, 'limit must be honoured';

  -- The page's last row is the oldest of the two, i.e. the smallest cursor.
  select w.cursor into v_cursor from public.list_wall(null, 2, null) w
    order by w.cursor asc limit 1;
  select array_agg(story_id) into v_ids from public.list_wall(null, 500, v_cursor);
  assert not exists (
    select 1 from public.list_wall(null, 2, null) p where p.story_id = any(v_ids)
  ), 'a cursor page must not repeat a row from the previous page';

  select count(*) into v_count from public.list_wall(null, 500, v_cursor);
  assert v_count = (select count(*) from public.list_wall(null, 500, null)) - 2,
    'paging must not skip rows';

  begin
    perform public.list_wall(null, 500, '亂寫的游標');
    assert false, 'a malformed cursor must raise VALIDATION';
  exception when others then
    assert sqlerrm like 'VALIDATION:%', 'malformed cursor raised: ' || sqlerrm;
  end;

  begin
    perform public.list_wall(null, 0, null);
    assert false, 'limit < 1 must raise VALIDATION';
  exception when others then
    assert sqlerrm like 'VALIDATION:%', 'limit 0 raised: ' || sqlerrm;
  end;

  -- ---------------------------------------------------------------------
  -- 4. bookmarks
  -- ---------------------------------------------------------------------
  perform public.toggle_bookmark(v_story);
  select count(*) into v_count from public.bookmarks where user_id = v_reader;
  assert v_count = 1, 'toggle_bookmark should add';
  perform public.toggle_bookmark(v_story);
  select count(*) into v_count from public.bookmarks where user_id = v_reader;
  assert v_count = 0, 'toggle_bookmark should remove on the second call';
  perform public.toggle_bookmark(v_story);

  select count(*) into v_count from public.list_bookmarks();
  assert v_count = 1, 'list_bookmarks should return the bookmarked story';

  -- a suspended story stays bookmarked but drops out of the list
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform public.suspend_story(v_story, '違規');
  perform set_config('request.jwt.claim.sub', v_reader::text, true);
  select count(*) into v_count from public.bookmarks where user_id = v_reader;
  assert v_count = 1, 'a suspended story stays in the bookmarks table (spec §6.1)';
  select count(*) into v_count from public.list_bookmarks();
  assert v_count = 0, 'a suspended story must drop out of list_bookmarks';

  begin
    perform public.toggle_bookmark(v_story);
    assert false, 'bookmarking a suspended story must raise NOT_FOUND';
  exception when others then
    assert sqlerrm like 'NOT_FOUND:%', 'suspended bookmark raised: ' || sqlerrm;
  end;

  -- ---------------------------------------------------------------------
  -- 5. random_story
  -- ---------------------------------------------------------------------
  assert (public.random_story(1900)).story_id is null,
    'random_story must return null (not raise) for an empty decade';
  assert (public.random_story(1970)).story_id is not null,
    'random_story should find a 1970s story';

  raise notice 'WALL SMOKE TEST PASSED';
end;
$$;
