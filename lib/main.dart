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

// ---------------------------------------------------------------------------
// Config
// ---------------------------------------------------------------------------

// Final rules: no admin bootstrap. New accounts are plain users;
// only an existing admin can grant badges/roles from the Admin tab.
const int appVersionCode = 12;
const String appVersionName = '1.11.0';

/// Cloudflare Worker that receives raw image bytes and stores them in the
/// R2 bucket `lumi-chat-media` (secret key stays server-side, never in app).
/// POST bytes with content-type image/* -> JSON {url, key}.
const String r2UploadEndpoint =
   'https://lumi-upload.serverzenox.workers.dev';
const String r2PublicBase =
   'https://pub-6e969b7e65194142ba95b4a1f7cb1f72.r2.dev';

const Color bg = Color(0xFF0B0E1A);
const Color card = Color(0xFF151A2E);
const Color card2 = Color(0xFF1C2340);
const Color purple = Color(0xFF8B5CF6);
const Color purple2 = Color(0xFF6D28D9);
const Color textMain = Color(0xFFF4F6FF);
const Color textDim = Color(0xFF9AA3C7);

FirebaseFirestore get db => FirebaseFirestore.instance;
FirebaseAuth get auth => FirebaseAuth.instance;

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

final FlutterLocalNotificationsPlugin localNotifs =
    FlutterLocalNotificationsPlugin();

Future<void> saveFcmToken(String uid) async {
  try {
    final token = await FirebaseMessaging.instance.getToken();
    if (token != null) {
      await db.collection('users').doc(uid).update({'fcmToken': token});
    }
    FirebaseMessaging.instance.onTokenRefresh.listen((t) {
      db.collection('users').doc(uid).update({'fcmToken': t});
    });
  } catch (_) {}
}

Future<void> pushNotify(String toUid, String title, String body,
    {Map<String, String> data = const {},
    String avatarUrl = '',
    String senderUid = '',
    String senderName = '',
    String convId = '',
    String messageId = ''}) async {
  try {
    final doc = await db.collection('users').doc(toUid).get();
    final token = (doc.data()?['fcmToken'] ?? '').toString();
    if (token.isEmpty) return;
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
    await http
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
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await loadAppPrefs();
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
          brightness: Brightness.dark,
          scaffoldBackgroundColor:
              prefBool('amoled', def: false) ? Colors.black : bg,
          colorScheme: ColorScheme.dark(
            primary: accentColors.$1,
            surface: card,
          ),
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
}

Stream<AppUser?> userStream(String uid) => db
   .collection('users')
   .doc(uid)
   .snapshots()
   .map((d) => d.exists ? AppUser.fromDoc(d) : null);


String convIdFor(String a, String b) {
  final ids = [a, b]..sort();
  return ids.join('_');
}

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

String lastSeenLabel(AppUser u) {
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
    void Function(double progress)? onProgress}) async {
  final saver = prefBool('dataSaver', def: false);
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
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
            errorBuilder: (_, __, ___) => const Icon(CupertinoIcons.photo,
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
          Expanded(child: Text(msg, style: const TextStyle(color: textMain))),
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
  const BadgePill({super.key, required this.badge, this.showName = false});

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
    // Icon-only by default; Developer always keeps its name. Admin may
    // grant any badge "with name" (users.showBadgeName).
    final withName = badge == 'developer' || showName;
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
    return Stack(
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(colors: [purple, Color(0xFFEC4899)]),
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
        if (user.online && prefBool('showOnlineDot'))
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
    );
  }
}

class NameWithBadge extends StatelessWidget {
  final AppUser user;
  final double fontSize;
  const NameWithBadge({super.key, required this.user, this.fontSize = 17});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(user.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  color: textMain)),
        ),
        if (user.badge != 'none')...[
          const SizedBox(width: 7),
          BadgePill(badge: user.badge, showName: user.showBadgeName),
        ],
      ],
    );
  }
}

