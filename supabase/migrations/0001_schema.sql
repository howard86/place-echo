-- 地方記憶地圖 (place_echo) — core schema
--
-- This is the Postgres/PostGIS counterpart of the domain model in
-- lib/core/models.dart, lib/core/backend.dart (see `Limits`) and the running
-- behaviour of lib/core/local_backend.dart. Table/column names are the
-- snake_case form of the Dart fields; where this file adds a column the Dart
-- in-memory model doesn't have (created_at bookkeeping on a couple of
-- tables), that is called out inline — it is additive, it does not change
-- any validated business field.
--
-- Order matters: enums, then profiles (references auth.users), then
-- stories/story_revisions (mutually referential, so story_revisions is
-- created first and the two forward-pointer FKs on stories are added with
-- ALTER TABLE once story_revisions exists), then the remaining tables.

-- Installed into `public` deliberately (not the `extensions` schema Supabase
-- projects sometimes use by convention): 0003_rpc.sql's functions are
-- `set search_path = ''` per the delivery brief, so every PostGIS call in
-- them is schema-qualified as `public.st_*` — that only resolves
-- unambiguously if this is where PostGIS actually lives.
create extension if not exists postgis with schema public;

-- ---------------------------------------------------------------------------
-- enums — mirror lib/core/models.dart exactly (lower_snake enum member
-- names, since Dart's `.name` serializes enums as their lowercase member
-- name and a Postgres-backed Backend must round-trip through the same
-- strings).
-- ---------------------------------------------------------------------------

create type public.user_role as enum ('user', 'admin');
create type public.lifecycle_status as enum ('active', 'suspended', 'deleted');
create type public.moderation_status as enum ('draft', 'pending', 'approved', 'rejected');
create type public.location_precision as enum ('exact', 'approximate', 'district');
create type public.image_status as enum ('staging', 'published');
create type public.report_reason as enum ('spam', 'copyright', 'privacy', 'inappropriate', 'other');
create type public.report_status as enum ('open', 'resolved', 'dismissed');
create type public.deletion_status as enum ('pending', 'processed');

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text not null unique,
  display_name text not null,
  role public.user_role not null default 'user',
  suspended boolean not null default false,
  suspended_reason text,
  deleted_at timestamptz,
  -- Bookkeeping only; Dart's in-memory Profile has no created_at because it
  -- never needed one. Sensible default for a real table per delivery brief.
  created_at timestamptz not null default now(),
  constraint profiles_display_name_length check (char_length(display_name) between 1 and 40)
);

comment on table public.profiles is
  '1:1 with auth.users. role/suspended/deleted_at are backend-managed only — '
  'see 0002_rls.sql column grants; a user may never set these on themselves.';

