# VIT Music Club Rooms

Room session and key custody tracker for the VIT Music Club. The app uses
Supabase for Google sign-in, shared room state, membership, and private session
photos.

The header uses `images.jpeg` for the VIT Music Club logo. Purple accent colors
are defined in `src/styles.css`; the browser tab icon is `public/favicon.svg`.

## Run the app

Requirements: Node.js 20 or newer, npm, and a configured Supabase project. This
repository does not include a shared demo account or local mock backend.

1. Install dependencies:

   ```sh
   npm ci
   ```

2. Complete the Supabase and Google OAuth setup in
   [docs/SUPABASE_SETUP.md](docs/SUPABASE_SETUP.md), including the first
   administrator account. Apply the operational migrations and configure private
   photo storage by following
   [docs/SUPABASE_OPERATIONAL_SETUP.md](docs/SUPABASE_OPERATIONAL_SETUP.md).
3. Copy `.env.example` to `.env.local` and fill in the Supabase Project URL and
   browser publishable key (`sb_publishable_…`). Do not use a secret or
   `service_role` key in this file.
4. Start Vite:

   ```sh
   npm run dev
   ```

5. Open the local URL printed by Vite (normally <http://localhost:5173>) and
   sign in with an ACTIVE `@vitstudent.ac.in` member account. Google OAuth must
   allow the localhost origin and redirect URL.

If the app shows a configuration error, check `.env.local` and restart Vite.
If login works but no rooms load, check that migrations are applied and the
account is an ACTIVE club member. New rooms have no assumed key holder: an
administrator must physically verify and initialize each room's custody before
members can start sessions. The room labels are PRP ANNEXE 304-A, PRP ANNEXE
304-B, PRP ANNEXE 304-C, NMR-1, and NMR-2.

Members can use **Keys** to check room/key status or **Equipment** to search the
inventory and request a location change. Equipment requests need a current photo
and an administrator's approval with an after photo. Admins can update equipment
condition and review the equipment activity log. Admins can mark items away for
named events; member move requests stay blocked until an admin records their
return. Active members can see shared
request and activity records; request photos are visible to the requester and
admins. Admins can edit equipment names, categories, quantities and notes, add
private catalog photos, create inventory rows, and archive items while retaining
their request history. Apply migrations `202610060005_equipment.sql`,
`202610060006_equipment_retention.sql`, and then
`202612140001_admin_directory_and_inventory.sql` after the earlier migrations.
Admins can edit member names and emails from Admin → Members. An email change
resets the member's linked sign-in so they must use the new VIT account.
Run `202612160001_room_keys_events_member_removal.sql` after that migration.
Members may leave the key in its room when ending a session. Admins can remove a
member from the active roster while preserving their history and can restore them.
Run `202612160002_event_return_room.sql` to enable selecting a return room when
marking event equipment back in.
Run `202612160003_permanent_member_erasure.sql` to add **Permanently erase** to
Admin → Members. Erasure deletes the club membership and associated operational
history, anonymizes identity references in retained records, unlocates equipment
assigned to that member, and queues private photos for the existing cleanup job.
The member's Supabase Auth account remains but loses app access. Keys must be
reassigned and active sessions closed first; the last active admin cannot be erased.

## Demo walkthrough

Use two preauthorized accounts: one administrator and one member. Initialize
room custody as an administrator, then sign out and use the member account to
receive a key, start a session (two photos required), end it (two more photos),
and record where the key went. Sign back in as administrator to review room
status, history, and custody corrections. Use real room photos only with club
approval; all evidence is private and subject to the configured retention period.

## Project checks

```sh
npm run build
npm test
npm run test:browser
```

Browser tests use an isolated fake Supabase API and test credentials; they do
not provide a demo login in the app. For actual Google sign-in and shared data,
use the configured Supabase project and authorized accounts described above.

## Deployment

Build the frontend with `npm run build` after setting `VITE_SUPABASE_URL` and
`VITE_SUPABASE_PUBLISHABLE_KEY` in the hosting provider. Configure the production
origin in Supabase Auth and Google OAuth. Follow the operational guide for the
private photo bucket and retention function. Keep all server-side credentials
outside frontend environment variables.

## iPhone and Android apps

The existing React UI is packaged with Capacitor so the club maintains one
frontend and one Supabase backend. This creates native iOS and Android projects
with the current room, key, equipment, photo, and admin workflows. It is a
native app package with the web UI inside a platform WebView, not a separate
React Native rewrite.

1. In Supabase Authentication → URL Configuration, keep the Vercel URL as the
   Site URL and add `com.vitmusicclub.roomaccess://auth/callback` to Redirect
   URLs. Keep the Google provider callback set to the Supabase callback URL.
2. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` in `.env.local`
   for local builds. Only the publishable key belongs in the app.
3. Run `npm run mobile:sync` to build the React app and copy it into both native
   projects.
4. Run `npm run mobile:ios` to open the iOS project in Xcode, or
   `npm run mobile:android` to open Android Studio. Build and sign each app
   with the platform's developer tools before installing or publishing it.

Google sign-in opens in the system browser and returns to the app through its
registered deep link. The iOS project requires Xcode; Android builds require
Android Studio and its SDK. Store release additionally requires Apple and
Google Play developer accounts.
