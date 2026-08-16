# Supabase backend

Postgres/PostGIS counterpart of `lib/core/backend.dart` / `lib/core/models.dart`
/ `lib/core/local_backend.dart`. The Flutter app does **not** talk to this yet —
it ships against `LocalBackend`, an on-device JSON-file implementation of the
same `Backend` interface. This directory is the migration set for the real
backend the client will eventually be pointed at; see `docs/DEPLOYMENT.md` for
what that switch involves.

There is still no live Supabase project in this environment, but these six
files have now been run end to end against a real `postgis/postgis:16-3.4`
Postgres in Docker — see `supabase/test/`:

- `supabase/test/00_prelude.sql` — a **test-harness-only** script (loudly
  marked as such in its own header) that hand-builds the slice of Supabase
  platform scaffolding these migrations assume exists: the `anon`/
  `authenticated`/`service_role`/`supabase_auth_admin` roles, a minimal
  `auth` schema (`auth.users`, `auth.uid()` reading a test-set GUC instead of
  a verified JWT), and a minimal `storage` schema (`storage.buckets`,
  `storage.objects`, `storage.foldername()`). A real Supabase project
  provides all of this itself; never run this file against one.
- `supabase/test/01_smoke.sql` — asserts the spec's headline moderation
  semantics against the loaded schema (see "What's now verified" below).
- `supabase/test/02_wall_smoke.sql` — the same, for the 記憶牆 increment in
  `0005`/`0006`: block-aware `list_wall()`, decade filtering, keyset paging,
  and the bookmark toggle.

Reproduce with:

```
docker run --rm -d --name place_echo_pg -e POSTGRES_PASSWORD=postgres \
  -p 55432:5432 postgis/postgis:16-3.4
psql -h localhost -p 55432 -U postgres -f supabase/test/00_prelude.sql
psql -h localhost -p 55432 -U postgres -f supabase/migrations/0001_schema.sql
psql -h localhost -p 55432 -U postgres -f supabase/migrations/0002_rls.sql
psql -h localhost -p 55432 -U postgres -f supabase/migrations/0003_rpc.sql
psql -h localhost -p 55432 -U postgres -f supabase/migrations/0004_storage.sql
psql -h localhost -p 55432 -U postgres -f supabase/migrations/0005_bookmarks.sql
psql -h localhost -p 55432 -U postgres -f supabase/migrations/0006_era_start_year.sql
psql -h localhost -p 55432 -U postgres -f supabase/test/01_smoke.sql
psql -h localhost -p 55432 -U postgres -f supabase/test/02_wall_smoke.sql
```

Still run these against a real project (`supabase db push`, see
`docs/DEPLOYMENT.md`) before trusting them for production — this harness is
not a substitute for the real Supabase Auth/Storage stack, see "What wasn't
verified" below.

## Migrations, in order

| file | contents |
|---|---|
| `0001_schema.sql` | extension, enums, all 9 tables, FKs, CHECK constraints for the frozen `Limits`, and the schema-integrity triggers (revision numbering, empty-draft cleanup, 5-image cap) |
| `0002_rls.sql` | RLS matrix, `is_admin()`/`is_active_profile()` helpers, policies + grants for all 9 tables |
| `0003_rpc.sql` | the `security definer` RPCs, `blur_location()`, and the two triggers that depend on it |
| `0004_storage.sql` | `story-media` bucket + `storage.objects` policies |
| `0005_bookmarks.sql` | 收藏 table + RLS + `toggle_bookmark()` (記憶牆規格 §6.1) |
| `0006_era_start_year.sql` | `story_revisions.era_start_year` + backfill, `list_wall()`, `random_story()`, `list_bookmarks()` (記憶牆規格 §6.2/§6.3) |

They must run in this order on a fresh project — later files reference
objects (`is_admin()`, tables, `blur_location()`) created by earlier ones.

## Draft lifecycle without an RPC

