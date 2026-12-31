import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:audioplayers/audioplayers.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:open_filex/open_filex.dart';
import 'package:gal/gal.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';

part 'features.dart';
part 'chat.dart';
part 'social.dart';
part 'posts.dart';
part 'notif.dart';
part 'premium.dart';
part 'extra.dart';
part 'profile.dart';
part 'group.dart';
part 'call.dart';
part 'ui.dart';
part 'admin.dart';
part 'settings.dart';
part 'plus.dart';
part 'devices.dart';
part 'home.dart';
part 'update_admin.dart';

// ---------------------------------------------------------------------------
// Config
// ---------------------------------------------------------------------------

// Final rules: no admin bootstrap. New accounts are plain users;
// only an existing admin can grant badges/roles from the Admin tab.
// Fallback only — real installed version is read at startup via
// PackageInfo (see loadRealVersion). Update prompts compare against
// the REAL versionCode, so a stale constant can never cause a
// same-version update prompt.
const int appVersionCode = 21;
const String appVersionName = '1.20.0';
int realVersionCode = appVersionCode;
String realVersionName = appVersionName;

Future<void> loadRealVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    var code = int.tryParse(info.buildNumber) ?? 0;
    // Split-per-ABI builds encode abi*1000+code; normalize back.
    if (code > 1000 && code % 1000 != 0) code = code % 1000;
    if (code > 0) realVersionCode = code;
    if (info.version.isNotEmpty) realVersionName = info.version;
  } catch (_) {}
}

/// True only when config really is newer than the installed app.
/// Same version (latest == installed) never prompts.
bool updateAvailable(Map<String, dynamic> cfg) {
  final latest = (cfg['latestVersionCode'] as num?)?.toInt() ?? 0;
  return latest > realVersionCode && cfg['updatePublished'] != false;
}

/// Cloudflare Worker that receives raw image bytes and stores them in the
/// R2 bucket `lumi-chat-media` (secret key stays server-side, never in app).
/// POST bytes with content-type image/* -> JSON {url, key}.
const String r2UploadEndpoint =
   'https://lumi-upload.serverzenox.workers.dev';
const String r2PublicBase =
   'https://pub-6e969b7e65194142ba95b4a1f7cb1f72.r2.dev';

// Soft Violet design tokens (v1.21). Default is the light violet-white
// look from the approved mockup; turning on AMOLED in Settings flips
// every token to the previous dark palette, so the setting keeps
// working as a full dark theme instead of only a black scaffold.
const Color purple = Color(0xFF8B5CF6);
const Color purple2 = Color(0xFF6D28D9);
bool get lumiDark => prefBool('amoled', def: false);
Color get bg =>
    lumiDark ? const Color(0xFF000000) : const Color(0xFFF7F3FF);
Color get card =>
    lumiDark ? const Color(0xFF151A2E) : const Color(0xFFFFFFFF);
Color get card2 =>
    lumiDark ? const Color(0xFF1C2340) : const Color(0xFFEFE7FF);
Color get textMain =>
    lumiDark ? const Color(0xFFF4F6FF) : const Color(0xFF34245C);
Color get textDim =>
    lumiDark ? const Color(0xFF9AA3C7) : const Color(0xFF8A76B8);
Color get lumiBorder =>
    lumiDark ? const Color(0xFF232B4D) : const Color(0xFFE9E2FF);

FirebaseFirestore get db => FirebaseFirestore.instance;
FirebaseAuth get auth => FirebaseAuth.instance;

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Sign out AND clear every pushed route, so the login page (AuthGate
/// home) is actually visible. Without popping, Settings/Profile routes
/// stayed on top of the login page and logout looked broken.
Future<void> lumiSignOut() async {
  navigatorKey.currentState?.popUntil((r) => r.isFirst);
  await auth.signOut();
  navigatorKey.currentState?.popUntil((r) => r.isFirst);
}

final FlutterLocalNotificationsPlugin localNotifs =
    FlutterLocalNotificationsPlugin();

Future<void> saveFcmToken(String uid) async {
  Future<void> store(String? token) async {
    if (token == null || token.isEmpty) return;
    try {
      // Keep tokens for every signed-in phone (last 5) so a call rings
      // on all of them, not only the phone that logged in last.
      // set+merge (not update) so a missing/partial profile doc cannot
      // silently drop the token.
      final ref = db.collection('users').doc(uid);
      final snap = await ref.get();
      final tokens = <String>[
        for (final t in (snap.data()?['fcmTokens'] as List? ?? const []))
          t.toString()
      ];
      tokens.remove(token);
      tokens.add(token);
      await ref.set({
        'fcmToken': token,
        'fcmTokens': tokens.length > 5
            ? tokens.sublist(tokens.length - 5)
            : tokens,
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  try {
    await FirebaseMessaging.instance.requestPermission();
    await store(await FirebaseMessaging.instance.getToken());
    FirebaseMessaging.instance.onTokenRefresh.listen(store);
  } catch (_) {}
}

/// Returns true if the push reached FCM for at least one device.
/// Callers for calls use this to warn when the other phone cannot ring.
Future<bool> pushNotify(String toUid, String title, String body,
    {Map<String, String> data = const {},
    String avatarUrl = '',
    String senderUid = '',
    String senderName = '',
    String convId = '',
    String messageId = ''}) async {
  try {
    final doc = await db.collection('users').doc(toUid).get();
    final tokens = <String>{
      (doc.data()?['fcmToken'] ?? '').toString(),
      for (final t in (doc.data()?['fcmTokens'] as List? ?? const []))
        t.toString(),
    }..removeWhere((t) => t.isEmpty);
    if (tokens.isEmpty) return false;
    final fullData = <String, String>{
     ...data,
     'title': title,
     'body': body,
      if (avatarUrl.isNotEmpty) 'avatarUrl': avatarUrl,
      if (senderUid.isNotEmpty) 'senderUid': senderUid,
      if (senderName.isNotEmpty) 'senderName': senderName,
      if (convId.isNotEmpty) 'convId': convId,
      if (messageId.isNotEmpty) 'messageId': messageId,
    };
    var anyOk = false;
    for (final token in tokens) {
      try {
        final res = await http
           .post(
              Uri.parse('$r2UploadEndpoint/notify'),
              headers: {'content-type': 'application/json'},
              body: jsonEncode({
               'token': token,
               'title': title,
               'body': body,
               'data': fullData
              }),
            )
           .timeout(const Duration(seconds: 10));
        // Worker returns FCM's JSON; an "error" key means FCM rejected
        // it (stale token / secret missing), even on HTTP 200 paths.
        if (res.statusCode == 200 && !res.body.contains('"error"')) {
          anyOk = true;
        }
      } catch (_) {}
    }
    return anyOk;
  } catch (_) {
    return false;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await loadAppPrefs();
  await loadRealVersion();
  await setupNotifications();
  runApp(const LumiApp());
}

class LumiApp extends StatelessWidget {
  const LumiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: appPrefs,
      builder: (context, prefs, _) => MaterialApp(
        title: 'Lumi Chat',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: lumiDark ? Brightness.dark : Brightness.light,
          scaffoldBackgroundColor: bg,
          colorScheme: ColorScheme(
            brightness: lumiDark ? Brightness.dark : Brightness.light,
            primary: accentColors.$1,
            onPrimary: Colors.white,
            secondary: accentColors.$2,
            onSecondary: Colors.white,
            error: const Color(0xFFFF3B30),
            onError: Colors.white,
            surface: card,
            onSurface: textMain,
          ),
          appBarTheme: AppBarThemeData(
            backgroundColor: bg,
            foregroundColor: textMain,
            elevation: 0,
            scrolledUnderElevation: 0,
            titleTextStyle: TextStyle(
                color: textMain,
                fontSize: 19,
                fontWeight: FontWeight.w900),
          ),
          cardTheme: CardThemeData(
            color: card,
            elevation: 0,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: lumiBorder)),
          ),
          dialogTheme: DialogThemeData(
            backgroundColor: card,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28)),
            titleTextStyle: TextStyle(
                color: textMain,
                fontSize: 18,
                fontWeight: FontWeight.w900),
            contentTextStyle: TextStyle(color: textDim, height: 1.45),
          ),
          bottomSheetTheme: BottomSheetThemeData(
            backgroundColor: card,
            shape: const RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.vertical(top: Radius.circular(32))),
          ),
          inputDecorationTheme: InputDecorationThemeData(
            filled: true,
            fillColor: card,
            hintStyle: TextStyle(color: textDim),
            labelStyle: TextStyle(color: textDim),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
                borderSide: BorderSide(color: lumiBorder)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
                borderSide: BorderSide(color: lumiBorder)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
                borderSide:
                    BorderSide(color: accentColors.$1, width: 1.4)),
          ),
          switchTheme: SwitchThemeData(
            thumbColor: const WidgetStatePropertyAll(Colors.white),
            trackColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.selected)
                    ? accentColors.$1
                    : card2),
          ),
          chipTheme: ChipThemeData(
            backgroundColor: card2,
            selectedColor: accentColors.$1,
            labelStyle: TextStyle(color: textMain),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(99),
                side: BorderSide(color: lumiBorder)),
          ),
          dividerColor: lumiBorder,
          progressIndicatorTheme:
              ProgressIndicatorThemeData(color: accentColors.$1),
          useMaterial3: true,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(prefDouble('fontScale'))),
          child: child ?? const SizedBox.shrink(),
        ),
        navigatorKey: navigatorKey,
        home: const AuthGate(),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Models / helpers
