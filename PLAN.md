# Lumi Chat plan (2026-12-14)
- One app, admin panel inside (admin tab only for admin role). Not separate admin app.
- GitHub upload paused by user at planning stage; 2 files already pushed (lib/main.dart, pubspec.yaml), rest pending.
- Voice/video call: NOT now, future feature plan.
- V1: auth, 1-1 chat, seen/typing/online, badges, search, profile, admin (badge/ban/broadcast/stats), strict Firestore rules.
- Later candidates: group chat, voice message, photo/video via R2, status/story, push notification, react/reply/delete, level/EXP.
- User wants FB-like full social app: voice message, story/status, group chat, followers, friends, friend requests, like/react, almost everything.
- Admin: many features, including app update control (force update / update notice) and almost everything.
- Voice/video call remains future.
- Level/EXP system: OFF, user explicitly said keep it off. Remove level placeholder from profile in code.
- Close friends feature added.
- Unique picks liked: daily streak (6), profile song (7). User wants even more unique ideas.

## Phases
- Phase 1 (done): auth, 1-1 chat, badges, search, profile, admin, strict rules.
- Phase 2 (done 2026-12-14): friend requests + friends list, followers/
  following + counts, close friends list, daily streak 🔥, profile song.
  Level placeholder removed. No voice/video call.
- Phase 3 (next): story/status with close-friends privacy, posts +
  like/react/comment, group chat, voice messages, R2 photo/video.
- Phase 4: push notifications, admin app-update control / maintenance /
  reports. Voice/video call last (future only).
- R2 bucket lumi-chat-media created; public URL: https://pub-6e969b7e65194142ba95b4a1f7cb1f72.r2.dev
- Worker done: https://lumi-upload.serverzenox.workers.dev (POST raw bytes,
  content-type image/*, returns {url,key}); secret key never in app.
- Real image sending implemented: gallery pick -> Worker -> R2 -> message
  type 'image' with url, full-screen viewer; profile photo pick+upload
  (URL fallback kept). Rules: imageUrl immutable on seen updates.