InputDecoration inputDeco(String label, IconData icon) => InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: textDim),
      prefixIcon: Icon(icon, color: purple, size: 20),
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: const BorderSide(color: Color(0xFF232B4D))),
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
          auth.signOut();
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
      await auth.signOut();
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
    _presence(state == AppLifecycleState.resumed);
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
              stream: db.collection('config').doc('app').snapshots(),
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
                if (latest > appVersionCode) {
                  final forced =
                      cfg['forceUpdate'] == true || minV > appVersionCode;
                  return UpdatePage(
                    forced: forced,
                    message: (cfg['updateMessage'] ??
                           'A new version is available. Please update.')
                       .toString(),
                    url: (cfg['updateUrl'] ?? '').toString(),
                    onLater: forced
                        ? null
                        : () => setState(() => _updateDismissed = true),
                    dismissed: _updateDismissed,
                    child: HomePage(me: me),
                  );
                }
                return HomePage(me: me);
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
              const Text('Complete your profile',
                  style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: textMain)),
              const SizedBox(height: 8),
              const Text('Your account is ready. Now choose your name and username.',
                  style: TextStyle(color: textDim)),
              const SizedBox(height: 28),
              TextField(
                  controller: nameC,
                  style: const TextStyle(color: textMain),
                  decoration: inputDeco('Full name', CupertinoIcons.person)),
              const SizedBox(height: 16),
              TextField(
                  controller: userC,
                  style: const TextStyle(color: textMain),
                  decoration: inputDeco('Username', CupertinoIcons.at)),
              const SizedBox(height: 24),
              GradientButton(
                  label: busy ? 'Please wait...' : 'Save and continue',
                  onTap: busy ? () {} : _save),
              const SizedBox(height: 16),
              Center(
                child: TextButton(
                  onPressed: () => auth.signOut(),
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
            const Text('Maintenance',
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: textMain)),
            const SizedBox(height: 10),
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: textDim, height: 1.5)),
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
            const Text('Update available',
                style: TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w900,
                    color: textMain)),
            const SizedBox(height: 10),
            Text(widget.message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: textDim, height: 1.5)),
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
                  style: const TextStyle(color: textDim, fontSize: 13)),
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
                  child: const Text('Later',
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
            const Center(
              child: Text('Account banned',
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: textMain)),
            ),
            const SizedBox(height: 10),
            const Text('Your account has been banned by an admin.',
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
                      const Text('Reason',
                          style: TextStyle(
                              color: textDim,
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 5),
                      Text(me.banReason,
                          style: const TextStyle(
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
                    child: const Row(children: [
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
                      const Text('Appeal this decision',
                          style: TextStyle(
                              color: textMain,
                              fontSize: 17,
                              fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      const Text(
                         'Explain why you believe this ban should be lifted.',
                          style: TextStyle(color: textDim, height: 1.45)),
                      const SizedBox(height: 14),
                      TextField(
                        controller: appealC,
                        maxLines: 5,
                        style: const TextStyle(color: textMain),
                        decoration: InputDecoration(
                          hintText: 'Write your appeal...',
                          hintStyle: const TextStyle(color: textDim),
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
              onTap: () => auth.signOut(),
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
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1B1040), bg, Color(0xFF2A0A2E)],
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
                        Color(0xFFEC4899),
                        Color(0xFFF5C542),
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
              const Center(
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
                    style: const TextStyle(color: textDim, fontSize: 14.5)),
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
                      color: Colors.white.withValues(alpha: 0.055),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12)),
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
                                          const TextStyle(color: textMain),
                                      decoration: inputDeco('Full name',
                                          CupertinoIcons.person)),
                                  const SizedBox(height: 14),
                                  TextField(
                                      controller: userC,
                                      style:
                                          const TextStyle(color: textMain),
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
                          style: const TextStyle(color: textMain),
                          decoration:
                              inputDeco('Email', CupertinoIcons.mail)),
                      const SizedBox(height: 14),
                      TextField(
                        controller: passC,
                        obscureText: !_showPass,
                        style: const TextStyle(color: textMain),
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
                          const Expanded(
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
                          const Text('Saved on this device',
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
                                      color: const Color(0xFF232B4D))),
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
                                        const TextStyle(color: textMain)),
                                subtitle: Text(
                                    a.username.isNotEmpty
                                        ? '@${a.username}'
                                        : a.email,
                                    style:
                                        const TextStyle(color: textDim)),
                                trailing: IconButton(
                                  icon: const Icon(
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
                          style: const TextStyle(color: textDim)),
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

class HomePage extends StatefulWidget {
  final AppUser me;
  const HomePage({super.key, required this.me});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    final pages = [
      FeedPage(me: me),
      ExplorePage(me: me),
      ChatListPage(me: me),
      FriendsPage(me: me),
      ProfilePage(me: me),
      if (me.isAdmin) AdminPage(me: me),
    ];
    final items = <(IconData, String)>[
      (CupertinoIcons.house_fill, 'Home'),
      (CupertinoIcons.compass_fill, 'Explore'),
      (CupertinoIcons.chat_bubble_2_fill, 'Chats'),
      (CupertinoIcons.person_2_fill, 'Friends'),
      (CupertinoIcons.person_fill, 'Profile'),
      if (me.isAdmin) (CupertinoIcons.shield_fill, 'Admin'),
    ];
    return Scaffold(
      body: IncomingCallWatcher(
          me: me, child: IndexedStack(index: tab, children: pages)),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Color(0xF2151A2E),
          border: Border(top: BorderSide(color: Color(0xFF232B4D))),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => tab = i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(clipBehavior: Clip.none, children: [
                            AnimatedScale(
                              scale: tab == i ? 1.18 : 1.0,
                              duration: const Duration(milliseconds: 180),
                              child: Icon(items[i].$1,
                                  size: 24,
                                  color: tab == i ? purple : textDim),
                            ),
                            if (i == 2)
                              Positioned(
                                right: -14,
                                top: -7,
                                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                                  stream: db
                                     .collection('conversations')
                                     .where('participants',
                                          arrayContains: me.uid)
                                     .snapshots(),
                                  builder: (context, cs) {
                                    var total = 0;
                                    for (final d in cs.data?.docs ?? []) {
                                      final st = (d.data()['requestStatus'] ??
                                             'accepted')
                                         .toString();
                                      if (st == 'declined' ||
                                          (st == 'pending' &&
                                              d.data()['requestedBy'] !=
                                                  me.uid)) {
                                        continue;
                                      }
                                      total += (((d.data()['unread']
                                                  as Map?)?[me.uid] ??
                                              0) as num)
                                         .toInt();
                                    }
                                    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                                      stream: db
                                         .collection('groups')
                                         .where('members',
                                              arrayContains: me.uid)
                                         .snapshots(),
                                      builder: (context, gs) {
                                        var gt = total;
                                        for (final d in gs.data?.docs ?? []) {
                                          gt += (((d.data()['unread']
                                                      as Map?)?[me.uid] ??
                                                  0) as num)
                                             .toInt();
                                        }
                                        if (gt <= 0) {
                                          return const SizedBox.shrink();
                                        }
                                        return Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 1.5),
                                          decoration: BoxDecoration(
                                              color: const Color(0xFFEC4899),
                                              borderRadius:
                                                  BorderRadius.circular(12)),
                                          child: Text(gt > 99 ? '99+' : '$gt',
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w800)),
                                        );
                                      },
                                    );
                                  },
                                ),
                              ),
                            if (i == 3)
                              Positioned(
                                right: -14,
                                top: -7,
                                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                                  stream: db
                                     .collection('friendRequests')
                                     .where('toUid', isEqualTo: me.uid)
                                     .snapshots(),
                                  builder: (context, rs) {
                                    final count = rs.data?.docs.length ?? 0;
                                    if (count <= 0) {
                                      return const SizedBox.shrink();
                                    }
                                    return Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 1.5),
                                      decoration: BoxDecoration(
                                          color: const Color(0xFFEC4899),
                                          borderRadius:
                                              BorderRadius.circular(12)),
                                      child: Text(count > 99 ? '99+' : '$count',
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w800)),
                                    );
                                  },
                                ),
                              ),
                          ]),
                          const SizedBox(height: 3),
                          Text(items[i].$2,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: tab == i ? purple : textDim)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class PageHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  const PageHeader({super.key, required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 10),
      child: Row(
        children: [
          Expanded(
            child: ShaderMask(
              shaderCallback: (r) => const LinearGradient(
                      colors: [textMain, Color(0xFFC4B5FD)])
                 .createShader(r),
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w900,
                      color: Colors.white)),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chat list
// ---------------------------------------------------------------------------

class ChatListPage extends StatefulWidget {
  final AppUser me;
  const ChatListPage({super.key, required this.me});
  @override
  State<ChatListPage> createState() => _ChatListPageState();
}

class _ChatListPageState extends State<ChatListPage> {
  String? dismissedAnnouncement;

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageHeader(
            title: 'Chats',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              NotificationBell(me: me),
              const SizedBox(width: 10),
              GestureDetector(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => CreateGroupPage(me: me)),
              ),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                decoration: BoxDecoration(
                  gradient:
                      const LinearGradient(colors: [purple, purple2]),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(CupertinoIcons.person_3_fill,
                      color: Colors.white, size: 16),
                  SizedBox(width: 6),
                  Text('New group',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13)),
                ]),
              ),
              ),
            ]),
          ),
          StoryRow(me: me),
          BirthdayBanner(me: me),
          MessageRequestsEntry(me: me),
          ChannelsSection(me: me),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: db.collection('announcements').doc('latest').snapshots(),
            builder: (context, snap) {
              final d = snap.data?.data();
              final text = (d?['text'] ?? '').toString();
              final stamp = (d?['createdAt'] as Timestamp?)
                  ?.millisecondsSinceEpoch
                 .toString();
              if (text.isEmpty || stamp == dismissedAnnouncement || stamp == prefString('dismissedNotice')) {
                return const SizedBox.shrink();
              }
              return Container(
                margin: const EdgeInsets.fromLTRB(18, 4, 18, 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                      colors: [purple2, Color(0xFF7C3AED)]),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    const Icon(CupertinoIcons.speaker_2_fill,
                        color: Colors.white, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(text,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600))),
                    GestureDetector(
                      onTap: () {
                        setState(() => dismissedAnnouncement = stamp);
                        if (stamp != null) setPref('dismissedNotice', stamp);
                      },
                      onLongPress: me.isAdmin
                          ? () async {
                              final ok = await lumiConfirm(context,
                                 'Remove notice for everyone?',
                                 'Admin: delete this announcement.',
                                  action: 'Remove', destructive: true);
                              if (ok) {
                                await db
                                   .collection('announcements')
                                   .doc('latest')
                                   .delete();
                                await adminLog(me, 'remove_notice', text);
                              }
                            }
                          : null,
                      child: const Icon(CupertinoIcons.xmark,
                          color: Colors.white70, size: 18),
                    ),
                  ],
                ),
              );
            },
          ),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db
               .collection('groups')
               .where('members', arrayContains: me.uid)
               .snapshots(),
            builder: (context, gsnap) {
              final gdocs = [...(gsnap.data?.docs ?? [])]..sort((a, b) {
                  final ta = a.data()['lastTime'] as Timestamp?;
                  final tb = b.data()['lastTime'] as Timestamp?;
                  return (tb?.millisecondsSinceEpoch ?? 0)
                     .compareTo(ta?.millisecondsSinceEpoch ?? 0);
                });
              if (gdocs.isEmpty) return const SizedBox.shrink();
              return ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: gdocs.length,
                  itemBuilder: (context, i) {
                    final d = gdocs[i].data();
                    final unread =
                        ((d['unread'] as Map?)?[me.uid] ?? 0) as num;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      leading: GroupAvatar(
                        name: (d['name'] ?? 'Group').toString(),
                        photoUrl: (d['photoUrl'] ?? '').toString(),
                        size: 54,
                      ),
                      title: Text((d['name'] ?? 'Group').toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: textMain,
                              fontSize: 17,
                              fontWeight: FontWeight.w700)),
                      subtitle: Text((d['lastMessage'] ?? '').toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: textDim,
                              fontWeight: unread > 0
                                  ? FontWeight.w700
                                  : FontWeight.w400)),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(timeLabel(d['lastTime'] as Timestamp?),
                              style: const TextStyle(
                                  color: textDim, fontSize: 12)),
                          const SizedBox(height: 5),
                          if (unread > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                  color: purple,
                                  borderRadius: BorderRadius.circular(12)),
                              child: Text('$unread',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700)),
                            ),
                        ],
                      ),
                      onTap: () async {
                        try {
                          await gdocs[i]
                             .reference
                             .update({'unread.${me.uid}': 0});
                        } catch (_) {}
                        if (context.mounted) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => GroupChatPage(
                                    me: me, groupId: gdocs[i].id)),
                          );
                        }
                      },
                    );
                  },
                ),
              );
            },
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: db
                 .collection('conversations')
                 .where('participants', arrayContains: me.uid)
                 .snapshots(),
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(color: purple));
                }
                final docs = snap.data!.docs.where((d) {
                    final data = d.data();
                    final status =
                        (data['requestStatus'] ?? 'accepted').toString();
                    if (status == 'declined') return false;
                    if (status == 'pending' &&
                        data['requestedBy'] != me.uid) {
                      return false;
                    }
                    return true;
                  }).toList()
                 ..sort((a, b) {
                    final pa = List<String>.from(
                            a.data()['pinnedBy'] ?? const [])
                       .contains(me.uid);
                    final pb = List<String>.from(
                            b.data()['pinnedBy'] ?? const [])
                       .contains(me.uid);
                    if (pa != pb) return pa ? -1 : 1;
                    final ta = a.data()['lastTime'] as Timestamp?;
                    final tb = b.data()['lastTime'] as Timestamp?;
                    return (tb?.millisecondsSinceEpoch ?? 0)
                       .compareTo(ta?.millisecondsSinceEpoch ?? 0);
                  });
                if (docs.isEmpty) {
                  return const EmptyState(
                    icon: CupertinoIcons.chat_bubble_2,
                    title: 'No conversations yet',
                    subtitle:
                       'Find a friend in Search and say hello, or create a group.',
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: docs.length,
                  itemBuilder: (context, i) {
                    final d = docs[i].data();
                    final participants =
                        List<String>.from(d['participants'] ?? const []);
                    final otherUid = participants.firstWhere(
                        (p) => p != me.uid,
                        orElse: () => '');
                    if (otherUid.isEmpty) return const SizedBox.shrink();
                    final unread =
                        ((d['unread'] as Map?)?[me.uid] ?? 0) as num;
                    final nickname =
                        ((d['nicknames'] as Map?)?[me.uid] ?? '').toString();
                    final theyTyping =
                        ((d['typing'] as Map?)?[otherUid]) == true;
                    final streak = effectiveStreak(d);
                    final isPinned =
                        List<String>.from(d['pinnedBy'] ?? const [])
                           .contains(me.uid);
                    final isMuted =
                        List<String>.from(d['mutedBy'] ?? const [])
                           .contains(me.uid);
                    final isLocked =
                        List<String>.from(d['lockedBy'] ?? const [])
                           .contains(me.uid);
                    return StreamBuilder<AppUser?>(
                      stream: userStream(otherUid),
                      builder: (context, usnap) {
                        final other = usnap.data;
                        if (other == null) {
                          return const SizedBox(height: 72);
                        }
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          leading: Avatar(user: other, size: 54),
                          title: Row(children: [
                            Flexible(
                              child: nickname.isNotEmpty
                                  ? Text(nickname,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: textMain,
                                          fontSize: 16.5,
                                          fontWeight: FontWeight.w700))
                                  : NameWithBadge(
                                      user: other, fontSize: 16.5),
                            ),
                            if (streak > 0 && prefBool('showStreak'))...[
                              const SizedBox(width: 6),
                              const Icon(Icons.local_fire_department,
                                  color: Color(0xFFF97316), size: 14),
                              Text('$streak',
                                  style: const TextStyle(
                                      color: Color(0xFFF97316),
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800)),
                            ],
                            if (isPinned)...[
                              const SizedBox(width: 6),
                              const Icon(CupertinoIcons.pin_fill,
                                  color: purple, size: 14),
                            ],
                            if (isMuted)...[
                              const SizedBox(width: 5),
                              const Icon(CupertinoIcons.bell_slash_fill,
                                  color: textDim, size: 14),
                            ],
                            if (isLocked)...[
                              const SizedBox(width: 5),
                              const Icon(CupertinoIcons.lock_fill,
                                  color: Color(0xFFF5C542), size: 14),
                            ],
                          ]),
                          subtitle: Text(
                              isLocked &&
                                      !unlockedChats.contains(docs[i].id)
                                  ? 'Locked chat'
                                  : !prefBool('messagePreview')
                                      ? 'Tap to open chat'
                                  : theyTyping
                                      ? 'Typing...'
                                      : (d['lastMessage'] ?? '').toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: theyTyping ? purple : textDim,
                                  fontWeight: unread > 0 || theyTyping
                                      ? FontWeight.w700
                                      : FontWeight.w400)),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(timeLabel(d['lastTime'] as Timestamp?),
                                  style: const TextStyle(
                                      color: textDim, fontSize: 12)),
                              const SizedBox(height: 5),
                              if (unread > 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                      color: purple,
                                      borderRadius:
                                          BorderRadius.circular(12)),
                                  child: Text('$unread',
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700)),
                                ),
                            ],
                          ),
                          onTap: () async {
                            final ok = await ensureChatUnlocked(
                                context, me, docs[i].id, isLocked);
                            if (ok && context.mounted) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        ChatPage(me: me, other: other)),
                              );
                            }
                          },
                          onLongPress: () async {
                            final action =
                                await showModalBottomSheet<String>(
                              context: context,
                              backgroundColor: card,
                              shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.vertical(
                                      top: Radius.circular(28))),
                              builder: (ctx) => SafeArea(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ListTile(
                                        leading: Icon(
                                            isPinned
                                                ? CupertinoIcons.pin_slash
                                                : CupertinoIcons.pin_fill,
                                            color: purple),
                                        title: Text(
                                            isPinned
                                                ? 'Unpin chat'
                                                : 'Pin chat',
                                            style: const TextStyle(
                                                color: textMain)),
                                        onTap: () =>
                                            Navigator.pop(ctx, 'pin'),
                                      ),
                                      ListTile(
                                        leading: Icon(
                                            isMuted
                                                ? CupertinoIcons.bell_fill
                                                : CupertinoIcons
                                                   .bell_slash_fill,
                                            color: purple),
                                        title: Text(
                                            isMuted
                                                ? 'Unmute notifications'
                                                : 'Mute notifications',
                                            style: const TextStyle(
                                                color: textMain)),
                                        onTap: () =>
                                            Navigator.pop(ctx, 'mute'),
                                      ),
                                      ListTile(
                                        leading: Icon(
                                            isLocked
                                                ? CupertinoIcons.lock_open_fill
                                                : CupertinoIcons.lock_fill,
                                            color: const Color(0xFFF5C542)),
                                        title: Text(
                                            isLocked
                                                ? 'Unlock chat (remove lock)'
                                                : 'Lock chat',
                                            style: const TextStyle(
                                                color: textMain)),
                                        onTap: () =>
                                            Navigator.pop(ctx, 'lock'),
                                      ),
                                    ]),
                              ),
                            );
                            if (action == null) return;
                            if (action == 'lock' && !isLocked) {
                              if (!await hasChatPin()) {
                                if (!context.mounted) return;
                                final set = await promptSetPin(context, me);
                                if (!set) return;
                              }
                            }
                            if (action == 'lock' && isLocked) {
                              final ok = await ensureChatUnlocked(
                                  context, me, docs[i].id, true);
                              if (!ok) return;
                              unlockedChats.remove(docs[i].id);
                            }
                            final field = action == 'pin'
                                ? 'pinnedBy'
                                : action == 'lock'
                                    ? 'lockedBy'
                                    : 'mutedBy';
                            final on = action == 'pin'
                                ? isPinned
                                : action == 'lock'
                                    ? isLocked
                                    : isMuted;
                            await docs[i].reference.set({
                              field: on
                                  ? FieldValue.arrayRemove([me.uid])
                                  : FieldValue.arrayUnion([me.uid]),
                            }, SetOptions(merge: true));
                          },
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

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
            const Text('Edit profile',
                style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: textMain)),
            const SizedBox(height: 18),
            TextField(
                controller: nameC,
                style: const TextStyle(color: textMain),
                decoration: inputDeco('Full name', CupertinoIcons.person)),
            const SizedBox(height: 12),
            TextField(
                controller: bioC,
                style: const TextStyle(color: textMain),
                decoration: inputDeco('Bio', CupertinoIcons.text_quote)),
            const SizedBox(height: 12),
            TextField(
                controller: photoC,
                onChanged: (_) => setSheet(() {}),
                style: const TextStyle(color: textMain),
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
                        errorBuilder: (_, __, ___) => const Icon(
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
                    label: const Text('Choose photo from gallery',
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
                style: const TextStyle(color: textMain),
                decoration: inputDeco(
                   'Profile song (title)', CupertinoIcons.music_note_2)),
            const SizedBox(height: 12),
            TextField(
                controller: songUrlC,
                style: const TextStyle(color: textMain),
                decoration: inputDeco(
                   'Song link (YouTube/Spotify)', CupertinoIcons.link)),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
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
          const Text('Profile',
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
                  style: const TextStyle(color: textDim, fontSize: 15))),
          if (me.bio.isNotEmpty)...[
            const SizedBox(height: 10),
            Center(
                child: Text(me.bio,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: textMain, height: 1.45))),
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
                          Border.all(color: const Color(0xFF232B4D))),
                  child: const Text('Share profile',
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
                          Border.all(color: const Color(0xFF232B4D))),
                  child: const Row(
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
                          Border.all(color: const Color(0xFF232B4D))),
                  child: const Row(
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
              child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(CupertinoIcons.settings_solid,
                        color: Colors.white, size: 19),
                    SizedBox(width: 9),
                    Text('Settings',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 16)),
                  ]),
            ),
          ),
          const SizedBox(height: 4),
          ScheduledPostsSection(me: me),
          const SizedBox(height: 22),
          const Text('Posts',
              style: TextStyle(
                  color: textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          SizedBox(height: 420, child: PostGrid(me: me, uid: me.uid)),
          const SizedBox(height: 22),
          const Center(
              child: Text('Lumi Chat v$appVersionName',
                  style: TextStyle(color: textDim, fontSize: 12))),
        ],
      ),
    );
  }
}