// ---------------------------------------------------------------------------

class AppUser {
  final String uid;
  final String name;
  final String username;
  final String bio;
  final String photoUrl;
  final String badge; // none/developer/moderator/vip/premium/verified
  final String role; // user/admin
  final bool banned;
  final bool online;
  final Timestamp? lastSeen;
  final String songTitle;
  final String songUrl;
  final String banReason;
  final bool isPrivate;
  final String followerListVisibility; // everyone/followers/only_me
  final int displayFollowers; // -1 = real count, >=0 = display override
  final int displayFollowing;
  final int displayPosts;
  final String birthday;
  final String profileLink;
  final int profileViews;
  final bool showBadgeName;
  final bool shadowMuted;
  final bool postingLimited;
  final Timestamp? banUntil;

  const AppUser({
    required this.uid,
    required this.name,
    required this.username,
    this.bio = '',
    this.photoUrl = '',
    this.badge = 'none',
    this.role = 'user',
    this.banned = false,
    this.online = false,
    this.lastSeen,
    this.songTitle = '',
    this.songUrl = '',
    this.banReason = '',
    this.isPrivate = false,
    this.followerListVisibility = '',
    this.displayFollowers = -1,
    this.displayFollowing = -1,
    this.displayPosts = -1,
    this.birthday = '',
    this.profileLink = '',
    this.profileViews = 0,
    this.showBadgeName = false,
    this.shadowMuted = false,
    this.postingLimited = false,
    this.banUntil,
  });

  factory AppUser.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? <String, dynamic>{};
    return AppUser(
      uid: doc.id,
      name: (d['name'] ?? 'User').toString(),
      username: (d['username'] ?? '').toString(),
      bio: (d['bio'] ?? '').toString(),
      photoUrl: (d['photoUrl'] ?? '').toString(),
      badge: (d['badge'] ?? 'none').toString(),
      role: (d['role'] ?? 'user').toString(),
      banned: d['banned'] == true,
      online: d['online'] == true,
      lastSeen: d['lastSeen'] as Timestamp?,
      songTitle: (d['songTitle'] ?? '').toString(),
      songUrl: (d['songUrl'] ?? '').toString(),
      banReason: (d['banReason'] ?? '').toString(),
      isPrivate: d['isPrivate'] == true,
      followerListVisibility:
          (d['followerListVisibility'] ?? '').toString(),
      displayFollowers: (d['displayFollowers'] as num?)?.toInt() ?? -1,
      displayFollowing: (d['displayFollowing'] as num?)?.toInt() ?? -1,
      displayPosts: (d['displayPosts'] as num?)?.toInt() ?? -1,
      birthday: (d['birthday'] ?? '').toString(),
      profileLink: (d['profileLink'] ?? '').toString(),
      profileViews: (d['profileViews'] as num?)?.toInt() ?? 0,
      showBadgeName: d['showBadgeName'] == true,
      shadowMuted: d['shadowMuted'] == true,
      postingLimited: d['postingLimited'] == true,
      banUntil: d['banUntil'] as Timestamp?,
    );
  }

  bool get isAdmin => role == 'admin';
  String get listVisibility => followerListVisibility.isNotEmpty
      ? followerListVisibility
      : (isPrivate ? 'followers' : 'everyone');
}

Stream<AppUser?> userStream(String uid) => db
   .collection('users')
   .doc(uid)
   .snapshots()
   .map((d) => d.exists ? AppUser.fromDoc(d) : null);

// ---------------------------------------------------------------------------
// Shared Firestore streams (read optimisation)
// Every StreamBuilder used to open its own listener, so the same query
// (users/posts/stories/config/notifications...) was re-read once per
// widget on screen -- 107 listeners, ~45K reads. These helpers keep ONE
// underlying listener per query, replay the latest snapshot to late
// subscribers, and tear the listener down when the last subscriber
// leaves (recreated on the next subscribe). All queries are limited.
// ---------------------------------------------------------------------------

class _SharedStream<T> {
  _SharedStream(this._source);
  final Stream<T> Function() _source;
  StreamController<T>? _bus;
  StreamSubscription<T>? _sub;
  int _refs = 0;
  T? _last;
  bool _hasLast = false;

  Stream<T> get stream => Stream<T>.multi((out) {
        _refs++;
        if (_hasLast) out.add(_last as T);
        _bus ??= StreamController<T>.broadcast();
        if (_sub == null) {
          late StreamSubscription<T> sub;
          sub = _source().listen(
            (v) {
              _last = v;
              _hasLast = true;
              _bus?.add(v);
            },
            onError: (Object e, StackTrace st) {
              // Drop the dead subscription so the next subscriber retries.
              if (identical(_sub, sub)) _sub = null;
              sub.cancel();
              _bus?.addError(e, st);
            },
          );
          _sub = sub;
        }
        final inner = _bus!.stream.listen(out.add, onError: out.addError);
        out.onCancel = () {
          inner.cancel();
          _refs--;
          if (_refs <= 0) {
            _refs = 0;
            final s = _sub;
            _sub = null;
            final b = _bus;
            _bus = null;
            s?.cancel();
            b?.close();
          }
        };
      });
}

typedef _QuerySnap = QuerySnapshot<Map<String, dynamic>>;
typedef _DocSnap = DocumentSnapshot<Map<String, dynamic>>;

final _usersShared =
    _SharedStream<_QuerySnap>(() => db.collection('users').limit(200).snapshots());
// Posts are only created in posts.dart and always carry createdAt
// (serverTimestamp), so ordering by it cannot drop legacy docs and
// limit(50) returns the newest 50 instead of an arbitrary 50.
final _postsShared = _SharedStream<_QuerySnap>(() => db
    .collection('posts')
    .orderBy('createdAt', descending: true)
    .limit(50)
    .snapshots());
// Stories likewise always carry createdAt; newest 100 covers all active.
final _storiesShared = _SharedStream<_QuerySnap>(() => db
    .collection('stories')
    .orderBy('createdAt', descending: true)
    .limit(100)
    .snapshots());
final _configShared =
    _SharedStream<_DocSnap>(() => db.collection('config').doc('app').snapshots());
final _notifShared = <String, _SharedStream<_QuerySnap>>{};
final _mailShared = <String, _SharedStream<_QuerySnap>>{};
final _convShared = <String, _SharedStream<_QuerySnap>>{};
final _groupShared = <String, _SharedStream<_QuerySnap>>{};
final _friendReqShared = <String, _SharedStream<_QuerySnap>>{};
final _followReqShared = <String, _SharedStream<_QuerySnap>>{};
final _channelsShared = _SharedStream<_QuerySnap>(() => db
    .collection('channels')
    .orderBy('lastTime', descending: true)
    .limit(50)
    .snapshots());

Stream<QuerySnapshot<Map<String, dynamic>>> usersStream() => _usersShared.stream;
Stream<QuerySnapshot<Map<String, dynamic>>> postsStream() => _postsShared.stream;
Stream<QuerySnapshot<Map<String, dynamic>>> storiesStream() => _storiesShared.stream;
Stream<DocumentSnapshot<Map<String, dynamic>>> configStream() => _configShared.stream;

// No orderBy on the where() queries below: that would need composite
// indexes and could exclude docs missing the sort field. Limit only;
// callers already sort/filter client-side.
Stream<QuerySnapshot<Map<String, dynamic>>> notificationsStream(String uid) => (_notifShared[uid] ??=
        _SharedStream<_QuerySnap>(() => db
            .collection('notifications')
            .where('toUid', isEqualTo: uid)
            .limit(50)
            .snapshots()))
    .stream;
Stream<QuerySnapshot<Map<String, dynamic>>> mailsStream(String uid) => (_mailShared[uid] ??=
        _SharedStream<_QuerySnap>(() => db
            .collection('mails')
            .where('toUid', isEqualTo: uid)
            .limit(50)
            .snapshots()))
    .stream;
Stream<QuerySnapshot<Map<String, dynamic>>> conversationsStream(String uid) => (_convShared[uid] ??=
        _SharedStream<_QuerySnap>(() => db
            .collection('conversations')
            .where('participants', arrayContains: uid)
            .limit(50)
            .snapshots()))
    .stream;
Stream<QuerySnapshot<Map<String, dynamic>>> groupsStream(String uid) => (_groupShared[uid] ??=
        _SharedStream<_QuerySnap>(() => db
            .collection('groups')
            .where('members', arrayContains: uid)
            .limit(50)
            .snapshots()))
    .stream;
Stream<QuerySnapshot<Map<String, dynamic>>> friendRequestsStream(String uid) =>
    (_friendReqShared[uid] ??= _SharedStream<_QuerySnap>(() => db
            .collection('friendRequests')
            .where('toUid', isEqualTo: uid)
            .limit(100)
            .snapshots()))
        .stream;
