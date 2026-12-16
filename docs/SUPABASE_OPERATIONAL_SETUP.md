# Shared operational data setup

This is a forward-only update to the existing Supabase project. Preserve Auth,
club_members, membership_audit, their policies and identity links. No demo history
is imported. The implementation is local until you apply migrations and deploy
the cleanup function. No new browser secret is required.

## 1. Back up and migrate

1. On **Supabase Free**, take a logical backup before production schema changes
   using the procedure below. Record the deployed frontend commit and applied
   migration history. A paid backup plan is not required.
2. Apply `supabase/migrations/202610060001_operations.sql`, then
   `supabase/migrations/202610060002_retention.sql`, then
   `supabase/migrations/202610060003_operational_hardening.sql`, then
   `supabase/migrations/202610060004_music_room_names.sql`, then
   `supabase/migrations/202610060005_equipment.sql`, then
   `supabase/migrations/202610060006_equipment_retention.sql`, then
   `supabase/migrations/202612140001_admin_directory_and_inventory.sql`, then
   `supabase/migrations/202612160001_room_keys_events_member_removal.sql`, then
   `supabase/migrations/202612160002_event_return_room.sql`, then
   `supabase/migrations/202612160003_permanent_member_erasure.sql`, using the
   trusted SQL Editor or your normal Supabase CLI migration workflow. Do not
   rerun the membership migration or rebuild the project. Each migration is
   transactional; run each once.
   Migration 005 creates and seeds the inventory from the workbook. Run it only once
   so inventory rows are not duplicated. Migration 006 requires both retention
   migrations (002 and 005) to have completed first. Migration 007 adds admin-only
   member and catalog management operations; migration 008 adds room key custody,
   event-away tracking, and member removal from the active roster. Migration 009
   allows an admin to assign the return room while recording event return. Migration
   010 adds the administrator-only permanent member erasure RPC and photo cleanup
   queueing.
3. Confirm `select display_name from public.rooms order by display_name` returns
   PRP ANNEXE 304-A, PRP ANNEXE 304-B, PRP ANNEXE 304-C, NMR-1, and NMR-2.
4. Confirm `room_key_state` has no seeded rows. Its absence means uninitialized.
   Sign in with the existing real Admin account → Admin → Overview → Correct
   Custody on each room. Physically verify the holder first, choose Member/SW/MHO/In the Room,
   enter a reason, and confirm. Never assume that a key is at SW.
5. A member cannot start or claim an uninitialized key. The interface displays
   "Key status not initialized" until an administrator records physical custody.

### Equipment inventory and requests

The equipment migration creates a private photo bucket, seeds the workbook rows,
and adds request, approval, condition, and activity records. Members can browse
the inventory and submit a move request with a required before photo. Only an
administrator can approve (with a required after photo), reject with a reason,
or change an item's condition. A request moves all units in that inventory row
together; split quantities from the workbook are separate rows where their
locations were specified. Source notes and unresolved locations are retained so
they can be checked rather than guessed. Active members can see the shared request
queue and equipment activity log. Request photos are private and visible only to
the requester and administrators.

For automatic 30-day photo cleanup, deploy the updated `retention-cleanup`
function after migration 006 using the existing secret/configuration. Until that
function is deployed and its scheduled job is verified, photos remain private in
Storage and cleanup will not run automatically. Members can see their own request
photos; admins can review all request evidence.

After migration 007, administrators can edit equipment name/category/quantity/
notes, set a private catalog photo, create inventory items, and archive or restore
items. The catalog is visible to active members. Archiving removes an item from
the active inventory while preserving its requests and activity history. These
changes are recorded in the equipment activity log; condition changes continue
to require a reason.
After migration 008, admins can record the name of an event an item is away for.
Its normal location stays saved; member move requests are blocked until an admin
marks it returned. Departures and returns are recorded in the equipment log.

### Logical pre-migration backup on Free

Run these read-only exports yourself from a trusted terminal before applying any
migration. Install the Supabase CLI and Docker (the CLI runs `pg_dump` in a
container). Authenticate with `supabase login`, then use
`supabase link --project-ref YOUR_REF`; verify the selected project and enter the
DB password at its prompt. Do not put passwords in command arguments, shell
history, source files or Git. Keep the CLI's saved credentials private.

