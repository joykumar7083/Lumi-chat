# Lumi Chat ✨

Premium dark chat app for friends — Flutter + Firebase.
Badges beside names: Developer 👑, Moderator 🛡️, VIP 💎, Premium ⭐, Verified ✔️.
Admin panel (badge / ban / broadcast / stats) for admin accounts.

## Stack
- Flutter (Android, package `com.yuta.lumichat`)
- Firebase Auth (email/password) + Cloud Firestore (real-time chat)
- Cloudflare R2 for photos via Worker `https://lumi-upload.serverzenox.workers.dev`
  (bucket `lumi-chat-media`, public base `https://pub-6e969b7e65194142ba95b4a1f7cb1f72.r2.dev`;
  secret key stays in the Worker, never in the app)

## Setup (one time)
1. Firebase Console → project **Lumi Chat**:
   - Authentication → Sign-in method → enable **Email/Password**
   - Firestore Database → create database (asia-south1)
   - **Firestore → Rules → paste `firestore.rules` → Publish** (see Security below)
2. `google-services.json` is already in the repo root; the GitHub Actions
   workflow copies it into `android/app/` during build.
3. Push to GitHub `main` → Actions builds the APK →
   download artifact **`lumi-chat-release-apk`**.
   (The workflow file `.github/workflows/android.yml` must be committed by
   the repo owner — the GitHub App cannot write workflow files.)

## First account = Developer
Sign up with username **`yuta`** (or email `admin@lumichat.app`) to get
**admin role + Developer badge** automatically.
After creating that account, remove the bootstrap branch in
`firestore.rules` (marked with a comment) so nobody else can claim it,
and change `adminUsername`/`adminEmail` in `lib/main.dart` if you want.

## Security — read this
- The API key inside `google-services.json` is **public by design**. Every
  Firebase Android app ships it; it only identifies the project, it is not
  a password. Knowing the database URL or API key gives an attacker
  **nothing** as long as the rules below are published.
- Protection = **Firestore rules** (`firestore.rules`): strict
  default-deny, no unauthenticated access at all, users can read profiles
  (needed for search/chat) but only edit their own doc and can never
  change their own badge/role/banned fields, conversations and messages
  are participants-only, friend requests/friendships/close-friends are
  involved-users-only (friendship can only be created by accepting a real
  pending request), follows are readable for counts but only the follower
  can create/delete, announcements are read-only for users, and only
  admins (checked via the `role` field) have full control.
- **Never use test mode in production.** Test mode lets anyone with the
  project URL read, edit and delete all data. If you created the database
  in test mode, publish `firestore.rules` immediately.
- Never put real secrets (R2 secret key, service-account JSON) in the app
  or this repo. Photo upload will go through a Cloudflare Worker that
  holds the R2 key server-side.

## Features (v1)
- Email/password sign up (unique username) + login/logout
- Chat list with unread counts, typing indicator, announcement banner
- 1-1 chat: text messages, seen ticks, online/last-seen, badges everywhere
- Search users by name/username, tap for their profile
- Profile: edit name/bio, profile photo from gallery (R2 upload) or URL,
  profile song (title + link, tap to open)
- Photo messages: pick from gallery, upload to R2, tap for full-screen view
- Friend requests (send/accept/decline/cancel), friends list, unfriend
- Followers/following with counts on profiles
- Close friends 💚 (private list; story privacy comes in a later phase)
- Daily streak 🔥 per chat — a day counts only when both users messaged
- Admin: user list + stats, set badge, make/remove admin, ban/unban,
  broadcast announcement
- Banned users see a blocked screen

## TODO (later phases)
- [ ] Story/status (close-friends privacy), posts + like/react + comment
- [ ] Group chat, voice messages, message react/reply/delete
- [x] Cloudflare R2 photo upload via Worker (chat photos + profile photo)
- [ ] Video/voice message upload via same Worker
- [ ] Push notifications (FCM)
- [ ] Admin: app-update control (force update), maintenance mode, reports
- [ ] Voice/video call (future only)
- No level/EXP system — user explicitly turned it off.