Stream<QuerySnapshot<Map<String, dynamic>>> followRequestsStream(String uid) =>
    (_followReqShared[uid] ??= _SharedStream<_QuerySnap>(() => db
            .collection('followRequests')
            .where('toUid', isEqualTo: uid)
            .limit(50)
            .snapshots()))
        .stream;
Stream<QuerySnapshot<Map<String, dynamic>>> channelsStream() =>
    _channelsShared.stream;

/// Channel unread = followed channel posted after this phone last opened
/// it (local pref, zero extra Firestore reads/writes).
bool channelHasUnread(
    String channelId, Map<String, dynamic> d, String uid) {
  if (d['ownerUid'] == uid) return false;
  if (!List<String>.from(d['followers'] ?? const []).contains(uid)) {
    return false;
  }
  if ((d['lastMessage'] ?? '').toString().isEmpty) return false;
  final t = (d['lastTime'] as Timestamp?)?.millisecondsSinceEpoch ?? 0;
  return t > prefInt('channelSeen_$channelId');
}

void markChannelSeen(String channelId) =>
    setPref('channelSeen_$channelId',
        DateTime.now().millisecondsSinceEpoch);

/// Server-side count (aggregation): billed per 1000 index entries,
/// not per document, and opens no listener. Use for badge totals.
Future<int> countOf(Query<Map<String, dynamic>> q) async {
  try {
    final snap = await q.count().get();
    return snap.count ?? 0;
  } catch (_) {
    return 0;
  }
}

// Profile cache: one get() per user per 5 minutes instead of a live
// listener per avatar/row (every presence toggle used to re-read every
// watched profile). In-flight requests are de-duplicated too.
final _userCache = <String, (AppUser?, DateTime)>{};
final _userInflight = <String, Future<AppUser?>>{};

Future<AppUser?> cachedUser(String uid, {bool force = false}) {
  if (uid.isEmpty) return Future.value(null);
  final hit = _userCache[uid];
  if (!force &&
      hit != null &&
      DateTime.now().difference(hit.$2) < const Duration(minutes: 5)) {
    return Future.value(hit.$1);
  }
  return _userInflight[uid] ??= () async {
    try {
      final doc = await db.collection('users').doc(uid).get();
      final user = doc.exists ? AppUser.fromDoc(doc) : null;
      _userCache[uid] = (user, DateTime.now());
      return user;
    } catch (_) {
      return hit?.$1;
    } finally {
      _userInflight.remove(uid);
    }
  }();
}



String convIdFor(String a, String b) {
  final ids = [a, b]..sort();
  return ids.join('_');
}

// Canonical participant order: whoever opens the chat first must not
// change the stored list, or the rules' participants check denies the
// other side's writes (normal user could not message the admin).
List<String> sortedPair(String a, String b) => [a, b]..sort();

// ---------------------------------------------------------------------------
// Social graph helpers (friends / follows / close friends / streak)
// Collections use deterministic ids so Firestore rules can verify them:
//   friendRequests/{fromUid}_{toUid}   friendships/{sortedPair}
//   follows/{followerUid}_{followingUid}
//   closeFriends/{ownerUid}_{friendUid}
// ---------------------------------------------------------------------------

String dateKey(DateTime d) =>
   '${d.year.toString().padLeft(4, '0')}-'
   '${d.month.toString().padLeft(2, '0')}-'
   '${d.day.toString().padLeft(2, '0')}';

/// Streak only counts if the last completed day is today or yesterday.
int effectiveStreak(Map<String, dynamic> d) {
  final last = (d['streakDate'] ?? '').toString();
  final now = DateTime.now();
  if (last == dateKey(now) ||
      last == dateKey(now.subtract(const Duration(days: 1)))) {
    return (d['streakCount'] as num?)?.toInt() ?? 0;
  }
  return 0;
}

Future<void> sendFriendRequest(AppUser me, AppUser other) async {
  await db.collection('friendRequests').doc('${me.uid}_${other.uid}').set({
   'fromUid': me.uid,
   'toUid': other.uid,
   'status': 'pending',
   'createdAt': FieldValue.serverTimestamp(),
  });
  await createNotification(
    from: me,
    toUid: other.uid,
    type: 'friend_request',
    text: '${me.name} sent you a friend request',
  );
}

Future<void> cancelFriendRequest(String me, String other) =>
    db.collection('friendRequests').doc('${me}_$other').delete();

Future<void> declineFriendRequest(String me, String from) =>
    db.collection('friendRequests').doc('${from}_$me').delete();

Future<void> acceptFriendRequest(AppUser me, AppUser from) async {
  final batch = db.batch();
  // Rules require users[0]_users[1] == doc id, so the pair MUST be sorted.
  final pair = [me.uid, from.uid]..sort();
  batch.set(db.collection('friendships').doc(pair.join('_')), {
   'users': pair,
   'createdAt': FieldValue.serverTimestamp(),
  });
  batch.delete(db.collection('friendRequests').doc('${from.uid}_${me.uid}'));
  await batch.commit();
  await createNotification(
    from: me,
    toUid: from.uid,
    type: 'friend_accept',
    text: '${me.name} accepted your friend request',
  );
}

Future<void> unfriend(String me, String other) async {
  final batch = db.batch();
  batch.delete(db.collection('friendships').doc(convIdFor(me, other)));
  // Deleting a doc that does not exist is permission-denied by rules
  // (resource is null), which would fail the whole batch. Only delete
  // the close-friend doc if it actually exists.
  final cfRef = db.collection('closeFriends').doc('${me}_$other');
  try {
    final cf = await cfRef.get();
    if (cf.exists) batch.delete(cfRef);
  } catch (_) {}
  await batch.commit();
}

Future<void> followUser(AppUser me, AppUser other) async {
  if (other.isPrivate) {
    await db.collection('followRequests').doc('${me.uid}_${other.uid}').set({
     'fromUid': me.uid,
     'toUid': other.uid,
     'status': 'pending',
     'createdAt': FieldValue.serverTimestamp(),
    });
    await createNotification(
      from: me,
      toUid: other.uid,
      type: 'follow_request',
      text: '${me.name} requested to follow you',
    );
    return;
  }
  await db.collection('follows').doc('${me.uid}_${other.uid}').set({
   'followerUid': me.uid,
   'followingUid': other.uid,
   'createdAt': FieldValue.serverTimestamp(),
  });
  await createNotification(
    from: me,
    toUid: other.uid,
    type: 'follow',
    text: '${me.name} started following you',
  );
}

Future<void> unfollowUser(String me, String other) =>
    db.collection('follows').doc('${me}_$other').delete();

Future<void> setCloseFriend(String me, String other, bool close) async {
  final ref = db.collection('closeFriends').doc('${me}_$other');
  if (close) {
    await ref.set({
     'ownerUid': me,
     'friendUid': other,
     'pairId': convIdFor(me, other),
     'createdAt': FieldValue.serverTimestamp(),
    });
  } else {
    await ref.delete();
  }
}

