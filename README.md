# Music Club Rooms

Room session and key custody tracker for the College Music Club. The app uses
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
condition and review the equipment activity log. Active members can see shared
request and activity records; request photos are visible to the requester and
admins. Apply migrations
`202610060005_equipment.sql` and `202610060006_equipment_retention.sql` after
the earlier migrations to create and seed this feature in Supabase.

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