Create a private directory **outside this checkout** and dump both application
schema definitions and data; a default CLI dump alone does not include data:

```sh
umask 077
music_backup_dir="$HOME/music-room-private-backups/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$music_backup_dir"
supabase db dump --linked --schema public,private --file "$music_backup_dir/app-schema.sql"
supabase db dump --linked --schema public,private --data-only --use-copy --file "$music_backup_dir/app-data.sql"
```

Check both commands succeeded, inspect the schema file and confirm the data dump
contains `club_members` and `membership_audit`. Store an encrypted off-site copy.
Dumps contain personal membership data; never commit them or DB passwords to Git.
Rehearse a restore into a disposable compatible database before relying on the
backup, including membership identity links, row counts, grants and RLS. Restore
is a separate reviewed operation, never a blind script against production.

This backup primarily protects the existing **application schema and membership
data** (`public` and `private`, including the membership coordination row). The
CLI excludes managed `auth`, `storage` and extension schemas by default. These
exports deliberately do not rebuild Supabase-managed Auth/Storage; membership
UUID links depend on the preserved Auth users. A full move to another project
needs a separate, reviewed managed-schema/data export and restore procedure;
custom Auth/Storage triggers or policies also need explicit review. Plain
`pg_dump` handles schema selection differently, so do not restore a raw full dump
of managed schemas over a running Supabase project.

Database dumps include only Storage metadata when explicitly exported, **never
image bytes**. Once photos exist, back up the actual private Storage objects
separately through an authorized Storage export/API process if recovery beyond
retention is required. A pre-migration SQL backup cannot recover future photos.