String formatCount(int n) {
  if (n < 1000) return '$n';
  String trim(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
  if (n < 1000000) return '${trim(n / 1000)}K';
  if (n < 1000000000) return '${trim(n / 1000000)}M';
  return '${trim(n / 1000000000)}B';
}

String timeLabel(Timestamp? ts) {
  if (ts == null) return '';
  final t = ts.toDate();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  String hm() {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m ${t.hour >= 12 ? 'PM' : 'AM'}';
  }

  if (day == today) return hm();
  if (today.difference(day).inDays == 1) return 'Yesterday';
  return '${t.day}/${t.month}/${t.year % 100}';
}

/// WhatsApp-style ticks: 1 = sent to server, 2 grey = delivered to
/// receiver phone, 2 blue = seen. Pending (no server time) = clock.
class TickIcon extends StatelessWidget {
  final bool pending;
  final bool delivered;
  final bool blue;
  final double size;
  const TickIcon(
      {super.key,
      this.pending = false,
      this.delivered = false,
      this.blue = false,
      this.size = 15});
  @override
  Widget build(BuildContext context) {
    if (pending) {
      return Icon(CupertinoIcons.clock, size: size - 2, color: textDim);
    }
    final color = blue ? const Color(0xFF53BDEB) : textDim;
    if (!delivered && !blue) {
      return Icon(CupertinoIcons.checkmark, size: size, color: color);
    }
    return SizedBox(
      width: size + 5,
      height: size,
      child: Stack(children: [
        Positioned(
            left: 0,
            child: Icon(CupertinoIcons.checkmark, size: size, color: color)),
        Positioned(
            left: 5,
            child: Icon(CupertinoIcons.checkmark, size: size, color: color)),
      ]),
    );
  }
}

String lastSeenLabel(AppUser u) {
  if (presenceHiddenFromMe(u.uid)) return '';
  if (u.online) return 'Online';
  if (u.lastSeen == null) return 'Offline';
  return 'Last seen ${timeLabel(u.lastSeen)}';
}


/// Where a picked image will be used; decides the crop aspect options.
enum ImageCropKind { post, story, profile, group, chat }

/// Custom 4:5 preset (Instagram portrait post ratio).
class _CropPreset4x5 implements CropAspectRatioPresetData {
  const _CropPreset4x5();
  @override
  (int, int)? get data => (4, 5);
  @override
  String get name => '4:5';
}

/// Custom 9:16 preset (full-screen story ratio).
class _CropPreset9x16 implements CropAspectRatioPresetData {
  const _CropPreset9x16();
  @override
  (int, int)? get data => (9, 16);
  @override
  String get name => '9:16';
}

/// Show the native crop editor (uCrop) for the image at [path].
/// Returns the cropped file path, or null if the user cancelled the crop.
/// [presets] are the aspect options in the crop menu; [aspectRatio] locks
/// the crop box to one ratio; [circle] shows a circular crop frame.
Future<String?> cropImage(
  String path, {
  required List<CropAspectRatioPresetData> presets,
  CropAspectRatioPreset initPreset = CropAspectRatioPreset.original,
  CropAspectRatio? aspectRatio,
  bool circle = false,
  bool lockAspectRatio = true,
  bool hideBottomControls = false,
  String title = 'Crop photo',
  int maxWidth = 1600,
  int maxHeight = 1600,
}) async {
  CroppedFile? cropped;
  try {
    cropped = await ImageCropper().cropImage(
      sourcePath: path,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      aspectRatio: aspectRatio,
      compressQuality: 90,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: title,
          toolbarColor: card,
          toolbarWidgetColor: textMain,
          backgroundColor: bg,
          activeControlsWidgetColor: purple,
          dimmedLayerColor: const Color(0xB30B0E1A),
          cropFrameColor: purple,
          cropGridColor: const Color(0x66F4F6FF),
          initAspectRatio: initPreset,
          lockAspectRatio: lockAspectRatio,
          hideBottomControls: hideBottomControls,
          aspectRatioPresets: presets,
          cropStyle: circle ? CropStyle.circle : CropStyle.rectangle,
        ),
      ],
    );
  } catch (_) {
    throw Exception('Could not open the crop editor. Please try again.');
  }
  return cropped?.path;
}

/// Pick an image from the gallery, crop it for [kind], then upload the
/// cropped image to R2 via the Worker. Returns the public URL, or null if
/// the user cancelled the picker or the crop. Throws with a user-friendly
/// message on upload failure.
Future<String?> pickAndUploadImage(
    {ImageCropKind kind = ImageCropKind.chat,
    ImageSource source = ImageSource.gallery,
    void Function(double progress)? onProgress}) async {
  final saver = prefBool('dataSaver', def: false);
  final picked = await ImagePicker().pickImage(
    source: source,
    imageQuality: saver ? 62 : 92,
    maxWidth: saver ? 1080 : 2048,
  );
  if (picked == null) return null;
  final croppedPath = switch (kind) {
    ImageCropKind.post => await cropImage(
        picked.path,
        presets: const [
          CropAspectRatioPreset.square,
          _CropPreset4x5(),
          CropAspectRatioPreset.original,
        ],
        initPreset: CropAspectRatioPreset.square,
        title: 'Crop post photo',
      ),
    ImageCropKind.story => await cropImage(
        picked.path,
        presets: const [_CropPreset9x16()],
        aspectRatio: CropAspectRatio(ratioX: 9, ratioY: 16),
        hideBottomControls: true,
        title: 'Crop story photo',
        maxWidth: 1080,
        maxHeight: 1920,
      ),
    ImageCropKind.profile => await cropImage(
        picked.path,
        presets: const [CropAspectRatioPreset.square],
        aspectRatio: CropAspectRatio(ratioX: 1, ratioY: 1),
        circle: true,
        hideBottomControls: true,
        title: 'Crop profile photo',
        maxWidth: 800,
        maxHeight: 800,
      ),
    ImageCropKind.group => await cropImage(
        picked.path,
        presets: const [CropAspectRatioPreset.square],
        aspectRatio: CropAspectRatio(ratioX: 1, ratioY: 1),
        hideBottomControls: true,
        title: 'Crop group photo',
        maxWidth: 800,
        maxHeight: 800,
      ),
    ImageCropKind.chat => await cropImage(
        picked.path,
        presets: const [
          CropAspectRatioPreset.original,
          CropAspectRatioPreset.square,
          _CropPreset4x5(),
        ],
        initPreset: CropAspectRatioPreset.original,
        lockAspectRatio: false,
        title: 'Crop photo',
      ),
  };
  if (croppedPath == null) return null;
  final bytes = await File(croppedPath).readAsBytes();
  return uploadBytes(bytes, 'image/jpeg', onProgress: onProgress);
}


class ImageViewerPage extends StatelessWidget {
  final String url;
  const ImageViewerPage({super.key, required this.url});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.arrow_down_circle_fill),
            tooltip: 'Download to gallery',
            onPressed: () => downloadMedia(context, url),
          ),
        ],
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.8,
          maxScale: 4,
          child: Image.network(
            url,
            fit: BoxFit.contain,
            loadingBuilder: (_, child, progress) => progress == null
                ? child
                : const Padding(
                    padding: EdgeInsets.all(40),
                    child: CircularProgressIndicator(color: purple),
                  ),
            errorBuilder: (_, __, ___) => Icon(CupertinoIcons.photo,
                color: textDim, size: 64),
          ),
        ),
      ),
    );
  }
}

void showToast(BuildContext context, String msg, {bool error = false}) {
  if (error) msg = friendlyError(msg);
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Row(
        children: [
          Icon(error ? CupertinoIcons.exclamationmark_circle_fill
                     : CupertinoIcons.checkmark_circle_fill,
              color: error ? const Color(0xFFFF6B6B) : const Color(0xFF34D399),
              size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: TextStyle(color: textMain))),
        ],
      ),
      backgroundColor: card2,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      margin: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      duration: const Duration(milliseconds: 2600),
    ),
  );
}

Future<bool> confirmDialog(BuildContext context, String title, String body,
        {String action = 'OK', bool destructive = false}) =>
    lumiConfirm(context, title, body,
        action: action, destructive: destructive);

// ---------------------------------------------------------------------------
// Badge + avatar widgets
// ---------------------------------------------------------------------------

class BadgePill extends StatelessWidget {
  final String badge;
  final bool showName;
  final bool iconOnly;
  const BadgePill(
      {super.key,
      required this.badge,
      this.showName = false,
      this.iconOnly = false});

  @override
  Widget build(BuildContext context) {
    final (label, icon, colors) = switch (badge) {
     'developer' => ('Developer', Icons.workspace_premium,
          const [Color(0xFFFFE29A), Color(0xFFF5C542), Color(0xFFB8860B)]),
     'moderator' => ('Moderator', CupertinoIcons.shield_fill,
          const [Color(0xFF93C5FD), Color(0xFF4F8CFF), Color(0xFF1D4ED8)]),
     'vip' => ('VIP', Icons.diamond,
          const [Color(0xFF99F6E4), Color(0xFF2DD4BF), Color(0xFF0F766E)]),
     'premium' => ('Premium', CupertinoIcons.star_fill,
          const [Color(0xFFDDD6FE), Color(0xFFA78BFA), Color(0xFF7C3AED)]),
     'verified' => ('Verified', CupertinoIcons.checkmark_seal_fill,
          const [Color(0xFFBAE6FD), Color(0xFF38BDF8), Color(0xFF0369A1)]),
      _ => ('', CupertinoIcons.circle, const [Colors.transparent]),
    };
    if (label.isEmpty) return const SizedBox.shrink();
    // Icon-only by default; Developer keeps its name where there is room.
    // Compact rows (chat header/list) force iconOnly so the badge label
    // can never crowd out the person's name. Admin may grant any badge
    // "with name" (users.showBadgeName).
    final withName = !iconOnly && (badge == 'developer' || showName);
    final fg = badge == 'developer' ? const Color(0xFF3A2A00) : Colors.white;
    return Tooltip(
      message: label,
      child: Container(
        padding: withName
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 3)
            : const EdgeInsets.all(3.5),
        decoration: BoxDecoration(
          gradient: LinearGradient(
              colors: colors,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
          boxShadow: [
            BoxShadow(
                color: colors[1].withValues(alpha: 0.45),
                blurRadius: 8,
                offset: const Offset(0, 2)),
          ],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: withName ? 12 : 13, color: fg),
          if (withName)...[
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w800, color: fg)),
          ],
        ]),
      ),
    );
  }
}

class Avatar extends StatelessWidget {
  final AppUser user;
  final double size;
  const Avatar({super.key, required this.user, this.size = 54});

