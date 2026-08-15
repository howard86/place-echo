-- 地方記憶地圖 (place_echo) — Storage
--
-- Every object lives at {user_id}/{story_id}/{revision_id}/{image_id}.jpg
-- (LocalBackend.addImage's storagePath, spec §03.6 步驟 4). Policies below
-- key off storage.foldername(name), which returns the path's folder
-- segments as text[] — [1]=user_id, [2]=story_id, [3]=revision_id.
--
-- storage.objects already ships with RLS enabled and INSERT/SELECT/DELETE
-- privileges already granted to anon/authenticated by the Supabase platform
-- itself (that grant is infrastructure, not project schema, so it isn't
-- repeated here) — only the policies below actually gate access.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('story-media', 'story-media', false, 3 * 1024 * 1024, array['image/jpeg'])
on conflict (id) do nothing;

alter table storage.objects enable row level security;

-- Upload: only into your own user_id folder, and only for a story_id/
-- revision_id you actually own and that is still a draft. story_id/
-- revision_id are cast to uuid, so a malformed path 400s on the cast rather
-- than silently failing the check — acceptable, since the Flutter client
-- always constructs well-formed paths and nothing legitimate depends on a
-- graceful failure here.
--
-- This only governs *new* uploads. When createRevisionForStory's Postgres
-- counterpart (story_revisions_copy_forward_images,  0003_rpc.sql) carries
-- a previous revision's images into a new draft, it inserts new
-- story_images metadata rows that reuse an *old* revision's storage_path —
-- no new Storage object is written, so this policy is never in that path's
-- way; see the comment on story_images.storage_path in 0001_schema.sql.
create policy story_media_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'story-media'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.story_revisions r
      where r.id = ((storage.foldername(name))[3])::uuid
        and r.story_id = ((storage.foldername(name))[2])::uuid
        and r.created_by = auth.uid()
        and r.moderation_status = 'draft'
    )
  );

-- Read: the owner, an admin, or — for guests and everyone else — only once
-- the object is referenced by a *published* story_images row. This is what
-- makes "private bucket" mean "unpublished objects are private" rather than
-- "nobody but the owner can ever see a photo", which would break the public
-- map/story-detail image display for signed-in users who aren't the author.
create policy story_media_select_owner_or_admin on storage.objects
  for select to authenticated
  using (
    bucket_id = 'story-media'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.is_admin()
      or exists (
        select 1 from public.story_images si
        where si.storage_path = name and si.processing_status = 'published'
      )
    )
  );

create policy story_media_select_published on storage.objects
  for select to anon
  using (
    bucket_id = 'story-media'
    and exists (
      select 1 from public.story_images si
      where si.storage_path = name and si.processing_status = 'published'
    )
  );

-- Defensive only: LocalBackend.removeImage — and the RLS-governed
-- story_images DELETE policy it mirrors (0002_rls.sql) — remove only the
-- metadata row, never the underlying object (see docs/KNOWN_LIMITATIONS.md).
-- Nothing in this schema currently calls Storage delete, but an owner
-- deleting their own unpublished object is a reasonable thing to allow.
create policy story_media_delete_owner on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'story-media'
    and (storage.foldername(name))[1] = auth.uid()::text
  );
