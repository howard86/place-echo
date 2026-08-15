# Supabase backend

Postgres/PostGIS counterpart of `lib/core/backend.dart` / `lib/core/models.dart`
/ `lib/core/local_backend.dart`. The Flutter app does **not** talk to this yet —
it ships against `LocalBackend`, an on-device JSON-file implementation of the
same `Backend` interface. This directory is the migration set for the real
backend the client will eventually be pointed at; see `docs/DEPLOYMENT.md` for
what that switch involves.

No Postgres instance was run to produce these files — there is no live
Supabase project in this environment. They were written and re-read for
syntax/ordering by hand against `lib/core/local_backend.dart` as the source of
truth, not verified against a running database. Run them against a real
project (`supabase db push`, see `docs/DEPLOYMENT.md`) before trusting them
further, and treat the first real run as the actual test.

## Migrations, in order

| file | contents |
|---|---|
| `0001_schema.sql` | extension, enums, all 9 tables, FKs, CHECK constraints for the frozen `Limits`, and the schema-integrity triggers (revision numbering, empty-draft cleanup, 5-image cap) |
| `0002_rls.sql` | RLS matrix, `is_admin()`/`is_active_profile()` helpers, policies + grants for all 9 tables |
| `0003_rpc.sql` | the `security definer` RPCs, `blur_location()`, and the two triggers that depend on it |
| `0004_storage.sql` | `story-media` bucket + `storage.objects` policies |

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

## What wasn't verified

- No local Supabase stack was started, so no migration in this set has
  actually executed. `EXPLAIN (ANALYZE, BUFFERS)` against the GiST index on
  `story_revisions.public_location`, mentioned in
  `03_technical_architecture.md` §4, hasn't been run — do that in week 1 of
  a real build against representative data volume.
- RLS policy behaviour (`0002_rls.sql`) was reasoned through, not exercised —
  before this ships, write the integration test suite
  `04_delivery_and_acceptance.md` §3 asks for ("Supabase local-stack
  integration tests": migrations, RLS policy matrix, Storage policies,
  viewport/cluster RPC, moderation transaction, audit log, suspend
  enforcement, account deletion) against an actual `supabase start` instance.
- The `place_echo.skip_story_cleanup` GUC technique
  (`trg_story_revisions_after_delete`, 0001) is a standard pattern for
  suppressing one trigger from a specific calling transaction, but hasn't
  been run either — verify it under `supabase test db` before relying on it.