  @override
  Widget build(BuildContext context) {
    final initial = user.name.isNotEmpty ? user.name[0].toUpperCase() : '?';
    return ValueListenableBuilder<Set<String>>(
      valueListenable: blockedEitherUids,
      builder: (context, blocked, _) => Stack(
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(colors: [purple, purple2]),
            image: user.photoUrl.isNotEmpty
                ? DecorationImage(
                    image: NetworkImage(user.photoUrl), fit: BoxFit.cover)
                : null,
          ),
          alignment: Alignment.center,
          child: user.photoUrl.isEmpty
              ? Text(initial,
                  style: TextStyle(
                      fontSize: size * 0.42,
                      fontWeight: FontWeight.w700,
                      color: Colors.white))
              : null,
        ),
        if (user.online &&
            prefBool('showOnlineDot') &&
            !blocked.contains(user.uid))
          Positioned(
            right: 1,
            bottom: 1,
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: const Color(0xFF22C55E),
                shape: BoxShape.circle,
                border: Border.all(color: bg, width: 2.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class NameWithBadge extends StatelessWidget {
  final AppUser user;
  final double fontSize;

  /// Compact rows (chat header, chat list): badge is a small icon chip
  /// only, so the display name always stays visible first.
  final bool compact;
  const NameWithBadge(
      {super.key,
      required this.user,
      this.fontSize = 17,
      this.compact = false});

  @override
  Widget build(BuildContext context) {
    // Real display name first; never let a badge label or an empty name
    // field replace it.
    final displayName = user.name.trim().isNotEmpty
        ? user.name.trim()
        : (user.username.trim().isNotEmpty ? user.username.trim() : 'User');
    final hasBadge = user.badge != 'none';
    final badgeWithName = hasBadge &&
        !compact &&
        (user.badge == 'developer' || user.showBadgeName);
    // Reserve room for the badge up front. The old Flexible-inside-a-
    // shrink-wrapped Row collapsed the name text to zero width in the
    // chat header, leaving only the "Developer" pill on screen.
    final badgeReserve = !hasBadge ? 0.0 : (badgeWithName ? 112.0 : 34.0);
    return LayoutBuilder(builder: (context, constraints) {
      final double nameMaxWidth = constraints.hasBoundedWidth
          ? math.max(48.0, constraints.maxWidth - badgeReserve)
          : double.infinity;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: nameMaxWidth),
            child: Text(displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w700,
                    color: textMain)),
          ),
          if (hasBadge) ...[
            const SizedBox(width: 7),
            BadgePill(
                badge: user.badge,
                showName: user.showBadgeName,
                iconOnly: compact),
          ],
        ],
      );
    });
  }
}

InputDecoration inputDeco(String label, IconData icon) => InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: textDim),
      prefixIcon: Icon(icon, color: purple, size: 20),
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: lumiBorder)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: const BorderSide(color: purple, width: 1.4)),
    );

class GradientButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool loading;
  const GradientButton(
      {super.key, required this.label, required this.onTap, this.loading = false});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: loading ? null : onTap,
      child: Container(
        height: 54,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [accentColors.$1, accentColors.$2]),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
                color: accentColors.$1.withValues(alpha: 0.4),
                blurRadius: 18,
                offset: const Offset(0, 8)),
          ],
        ),
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2.4, color: Colors.white))
            : Text(label,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Auth gate + presence
// ---------------------------------------------------------------------------

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  String? _presenceUid;
  bool? _lastPresenceOnline;
  String? _lastPresenceUid;
  DateTime? _lastPresenceWrite;
  bool _updateDismissed = false;
  bool _pinVerified = false;
  String? _hooksUid;
  String? _sessionReadyUid;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sessionSub;

  /// Live remote-logout watch: if this device's session is revoked
  /// from another device, sign out immediately.
  void _watchSession(String uid) {
    _sessionSub?.cancel();
    _sessionReadyUid = null;
    () async {
      final deviceId = await lumiDeviceId();
      if (!mounted || auth.currentUser?.uid != uid) return;
      _sessionSub = db
          .collection('users')
          .doc(uid)
          .collection('sessions')
          .doc(deviceId)
          .snapshots()
          .listen((snap) {
        if (snap.data()?['revoked'] == true &&
            _sessionReadyUid == uid &&
            auth.currentUser?.uid == uid) {
          lumiSignOut();
        }
      });
    }();
  }

  Future<void> _sessionHooks(AppUser me, Map<String, dynamic> cfg) async {
    if (_hooksUid == me.uid) return;
    _hooksUid = me.uid;
    // Device session + login alert; remotely logged out -> sign out.
    final fresh = justSignedInFresh;
    justSignedInFresh = false;
    final ok = await registerSession(me, freshLogin: fresh);
    if (!ok) {
      await lumiSignOut();
      return;
    }
    _sessionReadyUid = me.uid;
    // Login activity (once per app session).
    try {
      await db.collection('loginActivity').add({
       'uid': me.uid,
       'device': await lumiDeviceModel(),
       'at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
    backfillProfile(me);
    sendDueScheduledMessages(me);
    // Welcome message from admin config, shown once per message text.
    final welcome = (cfg['welcomeMessage'] ?? '').toString();
    if (welcome.isNotEmpty &&
        prefString('welcomeSeen') != welcome &&
        mounted) {
      await setPref('welcomeSeen', welcome);
      if (mounted) {
        await lumiDialog<void>(context,
            title: 'Welcome to Lumi Chat',
            subtitle: welcome,
            child: const SizedBox.shrink(),
            actions: [
              lumiActionBtn('Got it', () => Navigator.pop(context)),
            ]);
      }
    }
  }
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _sessionSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _presence(bool online) async {
    final u = auth.currentUser;
    if (u == null) return;
    // Throttle: repeated same-state writes (resumed firing again, the
    // login hook + lifecycle both saying "online") at most 1/minute.
    // A genuine online<->offline change always writes immediately, so
    // backgrounding never leaves a stale "Online" behind.
    final now = DateTime.now();
    if (_lastPresenceUid == u.uid &&
        _lastPresenceOnline == online &&
        _lastPresenceWrite != null &&
        now.difference(_lastPresenceWrite!) <
            const Duration(minutes: 1)) {
      return;
    }
    _lastPresenceUid = u.uid;
    _lastPresenceOnline = online;
    _lastPresenceWrite = now;
    try {
      await db.collection('users').doc(u.uid).update({
       'online': online && prefBool('activityStatus'),
        if (prefBool('lastSeenPrivacy'))
         'lastSeen': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Only on an actual foreground/background change: inactive->paused
    //->hidden and repeated resumed events write nothing.
    final online = state == AppLifecycleState.resumed;
    if (online == _lastPresenceOnline &&
        _lastPresenceUid == auth.currentUser?.uid) {
      return;
    }
    _presence(online);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: auth.authStateChanges(),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator(color: purple)));
        }
        final user = snap.data;
        if (user == null) {
          _hooksUid = null;
          _presenceUid = null;
          _lastPresenceOnline = null;
          _lastPresenceUid = null;
          _lastPresenceWrite = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            navigatorKey.currentState?.popUntil((r) => r.isFirst);
          });
          return const LoginPage();
        }
        if (_presenceUid != user.uid) {
          _presenceUid = user.uid;
          _presence(true);
          saveFcmToken(user.uid);
          watchBlockedMe(user.uid);
          _watchSession(user.uid);
        }
        return StreamBuilder<AppUser?>(
          stream: userStream(user.uid),
          builder: (context, s2) {
            final me = s2.data;
            if (me == null) {
              if (s2.connectionState == ConnectionState.waiting) {
                return const Scaffold(
                    body: Center(
                        child: CircularProgressIndicator(color: purple)));
              }
              // Signed in but profile doc missing (interrupted signup).
              return CompleteProfilePage(user: user);
            }
            if (me.banned) return BannedPage(me: me);
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: configStream(),
              builder: (context, cs) {
                final cfg = cs.data?.data() ?? <String, dynamic>{};
                WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _sessionHooks(me, cfg));
                final pinHashSaved = prefString('twoStepPinHash');
                if (pinHashSaved.isNotEmpty && !_pinVerified) {
                  return TwoStepPinPage(
                    me: me,
                    onVerified: () => setState(() => _pinVerified = true),
                  );
                }
                final maintenance = cfg['maintenance'] == true;
                if (maintenance && !me.isAdmin) {
                  return MaintenancePage(
                      message: (cfg['maintenanceMessage'] ??
                             'The app is under maintenance. Please check back soon.')
                         .toString());
                }
                final latest =
                    (cfg['latestVersionCode'] as num?)?.toInt() ?? 0;
                final minV = (cfg['minVersionCode'] as num?)?.toInt() ?? 0;
                // Dismissed version is remembered: tapping Later for
                // vN never prompts again for vN (only a newer one).
                final dismissedFor =
                    (appPrefs.value['updateDismissedFor'] as num?)?.toInt() ??
                        0;
                if (updateAvailable(cfg) &&
                    (cfg['forceUpdate'] == true ||
                        minV > realVersionCode ||
                        latest > dismissedFor)) {
                  final forced =
                      cfg['forceUpdate'] == true || minV > realVersionCode;
                  return UpdatePage(
                    forced: forced,
                    message: (cfg['updateMessage'] ??
                           'A new version is available. Please update.')
                       .toString(),
                    url: (cfg['updateUrl'] ?? '').toString(),
                    onLater: forced
                        ? null
                        : () {
                            setPref('updateDismissedFor', latest);
                            setState(() => _updateDismissed = true);
                          },
                    dismissed: _updateDismissed,
                    child: IncomingCallWatcher(me: me, child: HomePage(me: me)),
                  );
                }
                return IncomingCallWatcher(me: me, child: HomePage(me: me));
              },
            );
          },
        );
      },
    );
  }
}