`createDraft`/`createRevisionForStory`/`deleteDraft` in `Backend` are **not**
RPCs here, unlike the moderation/reporting/account-deletion operations. The
brief for this schema leaves that choice open (`03_technical_architecture.md`
§3: "建立／修改草稿 | RLS table operation or RPC"), and plain RLS-governed
table operations are enough once two things are handled server-side:

- **Atomicity of "create a story + its first revision"**: PostgREST treats
  each HTTP request as its own transaction, so two client round-trips (insert
  story, then insert revision) can't be atomic the way
  `LocalBackend.createDraft` is. Instead, the client does a single
  `insert into story_revisions (created_by, story_id) values (auth.uid(), null)`
  (or a non-null `story_id` to add a revision to an *existing* story) and
  `story_revisions_before_insert` (0001) fills in everything else — creating
  the parent `stories` row when `story_id` is null, validating ownership/state
  when it isn't, copying the base revision's text/location fields forward,
  and assigning `revision_no`. One statement, one transaction, same
  atomicity guarantee LocalBackend gets from being in-process.
- **Idempotent re-entry into an existing draft**: `LocalBackend.createRevisionForStory`
  returns the existing draft revision if the caller already has one for that
  story, rather than creating a duplicate. A `BEFORE INSERT` trigger can't
  swap in a different row to return to the caller, so
  `story_revisions_before_insert` suppresses the insert (`RETURN NULL`)
  instead — the request succeeds with zero rows returned. **A Backend
  implementation calling this must treat an empty response from that insert
  as "you already have a draft" and follow up with
  `select * from story_revisions where story_id = :id and moderation_status = 'draft'`**
  to get it, rather than treating the empty response as an error.

`updateDraft`, `deleteDraft`, `addImage`, `removeImage` are single-row
operations against one table each — inherently atomic as a single statement,
no RPC needed. `deleteDraft`'s "drop the story if that was its last revision"
step is `story_revisions_after_delete_cleanup` (0001), an `AFTER DELETE`
trigger, not client-driven cleanup.

## Error messages vs. LocalBackend

RPC entry points (`0003_rpc.sql`) raise `'CODE: 訊息'` — see the header
comment there for the exact convention a `supabase_flutter`-backed `Backend`
should parse. Operations enforced purely by RLS/CHECK/UNIQUE (draft CRUD,
`reportStory`, `blockUser`, …) surface as plain Postgres errors (42501 RLS
denial, 23505 unique violation, 23503 FK violation, 23514 check violation)
instead of a tailored `BackendException` — that mapping is a client-side
responsibility, not something this SQL can do on its own. See
`docs/DEPLOYMENT.md`.

## What's now verified