-- Populates profiles when Supabase Auth creates an auth.users row (Email OTP
-- sign-in / sign-up are the same event in Supabase Auth). Mirrors
-- LocalBackend.verifyOtp's lazy profile creation: display name defaults to
-- the local part of the email, and the seeded demo admin address gets the
-- admin role — everyone else starts as 'user'.
--
-- security definer + owned by the migration role so it can insert into
-- public.profiles regardless of which role's session triggered the
-- auth.users insert; RLS on profiles (0002) never gets a chance to block it
-- because table owners bypass their own table's RLS by default.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, email, display_name, role)
  values (
    new.id,
    lower(new.email),
    left(split_part(lower(new.email), '@', 1), 40),
    case when lower(new.email) = 'admin@example.com' then 'admin' else 'user' end::public.user_role
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- stories / story_revisions
--
-- story_revisions.story_id must reference an existing stories row, and
-- stories.current_published_revision_id / pending_revision_id must reference
-- an existing story_revisions row — a genuine mutual dependency. stories is
-- created first with the two pointer columns unconstrained, story_revisions
-- is created referencing stories, then the two FKs are added back onto
-- stories with ALTER TABLE.
-- ---------------------------------------------------------------------------

create table public.stories (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles (id) on delete cascade,
  lifecycle_status public.lifecycle_status not null default 'active',
  -- FKs added below, once story_revisions exists.
  current_published_revision_id uuid,
  pending_revision_id uuid,
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  suspended_reason text
);

create table public.story_revisions (
  id uuid primary key default gen_random_uuid(),
  story_id uuid not null references public.stories (id) on delete cascade,
  revision_no int not null,
  created_by uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  title text not null default '',
  body text not null default '',
  era_text text not null default '',
  location_name text not null default '',
  exact_location geography(Point, 4326),
  public_location geography(Point, 4326),
  location_precision public.location_precision not null default 'approximate',
  moderation_status public.moderation_status not null default 'draft',
  moderation_note text,
  submitted_at timestamptz,
  constraint story_revisions_story_revno_key unique (story_id, revision_no),
  -- Limits.titleMaxLength / bodyMaxLength / eraMaxLength / locationNameMaxLength.
  -- Deliberately not "not empty" here: a draft may be blank until submission —
  -- that rule is enforced by submit_revision() in 0003_rpc.sql, same as
  -- LocalBackend.submitRevision.
  constraint story_revisions_title_length check (char_length(title) <= 80),
  constraint story_revisions_body_length check (char_length(body) <= 4000),
  constraint story_revisions_era_length check (char_length(era_text) <= 40),
  constraint story_revisions_location_name_length check (char_length(location_name) <= 80)
);

alter table public.stories
  add constraint stories_current_published_revision_fk
    foreign key (current_published_revision_id) references public.story_revisions (id),
  add constraint stories_pending_revision_fk
    foreign key (pending_revision_id) references public.story_revisions (id);

comment on column public.story_revisions.exact_location is
  'Author-supplied true location. Never leave this table directly — no RPC '
  'or view in this schema returns it (spec §03.5 位置隱私).';
comment on column public.story_revisions.public_location is
  'Fixed-grid blur of exact_location, recomputed by the '
  'story_revisions_blur_location trigger in 0003_rpc.sql whenever '
  'exact_location or location_precision changes. Never randomised — a '
  'stable value is what keeps clusters from flickering (spec §03.5).';

-- Assigns story_id (creating the parent story row when the caller is
-- starting a brand-new story) and revision_no, and — when adding a further
-- revision to an existing story — copies the text/location fields of the
-- currently-published revision forward as the new draft's starting point.
-- This is the trigger-based counterpart of
-- LocalBackend.createDraft/createRevisionForStory: because PostgREST treats
-- each request as its own transaction, doing this as a single
-- `insert into story_revisions (...)` statement (rather than two client
-- round-trips: insert story, then insert revision) is what keeps story
-- creation atomic. See supabase/README.md "Draft lifecycle without an RPC".
create or replace function public.trg_story_revisions_before_insert()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_story public.stories%rowtype;
  v_base public.story_revisions%rowtype;
begin
  if new.created_by is distinct from v_caller then
    raise exception 'NOT_AUTHORIZED: 只能以自己的身分建立投稿。';
  end if;

  if new.story_id is null then
    -- Brand-new story: LocalBackend.createDraft creates the story and its
    -- revision 1 together.
    insert into public.stories (author_id) values (v_caller) returning * into v_story;
    new.story_id := v_story.id;
  else
    select * into v_story from public.stories where id = new.story_id;
    -- A story that doesn't exist and a story that isn't the caller's look
    -- identical here, same as LocalBackend's `story == null || story.authorId != me.id`.
    if v_story.id is null or v_story.author_id <> v_caller then
      raise exception 'NOT_AUTHORIZED: 只能修改自己的故事。';
    end if;
    if v_story.lifecycle_status <> 'active' then
      raise exception 'INVALID_STATE: 已下架或已刪除的故事無法修改。';
    end if;
    if v_story.pending_revision_id is not null then
      raise exception 'INVALID_STATE: 已有版本正在審核中。';
    end if;
    if exists (
      select 1 from public.story_revisions
      where story_id = new.story_id and moderation_status = 'draft'
    ) then
      -- LocalBackend.createRevisionForStory is idempotent: re-entering an
      -- in-progress draft returns the existing one instead of creating a
      -- duplicate. A BEFORE trigger can't swap in a different row to
      -- return, so it suppresses the insert; the caller (PostgREST request
      -- returns 0 rows) falls back to selecting its own existing draft
      -- revision for this story — see supabase/README.md.
      return null;
    end if;

    select * into v_base from public.story_revisions
      where id = coalesce(
        v_story.current_published_revision_id,
        (select id from public.story_revisions
           where story_id = new.story_id order by revision_no desc limit 1)
      );
    new.title := v_base.title;
    new.body := v_base.body;
    new.era_text := v_base.era_text;
    new.location_name := v_base.location_name;
    new.exact_location := v_base.exact_location;
    new.location_precision := v_base.location_precision;
  end if;

  new.revision_no := coalesce(
    (select max(revision_no) from public.story_revisions where story_id = new.story_id), 0
  ) + 1;
  new.moderation_status := 'draft';
  new.moderation_note := null;
  new.submitted_at := null;
  return new;
end;
$$;

create trigger story_revisions_before_insert
  before insert on public.story_revisions
  for each row execute function public.trg_story_revisions_before_insert();

-- A draft with zero revisions left never existed publicly — drop the parent
-- story row, mirroring LocalBackend.deleteDraft's cleanup. Only draft
-- revisions are ever deletable via RLS (0002_rls.sql), and a draft revision
-- is never referenced by stories.current_published_revision_id /
-- pending_revision_id, so this delete never races the two FKs on stories.
--
-- request_account_deletion() (0003_rpc.sql) also deletes every non-published
-- revision of each of the caller's stories, but for a never-published story
-- that means ALL its revisions — which would otherwise hit this same "zero
-- revisions left" condition. LocalBackend.requestAccountDeletion keeps that
-- story row (lifecycle_status set to 'deleted', not removed), so
-- request_account_deletion() sets the place_echo.skip_story_cleanup GUC for
-- the duration of its own transaction to suppress this trigger there.
create or replace function public.trg_story_revisions_after_delete()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('place_echo.skip_story_cleanup', true) = 'true' then
    return old;
  end if;
  if not exists (select 1 from public.story_revisions where story_id = old.story_id) then
    delete from public.stories where id = old.story_id;
  end if;
  return old;
end;
$$;

create trigger story_revisions_after_delete_cleanup
  after delete on public.story_revisions
  for each row execute function public.trg_story_revisions_after_delete();

-- ---------------------------------------------------------------------------
-- story_images
-- ---------------------------------------------------------------------------

create table public.story_images (
  id uuid primary key default gen_random_uuid(),
  revision_id uuid not null references public.story_revisions (id) on delete cascade,
  -- {user_id}/{story_id}/{revision_id}/{image_id}.jpg in the story-media
  -- bucket (0004_storage.sql). Deliberately NOT unique: when a new revision
  -- is opened on a published story, story_revisions_copy_forward_images
  -- (0003_rpc.sql) inserts a new story_images row that reuses the previous
  -- revision's storage_path unchanged — the physical object isn't
  -- re-uploaded, only referenced again — exactly like
  -- LocalBackend.createRevisionForStory's image copy.
  storage_path text not null,
  sort_order int not null default 0,
  -- LocalBackend.addImage always persists 'image/jpeg' regardless of the
  -- picked source format — the client re-encodes to JPEG before upload
  -- (spec §03.6步驟 2). PNG/HEIC/HEIF are accepted *source* formats but never
  -- reach this table.
  mime_type text not null default 'image/jpeg' check (mime_type = 'image/jpeg'),
  -- Limits.maxImageBytes / maxImageLongEdge.
  byte_size int not null check (byte_size > 0 and byte_size <= 3 * 1024 * 1024),
  width int not null check (width > 0),
  height int not null check (height > 0 and greatest(width, height) <= 2048),
  processing_status public.image_status not null default 'staging',
  created_at timestamptz not null default now(),
  constraint story_images_revision_sort_order_key unique (revision_id, sort_order)
);

-- Limits.maxImagesPerRevision = 5. A CHECK constraint can only see the row
-- being written, not its siblings, so a cross-row cardinality cap needs
-- either a trigger or a deferred constraint trigger; a plain BEFORE INSERT
-- trigger is enough here since each image is its own INSERT (one per photo,
-- same as LocalBackend.addImage) rather than a bulk multi-row statement that
-- would need end-of-transaction deferral.
create or replace function public.trg_story_images_check_limit()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (select count(*) from public.story_images where revision_id = new.revision_id) >= 5 then
    raise exception 'TOO_MANY_IMAGES: 每個版本最多 5 張圖片。';
  end if;
  return new;
end;
$$;

create trigger story_images_before_insert_limit
  before insert on public.story_images
  for each row execute function public.trg_story_images_check_limit();

-- ---------------------------------------------------------------------------
-- content_reports
-- ---------------------------------------------------------------------------

create table public.content_reports (
  id uuid primary key default gen_random_uuid(),
  story_id uuid not null references public.stories (id) on delete cascade,
  reporter_id uuid not null references public.profiles (id) on delete cascade,
  reason public.report_reason not null,
  detail text not null default '',
  status public.report_status not null default 'open',
  handled_by uuid references public.profiles (id),
  handled_at timestamptz,
  resolution_note text,
  created_at timestamptz not null default now()
);

-- LocalBackend.reportStory rejects a second open report by the same
-- reporter on the same story ('你已檢舉過這篇故事。'). Enforced here as a
-- partial unique index rather than application logic — a duplicate insert
-- fails with 23505, which a client-side Backend implementation should map to
-- BackendErrorCode.invalidState (see docs/DEPLOYMENT.md).
create unique index content_reports_one_open_per_reporter
  on public.content_reports (story_id, reporter_id)
  where status = 'open';

create index content_reports_status_idx on public.content_reports (status);

-- ---------------------------------------------------------------------------
-- user_blocks — no dedicated Dart class; LocalBackend keeps this as a
-- Set<String> of "blockerId|blockedId". Same relation, real columns.
-- ---------------------------------------------------------------------------

create table public.user_blocks (
  blocker_id uuid not null references public.profiles (id) on delete cascade,
  blocked_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  constraint user_blocks_not_self check (blocker_id <> blocked_id)
);

-- ---------------------------------------------------------------------------
-- moderation_actions — append-only audit trail. Insert only ever happens
-- from the security definer RPCs in 0003_rpc.sql (see 0002_rls.sql: no
-- INSERT policy is granted to anon/authenticated on this table).
-- ---------------------------------------------------------------------------

create table public.moderation_actions (
  id uuid primary key default gen_random_uuid(),
  -- RESTRICT (not CASCADE): losing the identity of who performed a
  -- moderation action on someone else's content is worse than blocking a
  -- hard delete of that actor's auth.users row. In this app's own flows a
  -- profile is only ever soft-deleted (deleted_at), so this path isn't
  -- normally exercised — see docs/KNOWN_LIMITATIONS.md.
  actor_id uuid not null references public.profiles (id) on delete restrict,
  action text not null,
  target_type text not null check (target_type in ('story', 'revision', 'report', 'user')),
  target_id uuid not null,
  reason text not null default '',
  created_at timestamptz not null default now()
);

create index moderation_actions_target_idx on public.moderation_actions (target_type, target_id);

-- ---------------------------------------------------------------------------
-- account_deletion_requests
-- ---------------------------------------------------------------------------

create table public.account_deletion_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  status public.deletion_status not null default 'pending',
  requested_at timestamptz not null default now(),
  processed_at timestamptz
);

create index account_deletion_requests_user_idx on public.account_deletion_requests (user_id);

-- ---------------------------------------------------------------------------
-- user_consents — listed in 03_technical_architecture.md §2 as a core table
-- for a future terms-of-service consent screen, but no Dart model, backend
-- method or UI currently reads or writes it (see docs/KNOWN_LIMITATIONS.md).
-- Included for forward schema compatibility only; kept intentionally
-- minimal since nothing exercises it yet.
-- ---------------------------------------------------------------------------

create table public.user_consents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  consent_type text not null,
  version text not null,
  accepted_at timestamptz not null default now()
);

create index user_consents_user_idx on public.user_consents (user_id);

-- ---------------------------------------------------------------------------
-- indexes for the map / authoring / moderation query paths
-- ---------------------------------------------------------------------------

-- Required by 03_technical_architecture.md §4: viewport queries in
-- map_features() (0003_rpc.sql) must be able to use a spatial index.
create index story_revisions_public_location_gix
  on public.story_revisions using gist (public_location);

create index stories_author_idx on public.stories (author_id);
create index story_revisions_story_idx on public.story_revisions (story_id);
create index story_revisions_moderation_status_idx on public.story_revisions (moderation_status);
create index story_images_revision_idx on public.story_images (revision_id);