class CompleteProfilePage extends StatefulWidget {
  final User user;
  const CompleteProfilePage({super.key, required this.user});
  @override
  State<CompleteProfilePage> createState() => _CompleteProfilePageState();
}

class _CompleteProfilePageState extends State<CompleteProfilePage> {
  final nameC = TextEditingController();
  final userC = TextEditingController();
  bool busy = false;

  Future<void> _save() async {
    final name = nameC.text.trim();
    final username = userC.text.trim().toLowerCase();
    if (name.isEmpty || username.length < 3) {
      showToast(context, 'Enter your name and a username of at least 3 characters',
          error: true);
      return;
    }
    if (!RegExp(r'^[a-z0-9_.]+$').hasMatch(username)) {
      showToast(context,
         'Username can only contain lowercase letters, numbers, _ and.',
          error: true);
      return;
    }
    setState(() => busy = true);
    justSignedInFresh = true;
    try {
      final taken = await db
         .collection('users')
         .where('username', isEqualTo: username)
         .limit(1)
         .get();
      if (taken.docs.isNotEmpty) {
        throw 'This username is already taken';
      }
      final email = widget.user.email ?? '';
      await db.collection('users').doc(widget.user.uid).set({
       'name': name,
       'username': username,
       'email': email,
       'bio': '',
       'photoUrl': '',
       'songTitle': '',
       'songUrl': '',
       'badge': 'none',
       'role': 'user',
       'banned': false,
       'online': true,
       'lastSeen': FieldValue.serverTimestamp(),
       'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 40),
              Text('Complete your profile',
                  style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: textMain)),
              const SizedBox(height: 8),
              Text('Your account is ready. Now choose your name and username.',
                  style: TextStyle(color: textDim)),
              const SizedBox(height: 28),
              TextField(
                  controller: nameC,
                  style: TextStyle(color: textMain),
                  decoration: inputDeco('Full name', CupertinoIcons.person)),
              const SizedBox(height: 16),
              TextField(
                  controller: userC,
                  style: TextStyle(color: textMain),
                  decoration: inputDeco('Username', CupertinoIcons.at)),
              const SizedBox(height: 24),
              GradientButton(
                  label: busy ? 'Please wait...' : 'Save and continue',
                  onTap: busy ? () {} : _save),
              const SizedBox(height: 16),
              Center(
                child: TextButton(
                  onPressed: () => lumiSignOut(),
                  child: const Text('Log out',
                      style: TextStyle(color: purple)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MaintenancePage extends StatelessWidget {
  final String message;
  const MaintenancePage({super.key, required this.message});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(CupertinoIcons.wrench_fill, size: 72, color: purple),
            const SizedBox(height: 20),
            Text('Maintenance',
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: textMain)),
            const SizedBox(height: 10),
            Text(message,
                textAlign: TextAlign.center,
                style: TextStyle(color: textDim, height: 1.5)),
          ]),
        ),
      ),
    );
  }
}

class UpdatePage extends StatefulWidget {
  final bool forced;
  final String message;
  final String url;
  final VoidCallback? onLater;
  final bool dismissed;
  final Widget child;
  const UpdatePage(
      {super.key,
      required this.forced,
      required this.message,
      required this.url,
      required this.onLater,
      required this.dismissed,
      required this.child});
  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  double? progress;
  String status = '';

  Future<void> _downloadAndInstall() async {
    final url = widget.url.trim();
    if (url.isEmpty) {
      showToast(context, 'Update link is not set by admin yet', error: true);
      return;
    }
    // Non-APK links (store/page) open in the browser as before.
    if (!url.toLowerCase().contains('.apk')) {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      return;
    }
    setState(() {
      progress = 0;
      status = 'Downloading update...';
    });
    try {
      final req = http.Request('GET', Uri.parse(url));
      final streamed = await req.send().timeout(const Duration(minutes: 5));
      if (streamed.statusCode != 200) {
        throw Exception('Download failed (${streamed.statusCode})');
      }
      final total = streamed.contentLength ?? 0;
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/lumi-update.apk');
      final sink = file.openWrite();
      var received = 0;
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (mounted && total > 0) {
          setState(() {
            progress = received / total;
            status =
               'Downloading... ${fmtBytes(received)} / ${fmtBytes(total)}';
          });
        }
      }
      await sink.close();
      if (!mounted) return;
      setState(() {
        progress = 1;
        status = 'Download complete — opening installer...';
      });
      final result = await OpenFilex.open(file.path,
          type: 'application/vnd.android.package-archive');
      if (result.type != ResultType.done && mounted) {
        // Fallback: browser download.
        await launchUrl(Uri.parse(url),
            mode: LaunchMode.externalApplication);
        showToast(context,
           'Installer could not open here — opened download in browser. Allow "install unknown apps" for Lumi Chat if asked.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          progress = null;
          status = '';
        });
        showToast(context, e.toString(), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.forced && widget.dismissed) return widget.child;
    final p = progress;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                gradient:
                    LinearGradient(colors: [accentColors.$1, accentColors.$2]),
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                      color: accentColors.$1.withValues(alpha: 0.4),
                      blurRadius: 30,
                      offset: const Offset(0, 14)),
                ],
              ),
              child: const Icon(CupertinoIcons.arrow_down_circle_fill,
                  size: 50, color: Colors.white),
            ),
            const SizedBox(height: 24),
            Text('Update available',
                style: TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w900,
                    color: textMain)),
            const SizedBox(height: 10),
            Text(widget.message,
                textAlign: TextAlign.center,
                style: TextStyle(color: textDim, height: 1.5)),
            if (p != null)...[
              const SizedBox(height: 26),
              Row(children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: p <= 0 ? null : p,
                      minHeight: 11,
                      backgroundColor: card2,
                      valueColor:
                          AlwaysStoppedAnimation<Color>(accentColors.$1),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text('${(p * 100).round()}%',
                    style: TextStyle(
                        color: accentColors.$1,
                        fontSize: 17,
                        fontWeight: FontWeight.w900)),
              ]),
              const SizedBox(height: 10),
              Text(status,
                  style: TextStyle(color: textDim, fontSize: 13)),
            ],
            const SizedBox(height: 26),
            GradientButton(
              label: p == null
                  ? 'Download & install update'
                  : p >= 1
                      ? 'Opening installer...'
                      : 'Downloading... ${(p * 100).round()}%',
              onTap: p == null ? _downloadAndInstall : () {},
            ),
            if (!widget.forced && p == null)...[
              const SizedBox(height: 12),
              TextButton(
                  onPressed: widget.onLater,
                  child: Text('Later',
                      style: TextStyle(color: textDim))),
            ],
          ]),
        ),
      ),
    );
  }
}

class BannedPage extends StatefulWidget {
  final AppUser me;
  const BannedPage({super.key, required this.me});
  @override
  State<BannedPage> createState() => _BannedPageState();
}

class _BannedPageState extends State<BannedPage> {
  final appealC = TextEditingController();
  bool busy = false;