References: [Supabase CLI dump behavior](https://supabase.com/docs/reference/cli/supabase-db-dump)
and [Free-plan exports and Storage backup limits](https://supabase.com/docs/guides/platform/backups).

## 2. Bucket and Storage policies

The operational migration creates/configures one bucket `session-photos`:

- private, never public;
- JPEG only;
- hard object limit 512,000 bytes (approximately 500 KB);
- unique paths `AUTH_UUID/SESSION_UUID/START_OR_END/CATEGORY-PHOTO_UUID.jpg`;
- INSERT only for a live ACTIVE member's registered, unexpired own upload intent;
- SELECT only for accepted evidence belonging to the caller's session or a live
  ACTIVE ADMIN; no bucket-wide member reads or unattached-draft reads;
- no browser UPDATE/DELETE policy, no overwriting evidence.

Review Storage → session-photos and Storage policies after migration. Restrictive
guards additionally protect this bucket against unrelated broad permissive policies
(which combine with OR). Anonymous access and browser historical overwrite/deletion
remain denied even with a broad policy on another application. Other buckets keep
their own policies. Avoid generic unrestricted policies and verify the deployed rules.

Photo acceptance compresses the original in memory using canvas JPEG encoding,
constraining the long edge to 1600 px, targeting <=350,000 bytes, and enforcing
512,000 bytes. High-entropy images reduce quality/dimensions further if necessary.
Smaller images are kept smaller. Original files are never uploaded. Decode or
compression failures keep the requirement incomplete. Use Photo displays a saving
state; upload failures preserve the candidate for retry. Retakes use new paths.

START images upload before session creation; the START transaction validates both
owned Storage objects against the intended session/stage/category. Abandoned
images become orphans. END images attach immediately to an ACTIVE session; partial
accepted evidence survives refresh and recovery. Terminal evidence cannot be
replaced. The database checks object ownership, MIME metadata and byte size against
Storage; client-reported dimensions are bounded metadata, not an image decoder on
the server. No AI or image-content analysis is performed.

Admin View Details → View Photo downloads through authenticated Storage RLS into
an ephemeral object URL; no public or permanent signed URL is generated. Sign-out
unmounts the viewer and revokes its object URL. Member session evidence has the
same ownership restriction at Storage, regardless of UI buttons.

## 3. Shared reads, identity and transactional commands

Every critical command uses `operational_command`. The actor is derived from
Auth → verified Google identity → ACTIVE club membership, never from browser
actor fields. Names/roles are not taken from editable metadata.

Membership and operational commands serialize on the existing small-club
membership lock, then lock/revalidate the room/current custody/session. Unique
partial indexing enforces one ACTIVE session per room; multiple rooms per member
are allowed. Room versions detect old modals and competing claims. UUID operation
IDs record request/result; an identical retry returns the original result. A reused
ID with different actor/payload is rejected. Holder display fields are ignored:
member/location holders are validated server-side and stored as exactly `type`
and `id`; UUID spelling is canonicalized. The directory lists only ACTIVE members,
including preauthorized members without an Auth link. A retry of an already
successful command still works if its recipient was subsequently disabled, while
new transfers to that member are rejected. All timestamps come from PostgreSQL.

Normal reads use RLS and a single MVCC snapshot RPC. Rooms/current keys/ACTIVE
session summaries are visible to ACTIVE members. Terminal sessions/photos are
owner/admin only; custody history is limited to participants/admins. Flags and
audit reads are deliberately scoped. Unknown/disabled/invalid/anonymous accounts
have no operational access. Core browser writes are revoked; mutations use RPCs.

Admin correction appends facts rather than rewriting history. Receipt recovery
preserves both website custody and reported source, closes only the affected room
INCOMPLETE, records the receiver's reason/remarks and freezes partial evidence.
Flags are created for a session closed without a completed checkout, or when an
incoming key's reported source differs from the last recorded holder. Admins can
review the session, evidence, closure details, or both holder records; optional
remarks are saved with the resolution. Resolving marks the flag reviewed and adds
an audit entry; it does not change the session outcome or key custody. Members
can view flags and requests, while only admins can resolve flags. Keeping a key
on checkout creates no self-transfer event. Membership disable now fails while
that member holds a key or owns an ACTIVE session; resolve custody/session first.
The existing last-admin guard remains in effect.

### Permanent member erasure

Migration 010 enables an explicit **Permanently erase** action in Admin → Members.
It can be used on another member whether active, disabled, or already removed.
The database refuses to erase the signed-in administrator, the last active admin,
or anyone who still holds a room key or owns an ACTIVE session. Resolve those
conditions first. Erasure deletes the club membership and that member's sessions,
flags, custody events, equipment requests/activity, and membership audit target
records. Other members' retained records are kept with the erased identity
anonymized. Equipment assigned to the erased member becomes unlocated; their
catalog photo is detached. Related private photo objects are queued for deletion
by the existing `retention-cleanup` Edge Function and remain in private Storage
until that function removes them. The Supabase Auth account itself is not deleted;
without a membership it cannot access the app.

The only Realtime publication addition is rooms. Room version/timestamp changes
prompt an authorized snapshot refetch. Configure/verify rooms in the
supabase_realtime publication (the migration adds it if that publication exists).
Refetch also occurs after success, on focus and when the app foregrounds. A visible
client uses a 30-second fallback only while Realtime is not subscribed. The
database, not the broadcast, resolves concurrency. Network errors never produce
optimistic operational success; ambiguous failures refetch and keep drafts where
possible. Stale submissions require reviewing the latest state.

## 4. Retention Edge Function

Retention is rolling **30 × 24 hours**, based on terminal `closed_at`, not calendar
midnight. ACTIVE sessions are never removed merely due to age. Membership,
membership_audit, rooms and current custody persist indefinitely. Old records
linked to retained sessions remain until that session expires, preventing broken
context for ACTIVE or recently closed sessions. There is no archive beyond this
window.

1. Install/use Supabase CLI, authenticate and link the existing project if needed.
2. Generate a strong random server-only secret locally; save it in your password
   manager. Configure it as `RETENTION_CRON_SECRET` using Dashboard → Edge Function
   Secrets or `supabase secrets set --env-file /path/to/private/server.env` where
   that file contains only `RETENTION_CRON_SECRET=YOUR_RANDOM_VALUE`. Keep the file
   outside Git. Never use VITE_ for this secret.
3. Deploy with `supabase functions deploy retention-cleanup --project-ref YOUR_REF`.
   `supabase/config.toml` disables gateway JWT verification for this function, since
   Cron uses the explicit secret header. The handler itself rejects missing/wrong
   `x-retention-secret`. A member token or publishable key cannot invoke cleanup.
4. Current Supabase runtimes inject `SUPABASE_URL` and `SUPABASE_SECRET_KEYS`, a
   JSON dictionary. The handler uses its **`default` secret API key** for the
   privileged client. Only older runtimes without that dictionary fall back to
   injected `SUPABASE_SERVICE_ROLE_KEY`. A malformed dictionary or missing default
   fails closed; it does not silently select the legacy key. These credentials
   bypass RLS and stay in the Edge runtime. Never copy them into Vite, browser code,
   Git, logs or the Cron header; Cron uses the separate RETENTION_CRON_SECRET.
5. Test a non-destructive dry run from a trusted terminal:

   ```sh
   curl --fail-with-body -X POST \
     "https://YOUR_REF.supabase.co/functions/v1/retention-cleanup" \
     -H "Content-Type: application/json" \
     -H "x-retention-secret: $RETENTION_CRON_SECRET" \
     --data '{"dryRun":true}'
   ```

6. Inspect the returned plan and Edge logs. Wrong/missing secret must return 401.
   Dry run must not claim/delete any object or operational record. Planning briefly
   takes the existing membership coordination lock (an update of its private
   singleton row); it does not acknowledge paths or finalize deletion. Destructive
   fixture tests run locally; do not create expired fixtures in the real project.
7. When satisfied, manually invoke `{"dryRun":false}` using the same authenticated
   request. Inspect the summary and verify that current keys/members/ACTIVE
   sessions remain intact. Storage failures return 503; claims remain retryable.

The service-only retention RPCs plan paths, claim them, acknowledge successful API
removal, then finalize database deletion. A claim marks upload intents deleting,
so late attachment cannot race orphan cleanup. The Edge Function removes objects
with Storage API, never SQL DELETE on storage.objects. Only acknowledged paths
permit evidence/session deletion. Missing already-deleted objects are acceptable
Storage API retries. If acknowledgement fails after physical deletion, the queue
remains pending; retry removes the already-missing path safely and then acknowledges
it. If finalization fails after acknowledgement, a later run finalizes the accepted
queue state. HTTP 500/503 must be inspected and retried; a scheduled SQL success
alone does not prove cleanup completed. Batches are bounded to 200 paths, up to
12 batches/run; a large backlog safely continues on the next run. Both live and
dry runs log summaries.

Unreferenced/replaced images older than 24 hours are collected, including expired
intents where no object was ultimately uploaded. Accepted ACTIVE evidence is never
an orphan, even when old. Tombstones prevent reattachment; they are pruned after
30 days once reference cleanup is complete. Expired terminal sessions cascade
photo metadata/related events/flags/audit/idempotency records only after successful
object removal. Old standalone operational records are deleted independently.

Official references: [Edge runtime secrets](https://supabase.com/docs/guides/functions/secrets),
[Storage schema and deletion](https://supabase.com/docs/guides/storage/schema/design).

## 5. Daily Cron at 00:05 India time

Supabase's documented Cron examples use GMT. **18:35 UTC = 00:05 Asia/Kolkata on
the next local calendar day**. The source-controlled schedule uses `35 18 * * *`.
It verifies `cron.timezone` is UTC/GMT before scheduling rather than assuming the
SQL session timezone controls Cron.

1. Enable pg_cron and pg_net in Supabase if needed. Enable Vault if your project
   does not already provide it.
2. In trusted Vault administration create:
   - `music_retention_url`: `https://YOUR_REF.supabase.co/functions/v1/retention-cleanup`
   - `music_retention_secret`: the exact same value as RETENTION_CRON_SECRET.
   Confirm exactly one nonempty secret exists for each name and the URL belongs to
   this project. The script checks presence; it does not validate URL ownership or
   detect empty values. Duplicate names fail the scalar lookup; missing/wrong values
   fail the job or HTTP authentication. Do not print decrypted values while checking.
3. Run `supabase/retention-cron.sql`. No secret values are written into that file
   or the cron command; it reads them from Vault at execution. Reusing the job
   name updates the schedule rather than creating a duplicate.
4. Check `select jobid, jobname, schedule, active from cron.job` and
   `select current_setting('cron.timezone', true)`. On non-UTC configurations stop
   and convert/verify the expression before scheduling.
5. Inspect `cron.job_run_details`, `net._http_response` and Edge Function logs.
   A successful Cron SQL invocation alone does not prove the HTTP cleanup worked;
   verify HTTP status and the summary. Retry failed/backlogged cleanup next day.

[Supabase Cron timezone examples](https://supabase.com/docs/guides/cron/quickstart)
and [scheduled Edge Functions with Vault/pg_net](https://supabase.com/docs/guides/functions/schedule-functions).

## 6. Acceptance checks on the configured project

Use the existing Admin account after applying migrations:

1. Initialize all five keys after physical verification.
2. A holds PRP ANNEXE 304-A: accept both start photos → ACTIVE; accept both end photos → Keep
   Key → COMPLETE. Confirm no A→A event exists.
3. Idle transfer A→B and SW/MHO returns. Disabled/nonexistent recipients must fail.
4. A ACTIVE, partial END Room accepted: B receives key → reason/remarks → confirm.
   Confirm A becomes INCOMPLETE, B owns key, missing cables remain missing and B
   must start a separate session with their own photos.
5. Admin opens the flag/evidence/context and resolves it. Outcome stays INCOMPLETE.
6. A starts PRP ANNEXE 304-A + PRP ANNEXE 304-B. Recover PRP ANNEXE 304-A; PRP ANNEXE 304-B stays ACTIVE.
7. Refresh/reopen both clients and confirm shared state survives. Open two phones
   or independent authenticated clients; verify cross-client updates and stale
   modal rejection. Local automated two-browser-context tests do not prove live
   device/mobile-network behavior against your deployed Supabase project.
8. Test Admin private photo viewing, member foreign-photo denial, unknown/disabled
   account restrictions and membership disable while holding a key/session.
9. Verify the browser console is clean and mobile photo capture works on actual
   Safari/Chrome cameras. HEIC/camera formats must decode in the browser before
   compression; unsupported input produces a retryable error, never an original upload.
10. Verify Realtime/focus refresh, network/upload retry, retention dry run and Cron.
11. Equipment: search inventory, submit a request with a before photo, approve it
    as an Admin with an after photo, reject another request with a reason, and
    change condition as an Admin. Confirm a regular member cannot approve or
    change condition, active members can read shared requests/activity, and each
    member can see only their own request photos.

Existing Vercel variables remain VITE_SUPABASE_URL and
VITE_SUPABASE_PUBLISHABLE_KEY; rebuild after frontend updates. No new browser secret.
Normal runtime ignores the old `music-club-rooms-demo-v2` key without clearing Auth
or other localStorage. Tests retain the original transition fixtures; old local
prototype sessions are never blended into or uploaded to shared history.

## 7. Verification and recovery

```sh
npm test
npm run build
npm run test:browser
node tests/membership-concurrency.mjs
```

Database tests use disposable PGlite; full concurrency tests create/remove a local
PostgreSQL cluster. Browser workflow tests use the actual migrations in PGlite,
mocking the Supabase HTTP/Storage transport, not destructive live cloud fixtures.
Use PostgreSQL binaries via PG_BIN and Chrome via
PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH when their default macOS paths differ.

If a migration fails, its transaction rolls back. Do not drop existing membership
or Auth tables. After a successful migration prefer a corrective forward migration.
Pause Cron with `select cron.unschedule('music-room-retention')` if cleanup needs
investigation, and keep claims for safe retry. Disabling cleanup does not undo
already-deleted Storage bytes. Restore database **and Storage objects** from backups
if recovery is required; a database backup alone cannot recreate images. Do not
roll the frontend back to the local prototype as a production data workaround.
Keep the site in maintenance mode until schema/frontend versions are compatible.