All six migrations load clean, in order, on a fresh `postgis/postgis:16-3.4`
container (behind `supabase/test/00_prelude.sql`'s stand-in scaffolding), and
`supabase/test/01_smoke.sql` passes against that loaded schema, asserting:

- `submit_revision` → `approve_revision` moves
  `stories.current_published_revision_id` onto the approved revision, flips
  its `moderation_status`, and writes one `moderation_actions` row
  (actor/action/target/reason).
- A second revision on that story, submitted then **rejected**, leaves
  `current_published_revision_id` on the *first* (approved) revision
  untouched — the spec's headline "a rejected edit must leave the live
  version standing" — and rejection writes its own `moderation_actions` row.
- `map_features` returns the published story for a sane viewport+zoom, and
  raises `INVALID_ZOOM`/`BOUNDS_TOO_LARGE` for an out-of-range zoom and an
  over-large bbox respectively.
- `blur_location` is stable: the same input point produces the identical
  output point across two calls.

`supabase/test/02_wall_smoke.sql` covers the 記憶牆 increment on the same
loaded schema:

- `list_wall` hides a blocked author's stories from the blocker, server-side
  (記憶牆規格 §5.2) — the same predicate `map_features` uses.
- `decade` filtering keeps only `era_start_year` in `[decade, decade+10)`, and
  a story with no parseable 年代 appears under 全部年代 only.
- Keyset paging honours `limit`, and the page after a cursor neither repeats
  nor skips a row; a malformed cursor and `limit < 1` both raise
  `VALIDATION`.
- `toggle_bookmark` toggles, refuses a story the caller cannot read
  (`NOT_FOUND`), and a suspended story stays in `bookmarks` while dropping out
  of `list_bookmarks`. `random_story` returns NULL — not an error — for an
  empty decade.

Two real defects surfaced running this for the first time and were fixed in
the migration files (not just the test harness):

- **`handle_new_user()` (0001_schema.sql)**: `case when ... then 'admin' else
  'user' end` assigned into the `public.profiles.role` enum column failed
  with `column "role" is of type public.user_role but expression is of type
  text` — a `CASE` whose branches are both untyped string literals resolves
  to `text`, and Postgres does not implicitly cast a `text`-typed expression
  (as opposed to a bare untyped literal) to an enum on assignment. Fixed by
  casting the `CASE` result explicitly: `... end::public.user_role`.
- **`story_revisions_insert` policy (0002_rls.sql)**: inserting a *brand-new*
  story's first revision (`story_id = null`) failed RLS with `new row
  violates row-level security policy for table "story_revisions"`, even
  though the caller unambiguously owned the story the `BEFORE INSERT`
  trigger (`trg_story_revisions_before_insert`, 0001_schema.sql) had just
  created for them in the same statement. Root cause: the policy's `exists
  (select 1 from public.stories s where s.id = story_id and s.author_id =
  auth.uid())` ran against the snapshot taken at the *start* of the INSERT
  statement — before the nested `insert into public.stories` the trigger
  performs — so it never saw the just-created row. Fixed by moving the check
  into a new `public.is_story_owner(uuid)` helper function that is
  deliberately `language plpgsql`, **not** `stable`: a `stable`-marked (or
  inline) check is eligible for evaluation against that same stale snapshot,
  while a plain volatile PL/pgSQL function gets a fresh snapshot per
  statement it executes and so sees the trigger's own prior write within the
  same transaction. This is a general Postgres RLS + same-statement-trigger
  gotcha, not specific to this schema — worth remembering if another policy
  here ever needs to see a row a `BEFORE INSERT` trigger just created.

## What still isn't verified

- **No real Supabase Auth or Storage integration.** `supabase/test/00_prelude.sql`
  fakes `auth.users`/`auth.uid()`/`storage.buckets`/`storage.objects` by
  hand for this test only; `auth.uid()` there reads a GUC a test sets
  directly, not a verified JWT, and there is no real Storage API behind
  `storage.objects`. None of that stands in for a real Supabase project.
- **The RLS policy matrix under actual JWT-carried roles.** The smoke test
  simulates `auth.uid()`/role switching well enough to exercise
  `story_revisions_insert` and friends, but it does not attempt the full
  matrix in `0002_rls.sql`'s header comment (every table × role × operation
  combination, including the negative cases — e.g. that a suspended user or
  a non-admin really is denied) against real PostgREST-issued JWTs.
- **Query plans and index behaviour at scale.** `EXPLAIN (ANALYZE, BUFFERS)`
  against the GiST index on `story_revisions.public_location`
  (`03_technical_architecture.md` §4) hasn't been run against representative
  data volume — the smoke test's dataset is a handful of rows.
- **Storage bucket policies against real uploaded objects.** `0004_storage.sql`'s
  policies were loaded and their SQL is syntactically valid, but no actual
  file upload/download was exercised against them (the harness's
  `storage.objects` stand-in has no real object-storage backend).
- The `place_echo.skip_story_cleanup` GUC technique
  (`trg_story_revisions_after_delete`, 0001) loads fine but is not exercised
  by the smoke test (`request_account_deletion` is not called there) —
  verify it explicitly before relying on it.