  Future<void> _submitAppeal() async {
    if (appealC.text.trim().length < 10) {
      showToast(context, 'Please write at least 10 characters', error: true);
      return;
    }
    setState(() => busy = true);
    try {
      await db.collection('appeals').doc(widget.me.uid).set({
       'uid': widget.me.uid,
       'name': widget.me.name,
       'username': widget.me.username,
       'text': appealC.text.trim(),
       'status': 'pending',
       'createdAt': FieldValue.serverTimestamp(),
      });
      await notifyAdmins(widget.me, 'appeal',
         'Ban appeal from ${widget.me.name} (@${widget.me.username}): ${appealC.text.trim()}',
          targetId: widget.me.uid);
      if (mounted) showToast(context, 'Appeal submitted');
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString().replaceFirst('Exception: ', ''),
            error: true);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(32),
          children: [
            const SizedBox(height: 30),
            const Center(
              child: Icon(CupertinoIcons.nosign,
                  size: 72, color: Color(0xFFFF6B6B)),
            ),
            const SizedBox(height: 20),
            Center(
              child: Text('Account banned',
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: textMain)),
            ),
            const SizedBox(height: 10),
            Text('Your account has been banned by an admin.',
                textAlign: TextAlign.center,
                style: TextStyle(color: textDim, height: 1.5)),
            if (me.banReason.isNotEmpty)...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: card, borderRadius: BorderRadius.circular(18)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Reason',
                          style: TextStyle(
                              color: textDim,
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 5),
                      Text(me.banReason,
                          style: TextStyle(
                              color: textMain, height: 1.45)),
                    ]),
              ),
            ],
            const SizedBox(height: 26),
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: db.collection('appeals').doc(me.uid).snapshots(),
              builder: (context, snap) {
                if (snap.data?.exists ?? false) {
                  return Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                        color: card,
                        borderRadius: BorderRadius.circular(18)),
                    child: Row(children: [
                      Icon(CupertinoIcons.clock_fill, color: purple),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                           'Your appeal is pending review by an admin.',
                            style: TextStyle(color: textMain, height: 1.45)),
                      ),
                    ]),
                  );
                }
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Appeal this decision',
                          style: TextStyle(
                              color: textMain,
                              fontSize: 17,
                              fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Text(
                         'Explain why you believe this ban should be lifted.',
                          style: TextStyle(color: textDim, height: 1.45)),
                      const SizedBox(height: 14),
                      TextField(
                        controller: appealC,
                        maxLines: 5,
                        style: TextStyle(color: textMain),
                        decoration: InputDecoration(
                          hintText: 'Write your appeal...',
                          hintStyle: TextStyle(color: textDim),
                          filled: true,
                          fillColor: card,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: BorderSide.none),
                          focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: const BorderSide(
                                  color: purple, width: 1.4)),
                        ),
                      ),
                      const SizedBox(height: 16),
                      GradientButton(
                          label: busy ? 'Submitting...' : 'Submit appeal',
                          loading: busy,
                          onTap: _submitAppeal),
                    ]);
              },
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () => lumiSignOut(),
              child: Container(
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: card, borderRadius: BorderRadius.circular(18)),
                child: const Text('Log out',
                    style: TextStyle(
                        color: Color(0xFFFF6B6B),
                        fontWeight: FontWeight.w700,
                        fontSize: 16)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Login / Sign up
// ---------------------------------------------------------------------------

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  @override
  void initState() {
    super.initState();
    if (pendingLoginEmail != null) {
      emailC.text = pendingLoginEmail!;
      pendingLoginEmail = null;
    }
  }

  bool signup = false;
  bool busy = false;
  bool saveDevice = false;
  final nameC = TextEditingController();
  final userC = TextEditingController();
  final emailC = TextEditingController();
  final passC = TextEditingController();

  @override
  void dispose() {
    nameC.dispose();
    userC.dispose();
    emailC.dispose();
    passC.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = emailC.text.trim();
    final pass = passC.text;
    if (email.isEmpty || pass.length < 6) {
      showToast(context, 'Enter your email and a password of at least 6 characters',
          error: true);
      return;
    }
    setState(() => busy = true);
    try {
      if (signup) {
        if (!await featureEnabled('flagSignup')) {
          throw 'New signups are temporarily closed by the admin.';
        }
        final name = nameC.text.trim();
        final username = userC.text.trim().toLowerCase();
        if (name.isEmpty || username.length < 3) {
          throw 'Enter your name and a username of at least 3 characters';
        }
        if (!RegExp(r'^[a-z0-9_.]+$').hasMatch(username)) {
          throw 'Username can only contain lowercase letters, numbers, _ and.';
        }
        UserCredential cred;
        try {
          cred = await auth.createUserWithEmailAndPassword(
              email: email, password: pass);
        } on FirebaseAuthException catch (e) {
          if (e.code != 'email-already-in-use') rethrow;
          // Auth account exists but profile may be missing (earlier failed
          // signup) - sign in and finish creating the profile below.
          cred = await auth.signInWithEmailAndPassword(
              email: email, password: pass);
        }
        final existing =
            await db.collection('users').doc(cred.user!.uid).get();
        if (!existing.exists) {
          final taken = await db
             .collection('users')
             .where('username', isEqualTo: username)
             .limit(1)
             .get();
          if (taken.docs.isNotEmpty) {
            throw 'This username is already taken';
          }
        }
        rememberAccountEmail(email);
        if (saveDevice) await saveAccountOnDevice(email, pass);
        if (!existing.exists) {
          await db.collection('users').doc(cred.user!.uid).set({
         'name': name,
         'username': username,
         'email': email,
         'bio': '',
         'photoUrl': '',
         'songTitle': '',
         'songUrl': '',
         'badge': 'none',
         'role': 'user',
         'banned': false,
         'online': true,
         'lastSeen': FieldValue.serverTimestamp(),
           'createdAt': FieldValue.serverTimestamp(),
          });
        }
      } else {
        await auth.signInWithEmailAndPassword(email: email, password: pass);
        rememberAccountEmail(email);
        if (saveDevice) await saveAccountOnDevice(email, pass);
      }
    } on FirebaseAuthException catch (e) {
      justSignedInFresh = false;
      if (mounted) {
        showToast(context, e.message ?? 'Login failed', error: true);
      }
    } catch (e) {
      justSignedInFresh = false;
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool _showPass = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
        // Premium gradient backdrop with soft glows.
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [card2, bg, card2],
            ),
          ),
        ),
        Positioned(
          top: -70,
          right: -50,
          child: Container(
            width: 230,
            height: 230,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                purple.withValues(alpha: 0.5),
                Colors.transparent,
              ]),
            ),
          ),
        ),
        Positioned(
          bottom: -90,
          left: -60,
          child: Container(
            width: 260,
            height: 260,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                const Color(0xFFEC4899).withValues(alpha: 0.35),
                Colors.transparent,
              ]),
            ),
          ),
        ),
        SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(26, 44, 26, 28),
            children: [
              Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.7, end: 1),
                  duration: const Duration(milliseconds: 650),
                  curve: Curves.elasticOut,
                  builder: (_, v, child) =>
                      Transform.scale(scale: v, child: child),
                  child: Container(
                    width: 92,
                    height: 92,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [
                        purple,
                        purple2,
                      ], begin: Alignment.topLeft, end: Alignment.bottomRight),
                      borderRadius: BorderRadius.circular(30),
                      boxShadow: [
                        BoxShadow(
                            color: purple.withValues(alpha: 0.55),
                            blurRadius: 34,
                            offset: const Offset(0, 14)),
                      ],
                    ),
                    child: const Icon(CupertinoIcons.chat_bubble_2_fill,
                        color: Colors.white, size: 46),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Center(
                child: Text('Lumi Chat',
                    style: TextStyle(
                        fontSize: 38,
                        fontWeight: FontWeight.w900,
                        color: textMain,
                        letterSpacing: 0.4)),
              ),
              const SizedBox(height: 6),
              Center(
                child: Text(
                    signup
                        ? 'Create your account and start glowing'
                        : 'Welcome back — your people missed you',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: textDim, fontSize: 14.5)),
              ),
              const SizedBox(height: 30),
              // Glass card
              ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: card.withValues(alpha: lumiDark ? 0.55 : 0.94),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: lumiBorder),
                      boxShadow: [
                        BoxShadow(
                            color: purple.withValues(alpha: 0.14),
                            blurRadius: 28,
                            offset: const Offset(0, 12)),
                      ],
                    ),
                    child: Column(children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 280),
                        child: signup
                            ? Column(
                                key: const ValueKey('signup'),
                                children: [
                                  TextField(
                                      controller: nameC,
                                      style:
                                          TextStyle(color: textMain),
                                      decoration: inputDeco('Full name',
                                          CupertinoIcons.person)),
                                  const SizedBox(height: 14),
                                  TextField(
                                      controller: userC,
                                      style:
                                          TextStyle(color: textMain),
                                      decoration: inputDeco('Username',
                                          CupertinoIcons.at)),
                                  const SizedBox(height: 14),
                                ],
                              )
                            : const SizedBox(
                                key: ValueKey('login'), height: 0),
                      ),
                      TextField(
                          controller: emailC,
                          keyboardType: TextInputType.emailAddress,
                          style: TextStyle(color: textMain),
                          decoration:
                              inputDeco('Email', CupertinoIcons.mail)),
                      const SizedBox(height: 14),
                      TextField(
                        controller: passC,
                        obscureText: !_showPass,
                        style: TextStyle(color: textMain),
                        decoration: inputDeco(
                               'Password', CupertinoIcons.lock)
                           .copyWith(
                          suffixIcon: IconButton(
                            icon: Icon(
                                _showPass
                                    ? CupertinoIcons.eye_slash
                                    : CupertinoIcons.eye,
                                color: textDim,
                                size: 20),
                            onPressed: () =>
                                setState(() => _showPass = !_showPass),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      GestureDetector(
                        onTap: () =>
                            setState(() => saveDevice = !saveDevice),
                        behavior: HitTestBehavior.opaque,
                        child: Row(children: [
                          Icon(
                              saveDevice
                                  ? CupertinoIcons.checkmark_square_fill
                                  : CupertinoIcons.square,
                              color: saveDevice ? purple : textDim,
                              size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                                'Save this device - switch accounts '
                                'without a password',
                                style: TextStyle(
                                    color: textDim, fontSize: 13)),
                          ),
                        ]),
                      ),
                      const SizedBox(height: 22),
                      GradientButton(
                          label: signup ? 'Create account' : 'Log in',
                          loading: busy,
                          onTap: _submit),
                    ]),
                  ),
                ),
              ),
              if (!signup)
                FutureBuilder<List<SavedAccount>>(
                  future: savedAccounts(),
                  builder: (context, snap) {
                    final accounts = snap.data ?? [];
                    if (accounts.isEmpty) return const SizedBox.shrink();
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 26),
                          Text('Saved on this device',
                              style: TextStyle(
                                  color: textMain,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800)),
                          const SizedBox(height: 12),
                          for (final a in accounts)
                            Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              decoration: BoxDecoration(
                                  color: card,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                      color: lumiBorder)),
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: card2,
                                  backgroundImage: a.photoUrl.isNotEmpty
                                      ? NetworkImage(a.photoUrl)
                                      : null,
                                  child: a.photoUrl.isEmpty
                                      ? const Icon(
                                          CupertinoIcons.person_fill,
                                          color: purple)
                                      : null,
                                ),
                                title: Text(
                                    a.name.isNotEmpty ? a.name : a.email,
                                    style:
                                        TextStyle(color: textMain)),
                                subtitle: Text(
                                    a.username.isNotEmpty
                                        ? '@${a.username}'
                                        : a.email,
                                    style:
                                        TextStyle(color: textDim)),
                                trailing: IconButton(
                                  icon: Icon(
                                      CupertinoIcons.trash_fill,
                                      color: textDim,
                                      size: 19),
                                  tooltip: 'Remove saved account',
                                  onPressed: () async {
                                    final ok = await lumiConfirm(
                                        context,
                                        'Remove saved account?',
                                        '${a.email} will need its '
                                            'password next time.',
                                        action: 'Remove',
                                        destructive: true);
                                    if (ok) {
                                      await removeSavedAccount(a.email);
                                      if (mounted) setState(() {});
                                    }
                                  },
                                ),
                                onTap: busy
                                    ? null
                                    : () async {
                                        setState(() => busy = true);
                                        justSignedInFresh = true;
                                        try {
                                          await auth
                                              .signInWithEmailAndPassword(
                                                  email: a.email,
                                                  password: a.password);
                                        } catch (e) {
                                          justSignedInFresh = false;
                                          if (mounted) {
                                            showToast(
                                                context,
                                                'Saved login failed - '
                                                'password may have changed',
                                                error: true);
                                          }
                                        } finally {
                                          if (mounted) {
                                            setState(() => busy = false);
                                          }
                                        }
                                      },
                              ),
                            ),
                        ]);
                  },
                ),
              const SizedBox(height: 22),
              Center(
                child: GestureDetector(
                  onTap: () => setState(() => signup = !signup),
                  child: RichText(
                    text: TextSpan(children: [
                      TextSpan(
                          text: signup
                              ? 'Already have an account? '
                              : 'New here? ',
                          style: TextStyle(color: textDim)),
                      TextSpan(
                          text: signup ? 'Log in' : 'Sign up',
                          style: const TextStyle(
                              color: purple, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Home shell
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Profile
// ---------------------------------------------------------------------------


class ProfilePage extends StatelessWidget {
  final AppUser me;
  const ProfilePage({super.key, required this.me});

  Future<void> _edit(BuildContext context) async {
    final nameC = TextEditingController(text: me.name);
    final bioC = TextEditingController(text: me.bio);
    final photoC = TextEditingController(text: me.photoUrl);
    final songTitleC = TextEditingController(text: me.songTitle);
    final songUrlC = TextEditingController(text: me.songUrl);
    var isPrivate = me.isPrivate;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
        padding: EdgeInsets.fromLTRB(
            24, 24, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Edit profile',
                style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: textMain)),
            const SizedBox(height: 18),
            TextField(
                controller: nameC,
                style: TextStyle(color: textMain),
                decoration: inputDeco('Full name', CupertinoIcons.person)),
            const SizedBox(height: 12),
            TextField(
                controller: bioC,
                style: TextStyle(color: textMain),
                decoration: inputDeco('Bio', CupertinoIcons.text_quote)),
            const SizedBox(height: 12),
            TextField(
                controller: photoC,
                onChanged: (_) => setSheet(() {}),
                style: TextStyle(color: textMain),
                decoration:
                    inputDeco('Photo URL (optional)', CupertinoIcons.photo)),
            const SizedBox(height: 10),
            Row(
              children: [
                if (photoC.text.trim().isNotEmpty)...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.network(photoC.text.trim(),
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Icon(
                            CupertinoIcons.photo,
                            color: textDim,
                            size: 40)),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        final url = await pickAndUploadImage(kind: ImageCropKind.profile);
                        if (url != null) {
                          photoC.text = url;
                          setSheet(() {});
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          showToast(
                              ctx,
                              e
                                 .toString()
                                 .replaceFirst('Exception: ', ''),
                              error: true);
                        }
                      }
                    },
                    icon: const Icon(CupertinoIcons.photo_fill,
                        color: purple),
                    label: Text('Choose photo from gallery',
                        style: TextStyle(color: textMain)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: purple),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
                controller: songTitleC,
                style: TextStyle(color: textMain),
                decoration: inputDeco(
                   'Profile song (title)', CupertinoIcons.music_note_2)),
            const SizedBox(height: 12),
            TextField(
                controller: songUrlC,
                style: TextStyle(color: textMain),
                decoration: inputDeco(
                   'Song link (YouTube/Spotify)', CupertinoIcons.link)),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Private account',
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700)),
                        Text(
                           'Only approved followers can see your posts and stories',
                            style: TextStyle(color: textDim, fontSize: 12)),
                      ]),
                ),
                CupertinoSwitch(
                    value: isPrivate,
                    activeTrackColor: purple,
                    onChanged: (v) => setSheet(() => isPrivate = v)),
              ],
            ),
            const SizedBox(height: 20),
            GradientButton(
                label: 'Save', onTap: () => Navigator.pop(ctx, true)),
          ],
        ),
        ),
      ),
    );
    if (ok == true && nameC.text.trim().isNotEmpty) {
      await db.collection('users').doc(me.uid).update({
       'name': nameC.text.trim(),
       'bio': bioC.text.trim(),
       'photoUrl': photoC.text.trim(),
       'songTitle': songTitleC.text.trim(),
       'songUrl': songUrlC.text.trim(),
       'isPrivate': isPrivate,
      });
      if (context.mounted) showToast(context, 'Profile updated');
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
        children: [
          Text('Profile',
              style: TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  color: textMain)),
          const SizedBox(height: 26),
          Center(child: GestureDetector(onTap: me.photoUrl.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => ImageViewerPage(url: me.photoUrl))), child: Avatar(user: me, size: 104))),
          const SizedBox(height: 16),
          Center(child: NameWithBadge(user: me, fontSize: 23)),
          const SizedBox(height: 5),
          Center(
              child: Text('@${me.username}',
                  style: TextStyle(color: textDim, fontSize: 15))),
          if (me.bio.isNotEmpty)...[
            const SizedBox(height: 10),
            Center(
                child: Text(me.bio,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: textMain, height: 1.45))),
          ],
          const SizedBox(height: 24),
          CountsRow(uid: me.uid, me: me),
          if ((me.songTitle.isNotEmpty || me.songUrl.isNotEmpty) && prefBool('autoPlaySong'))...[
            const SizedBox(height: 16),
            SongCard(user: me),
          ],
          HighlightsRow(me: me, uid: me.uid),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
                child: GradientButton(
                    label: 'Edit profile', onTap: () => _edit(context))),
            const SizedBox(width: 10),
            Expanded(
              child: GestureDetector(
                onTap: () => showProfileShareCard(context, me),
                child: Container(
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(18),
                      border:
                          Border.all(color: lumiBorder)),
                  child: Text('Share profile',
                      style: TextStyle(
                          color: textMain, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: GestureDetector(
                onTap: () => createPostFlow(context, me),
                child: Container(
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(18),
                      border:
                          Border.all(color: lumiBorder)),
                  child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(CupertinoIcons.plus_app,
                            color: textMain, size: 19),
                        SizedBox(width: 8),
                        Text('New post',
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700)),
                      ]),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GestureDetector(
                onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => SavedPostsPage(me: me))),
                child: Container(
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(18),
                      border:
                          Border.all(color: lumiBorder)),
                  child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(CupertinoIcons.bookmark_fill,
                            color: textMain, size: 18),
                        SizedBox(width: 8),
                        Text('Saved',
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700)),
                      ]),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => SettingsPage(me: me)),
            ),
            child: Container(
              height: 54,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                      colors: [accentColors.$1, accentColors.$2]),
                  borderRadius: BorderRadius.circular(18)),
              child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(CupertinoIcons.settings_solid,
                        color: Colors.white, size: 19),
                    const SizedBox(width: 9),
                    const Text('Settings',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 16)),
                    const SizedBox(width: 9),
                    SettingsCountDot(uid: me.uid),
                  ]),
            ),
          ),
          const SizedBox(height: 4),
          ScheduledPostsSection(me: me),
          const SizedBox(height: 22),
          Text('Posts',
              style: TextStyle(
                  color: textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          SizedBox(height: 420, child: PostGrid(me: me, uid: me.uid)),
          const SizedBox(height: 22),
          Center(
              child: Text('Lumi Chat v$appVersionName',
                  style: TextStyle(color: textDim, fontSize: 12))),
        ],
      ),
    );
  }
}


