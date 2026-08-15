# Deployment

There is nothing deployed today. `lib/main.dart` runs the app entirely
against `LocalBackend` — no Supabase project exists for it to talk to. This
document covers two separate things: how to stand up the `supabase/`
migrations against a real project, and the (currently unbuilt) work to make
the Flutter app actually use one instead of `LocalBackend`. Neither has been
exercised against a live database or a real client build — see the "what
wasn't verified" note in `supabase/README.md` and `docs/KNOWN_LIMITATIONS.md`.

## Environments

Per `03_technical_architecture.md` §9, this should end up as three separate
Supabase projects — Local, Staging/UAT, Production — each with its own
secrets, callback URLs, and Storage buckets. None exist yet. When they do:

- **Local**: `supabase start` (Supabase CLI) runs the full stack — Postgres,
  Auth, Storage, PostgREST — in Docker, against these same migrations, for
  fast iteration and the integration test suite
  `04_delivery_and_acceptance.md` §3 calls for.
- **Staging/UAT**: a real hosted Supabase project, its own `.env`, used for
  the single UAT cycle the spec's capacity baseline assumes
  (`02_mvp_scope_v0.3.md` §8).
- **Production**: a separate hosted project again. This MVP explicitly does
  not include a production cutover or go-live plan — see
  `docs/KNOWN_LIMITATIONS.md`.

Schema, RLS, functions and Storage policies are all migration files under
`supabase/migrations/` — never hand-edit a project through the Supabase
Dashboard's SQL editor or table UI as the source of truth for anything in
this list; if a change is made that way, immediately write the equivalent
migration file so the two don't drift.

## Applying the migrations

```sh
supabase login
supabase link --project-ref <project-ref>     # once per project (staging, then prod)
supabase db push                                # applies supabase/migrations/*.sql in order
```

`supabase db push` applies whichever of the four files in
`supabase/migrations/` haven't already run against that project, in filename
order — hence the `0001`/`0002`/`0003`/`0004` prefixes. Re-running it against
an already-migrated project is a no-op (Supabase CLI tracks applied
migrations); it is not a "reset and reapply" — for a genuinely fresh local
DB, use `supabase db reset` instead, which replays every migration from
scratch (only sensible against **Local**, never Staging/Production).

Before pushing to Staging or Production, sign-off should require:

1. `supabase db push --dry-run` (or the equivalent linting step) reviewed by
   someone other than the author.
2. The integration test suite in `supabase/README.md` "What wasn't verified"
   passing against `supabase start` first.
3. A fresh backup point for that project, per whatever backup arrangement
   ends up covering it — none is contracted today; see
   `docs/KNOWN_LIMITATIONS.md`.

## Auth configuration (not covered by SQL migrations)

Email OTP is the frozen sign-in method (`BRIEF.md`). Two things live outside
`supabase/migrations/` and must be set per-project in the Supabase
Dashboard (Authentication settings), not in this repo:

- **SMTP provider**, so OTP codes are actually emailed instead of only
  visible in Supabase's own dashboard logs. Nothing in this repo configures
  one — see `docs/KNOWN_LIMITATIONS.md`.
- The admin bootstrap in `handle_new_user()` (`supabase/migrations/0001_schema.sql`)
  hardcodes `admin@example.com` as the one address that gets the `admin`
  role on first sign-in, mirroring `LocalBackend`'s seed. Change that literal
  (and re-migrate) before using a real admin email address in Staging/Production.

## Swapping the Flutter client off LocalBackend

Not started. `lib/main.dart` would need to construct a different `Backend`
implementation instead of `LocalBackend.open()`. Concretely:

1. Add `supabase_flutter` to `pubspec.yaml` (not currently a dependency —
   flag this with whoever owns the dependency set; `BRIEF.md` "Frozen
   third-party decisions" lists what's approved today and this isn't on it).
2. Implement a `SupabaseBackend implements Backend`
   (`lib/core/backend.dart`) that calls `supabase.rpc(...)` for every method
   with an entry point in `supabase/migrations/0003_rpc.sql`, and
   `supabase.from(...).select/insert/update/delete(...)` for the
   RLS-governed table operations described in `supabase/README.md` "Draft
   lifecycle without an RPC" (`createDraft`, `createRevisionForStory`,
   `updateDraft`, `deleteDraft`, `addImage`, `removeImage`, plus
   `reportStory`/`blockUser`/`unblockUser`/`updateDisplayName`, none of
   which are RPCs in this schema).
3. Map `PostgrestException`/`AuthException` to `BackendException` — see
   `supabase/README.md` "Error messages vs. LocalBackend" for the two cases
   (the `'CODE: 訊息'` convention for RPCs; raw Postgres error codes
   42501/23505/23503/23514 for RLS-governed table operations) and
   `lib/core/backend.dart`'s `BackendErrorCode` for the target enum.
4. Handle `request_account_deletion`'s one asymmetry with
   `LocalBackend.requestAccountDeletion`: the RPC can't clear a server-side
   session (there isn't one in Postgres), so the client must call
   `supabase.auth.signOut()` itself immediately after that RPC call
   succeeds — see the comment on `request_account_deletion()` in
   `supabase/migrations/0003_rpc.sql`.
5. Read `SUPABASE_URL`/`SUPABASE_ANON_KEY` from `.env.example`'s real values
   at startup (nothing in the app reads a `.env` file today either — that
   plumbing doesn't exist yet).
6. Point `lib/main.dart` at the new implementation instead of
   `LocalBackend.open()`.
7. Re-run the widget/unit test suite `04_delivery_and_acceptance.md` §3
   describes against the new backend, plus the Supabase local-stack
   integration tests, before this is considered done.

None of steps 1–7 have been started. This is the single largest gap between
"the SQL in this PR" and "a deployed app" — see `docs/KNOWN_LIMITATIONS.md`.
