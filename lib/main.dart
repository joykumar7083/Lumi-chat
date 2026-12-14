import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

// ---------------------------------------------------------------------------
// Config
// ---------------------------------------------------------------------------

/// Signing up with this email OR with username "yuta" grants admin role +
/// Developer badge. Change before sharing the app widely.
const String adminEmail = 'admin@lumichat.app';
const String adminUsername = 'yuta';
const int appVersionCode = 4;
const String appVersionName = '1.3.0';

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

final FlutterLocalNotificationsPlugin localNotifs =
    FlutterLocalNotificationsPlugin();

@pragma('vm:entry-point')
Future<void> _bgHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
}

Future<void> setupNotifications() async {
  FirebaseMessaging.onBackgroundMessage(_bgHandler);
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  await localNotifs.initialize(
      const InitializationSettings(android: androidInit));
  await FirebaseMessaging.instance.requestPermission();
  FirebaseMessaging.onMessage.listen((m) {
    final n = m.notification;
    if (n == null) return;
    localNotifs.show(
      m.hashCode,
      n.title ?? 'Lumi Chat',
      n.body ?? '',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'lumi_chat_messages',
          'Messages',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  });
}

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

Future<void> pushNotify(String toUid, String title, String body) async {
  try {
    final doc = await db.collection('users').doc(toUid).get();
    final token = (doc.data()?['fcmToken'] ?? '').toString();
    if (token.isEmpty) return;
    await http
        .post(
          Uri.parse('$r2UploadEndpoint/notify'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'token': token, 'title': title, 'body': body}),
        )
        .timeout(const Duration(seconds: 10));
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await setupNotifications();
  runApp(const LumiApp());
}

class LumiApp extends StatelessWidget {
  const LumiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Lumi Chat',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: const ColorScheme.dark(
          primary: purple,
          surface: card,
        ),
        useMaterial3: true,
      ),
      home: const AuthGate(),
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

Future<void> sendFriendRequest(String me, String other) =>
    db.collection('friendRequests').doc('${me}_$other').set({
      'fromUid': me,
      'toUid': other,
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });

Future<void> cancelFriendRequest(String me, String other) =>
    db.collection('friendRequests').doc('${me}_$other').delete();

Future<void> declineFriendRequest(String me, String from) =>
    db.collection('friendRequests').doc('${from}_$me').delete();

Future<void> acceptFriendRequest(String me, String from) async {
  final batch = db.batch();
  batch.set(db.collection('friendships').doc(convIdFor(me, from)), {
    'users': [me, from],
    'createdAt': FieldValue.serverTimestamp(),
  });
  batch.delete(db.collection('friendRequests').doc('${from}_$me'));
  await batch.commit();
}

Future<void> unfriend(String me, String other) async {
  final batch = db.batch();
  batch.delete(db.collection('friendships').doc(convIdFor(me, other)));
  batch.delete(db.collection('closeFriends').doc('${me}_$other'));
  await batch.commit();
}

Future<void> followUser(String me, String other) =>
    db.collection('follows').doc('${me}_$other').set({
      'followerUid': me,
      'followingUid': other,
      'createdAt': FieldValue.serverTimestamp(),
    });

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


/// Pick an image from the gallery and upload it to R2 via the Worker.
/// Returns the public URL, or null if the user cancelled.
/// Throws with a user-friendly message on upload failure.
Future<String?> pickAndUploadImage() async {
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    imageQuality: 85,
    maxWidth: 1600,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  var mime = picked.mimeType ?? '';
  if (!mime.startsWith('image/')) {
    final name = picked.name.toLowerCase();
    mime = name.endsWith('.png')
        ? 'image/png'
        : name.endsWith('.webp')
            ? 'image/webp'
            : name.endsWith('.gif')
                ? 'image/gif'
                : 'image/jpeg';
  }
  http.Response res;
  try {
    res = await http
        .post(Uri.parse(r2UploadEndpoint),
            headers: {'content-type': mime}, body: bytes)
        .timeout(const Duration(seconds: 90));
  } catch (_) {
    throw Exception('Photo upload hoy nai, net check kore abar try koro');
  }
  if (res.statusCode != 200) {
    throw Exception('Photo upload fail hoyeche (${res.statusCode})');
  }
  final data = jsonDecode(res.body) as Map<String, dynamic>;
  final url = (data['url'] ?? '').toString();
  if (url.isEmpty) throw Exception('Photo upload fail hoyeche');
  return url;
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
    {String action = 'OK', bool destructive = false}) async {
  final r = await showCupertinoDialog<bool>(
    context: context,
    builder: (_) => CupertinoAlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: destructive,
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return r ?? false;
}

// ---------------------------------------------------------------------------
// Badge + avatar widgets
// ---------------------------------------------------------------------------

class BadgePill extends StatelessWidget {
  final String badge;
  const BadgePill({super.key, required this.badge});

  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (badge) {
      'developer' => ('Developer', Icons.emoji_events, const Color(0xFFF5C542)),
      'moderator' => ('Moderator', CupertinoIcons.shield_fill, const Color(0xFF4F8CFF)),
      'vip' => ('VIP', Icons.diamond, const Color(0xFF2DD4BF)),
      'premium' => ('Premium', CupertinoIcons.star_fill, const Color(0xFFA78BFA)),
      'verified' => ('Verified', CupertinoIcons.checkmark_seal_fill, const Color(0xFF38BDF8)),
      _ => ('', CupertinoIcons.circle, Colors.transparent),
    };
    if (label.isEmpty) return const SizedBox.shrink();
    final dark = badge == 'developer' || badge == 'vip';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [color, color.withValues(alpha: 0.75)]),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: dark ? Colors.black87 : Colors.white),
          const SizedBox(width: 4),
          Text(label,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: dark ? Colors.black87 : Colors.white)),
        ],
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
        if (user.online)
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
        if (user.badge != 'none') ...[
          const SizedBox(width: 7),
          BadgePill(badge: user.badge),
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
          gradient: const LinearGradient(colors: [purple, purple2]),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
                color: purple.withValues(alpha: 0.4),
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _presence(bool online) async {
    final u = auth.currentUser;
    if (u == null) return;
    try {
      await db.collection('users').doc(u.uid).update({
        'online': online,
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
        if (user == null) return const LoginPage();
        if (_presenceUid != user.uid) {
          _presenceUid = user.uid;
          _presence(true);
          saveFcmToken(user.uid);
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
                final maintenance = cfg['maintenance'] == true;
                if (maintenance && !me.isAdmin) {
                  return MaintenancePage(
                      message: (cfg['maintenanceMessage'] ??
                              'App maintenance cholche, ektu por asho')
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
                            'Notun version esheche, update koro')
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
      showToast(context, 'Nam dao, username kompokkhe 3 character',
          error: true);
      return;
    }
    if (!RegExp(r'^[a-z0-9_.]+$').hasMatch(username)) {
      showToast(context,
          'Username-e sudhu choto hater letter, number, _ . hobe',
          error: true);
      return;
    }
    setState(() => busy = true);
    try {
      final taken = await db
          .collection('users')
          .where('username', isEqualTo: username)
          .limit(1)
          .get();
      if (taken.docs.isNotEmpty) {
        throw 'Ei username already neya hoyeche';
      }
      final email = widget.user.email ?? '';
      final isDev =
          email.toLowerCase() == adminEmail || username == adminUsername;
      await db.collection('users').doc(widget.user.uid).set({
        'name': name,
        'username': username,
        'email': email,
        'bio': '',
        'photoUrl': '',
        'songTitle': '',
        'songUrl': '',
        'badge': isDev ? 'developer' : 'none',
        'role': isDev ? 'admin' : 'user',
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
              const Text('Profile complete koro',
                  style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: textMain)),
              const SizedBox(height: 8),
              const Text('Account toiri hoyeche, ekhon nam ar username dao',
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
                  label: busy ? 'Wait...' : 'Save kore dhuko',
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

class UpdatePage extends StatelessWidget {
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
  Widget build(BuildContext context) {
    if (!forced && dismissed) return child;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(CupertinoIcons.arrow_down_circle_fill,
                size: 72, color: purple),
            const SizedBox(height: 20),
            const Text('Update available',
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: textMain)),
            const SizedBox(height: 10),
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: textDim, height: 1.5)),
            const SizedBox(height: 24),
            GradientButton(
              label: 'Update koro',
              onTap: () async {
                if (url.isNotEmpty) {
                  await launchUrl(Uri.parse(url),
                      mode: LaunchMode.externalApplication);
                }
              },
            ),
            if (!forced) ...[
              const SizedBox(height: 12),
              TextButton(
                  onPressed: onLater,
                  child: const Text('Pore korbo',
                      style: TextStyle(color: textDim))),
            ],
          ]),
        ),
      ),
    );
  }
}

class BannedPage extends StatelessWidget {
  final AppUser me;
  const BannedPage({super.key, required this.me});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(CupertinoIcons.nosign,
                  size: 72, color: Color(0xFFFF6B6B)),
              const SizedBox(height: 20),
              const Text('Account banned',
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: textMain)),
              const SizedBox(height: 10),
              const Text(
                  'Your account has been banned by an admin. '
                  'If you think this is a mistake, contact the developer.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: textDim, height: 1.5)),
              const SizedBox(height: 28),
              GradientButton(
                  label: 'Log out', onTap: () => auth.signOut()),
            ],
          ),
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
  bool signup = false;
  bool busy = false;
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
      showToast(context, 'Email dao ar password kompokkhe 6 character',
          error: true);
      return;
    }
    setState(() => busy = true);
    try {
      if (signup) {
        final name = nameC.text.trim();
        final username = userC.text.trim().toLowerCase();
        if (name.isEmpty || username.length < 3) {
          throw 'Nam dao, username kompokkhe 3 character';
        }
        if (!RegExp(r'^[a-z0-9_.]+$').hasMatch(username)) {
          throw 'Username-e sudhu choto hater letter, number, _ . hobe';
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
            throw 'Ei username already neya hoyeche';
          }
        }
        final isDev = email.toLowerCase() == adminEmail ||
            username == adminUsername;
        if (!existing.exists) {
          await db.collection('users').doc(cred.user!.uid).set({
          'name': name,
          'username': username,
          'email': email,
          'bio': '',
          'photoUrl': '',
          'songTitle': '',
          'songUrl': '',
          'badge': isDev ? 'developer' : 'none',
          'role': isDev ? 'admin' : 'user',
          'banned': false,
          'online': true,
          'lastSeen': FieldValue.serverTimestamp(),
            'createdAt': FieldValue.serverTimestamp(),
          });
        }
      } else {
        await auth.signInWithEmailAndPassword(email: email, password: pass);
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        showToast(context, e.message ?? 'Login failed', error: true);
      }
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
        child: ListView(
          padding: const EdgeInsets.fromLTRB(28, 48, 28, 28),
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                gradient:
                    const LinearGradient(colors: [purple, Color(0xFFEC4899)]),
                borderRadius: BorderRadius.circular(26),
                boxShadow: [
                  BoxShadow(
                      color: purple.withValues(alpha: 0.45),
                      blurRadius: 28,
                      offset: const Offset(0, 12)),
                ],
              ),
              child: const Icon(CupertinoIcons.chat_bubble_2_fill,
                  color: Colors.white, size: 42),
            ),
            const SizedBox(height: 24),
            const Text('Lumi Chat',
                style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w800,
                    color: textMain)),
            const SizedBox(height: 6),
            Text(signup ? 'Notun account kholo' : 'Abar welcome back',
                style: const TextStyle(color: textDim, fontSize: 15)),
            const SizedBox(height: 36),
            if (signup) ...[
              TextField(
                  controller: nameC,
                  style: const TextStyle(color: textMain),
                  decoration: inputDeco('Full name', CupertinoIcons.person)),
              const SizedBox(height: 14),
              TextField(
                  controller: userC,
                  style: const TextStyle(color: textMain),
                  decoration: inputDeco('Username', CupertinoIcons.at)),
              const SizedBox(height: 14),
            ],
            TextField(
                controller: emailC,
                keyboardType: TextInputType.emailAddress,
                style: const TextStyle(color: textMain),
                decoration: inputDeco('Email', CupertinoIcons.mail)),
            const SizedBox(height: 14),
            TextField(
                controller: passC,
                obscureText: true,
                style: const TextStyle(color: textMain),
                decoration: inputDeco('Password', CupertinoIcons.lock)),
            const SizedBox(height: 24),
            GradientButton(
                label: signup ? 'Create account' : 'Log in',
                loading: busy,
                onTap: _submit),
            const SizedBox(height: 18),
            Center(
              child: GestureDetector(
                onTap: () => setState(() => signup = !signup),
                child: Text(
                  signup
                      ? 'Account ache? Log in koro'
                      : 'Account nai? Sign up koro',
                  style: const TextStyle(
                      color: purple, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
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
      ChatListPage(me: me),
      SearchPage(me: me),
      FriendsPage(me: me),
      ProfilePage(me: me),
      if (me.isAdmin) AdminPage(me: me),
    ];
    final items = <(IconData, String)>[
      (CupertinoIcons.chat_bubble_2_fill, 'Chats'),
      (CupertinoIcons.search, 'Search'),
      (CupertinoIcons.person_2_fill, 'Friends'),
      (CupertinoIcons.person_fill, 'Profile'),
      if (me.isAdmin) (CupertinoIcons.shield_fill, 'Admin'),
    ];
    return Scaffold(
      body: IndexedStack(index: tab, children: pages),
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
                          AnimatedScale(
                            scale: tab == i ? 1.18 : 1.0,
                            duration: const Duration(milliseconds: 180),
                            child: Icon(items[i].$1,
                                size: 24,
                                color: tab == i ? purple : textDim),
                          ),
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
            child: Text(title,
                style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    color: textMain)),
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
          const PageHeader(title: 'Chats'),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: db.collection('announcements').doc('latest').snapshots(),
            builder: (context, snap) {
              final d = snap.data?.data();
              final text = (d?['text'] ?? '').toString();
              final stamp = (d?['createdAt'] as Timestamp?)
                  ?.millisecondsSinceEpoch
                  .toString();
              if (text.isEmpty || stamp == dismissedAnnouncement) {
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
                      onTap: () =>
                          setState(() => dismissedAnnouncement = stamp),
                      child: const Icon(CupertinoIcons.xmark,
                          color: Colors.white70, size: 18),
                    ),
                  ],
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
                final docs = [...snap.data!.docs]..sort((a, b) {
                    final ta = a.data()['lastTime'] as Timestamp?;
                    final tb = b.data()['lastTime'] as Timestamp?;
                    return (tb?.millisecondsSinceEpoch ?? 0)
                        .compareTo(ta?.millisecondsSinceEpoch ?? 0);
                  });
                if (docs.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(36),
                      child: Text(
                          'Ekhono kono chat nai.\nSearch tab theke bondhuke khuje message dao.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: textDim, height: 1.6)),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: docs.length,
                  itemBuilder: (context, i) {
                    final d = docs[i].data();
                    final parts =
                        List<String>.from(d['participants'] ?? const []);
                    final otherId =
                        parts.firstWhere((p) => p != me.uid, orElse: () => '');
                    final unread =
                        ((d['unread'] as Map?)?[me.uid] ?? 0) as num;
                    final typing =
                        ((d['typing'] as Map?)?[otherId] ?? false) == true;
                    return StreamBuilder<AppUser?>(
                      stream: userStream(otherId),
                      builder: (context, s2) {
                        final other = s2.data;
                        if (other == null) return const SizedBox.shrink();
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          leading: Avatar(user: other),
                          title: NameWithBadge(user: other),
                          subtitle: Text(
                            typing
                                ? 'typing...'
                                : '${effectiveStreak(d) > 0 ? '🔥 ${effectiveStreak(d)} • ' : ''}'
                                    '${(d['lastMessage'] ?? '').toString()}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: typing
                                    ? const Color(0xFF34D399)
                                    : textDim,
                                fontWeight: unread > 0
                                    ? FontWeight.w700
                                    : FontWeight.w400),
                          ),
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
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) =>
                                    ChatPage(me: me, other: other)),
                          ),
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
// Search users
// ---------------------------------------------------------------------------

class SearchPage extends StatefulWidget {
  final AppUser me;
  const SearchPage({super.key, required this.me});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  String q = '';

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageHeader(title: 'Search'),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            child: TextField(
              onChanged: (v) => setState(() => q = v.trim().toLowerCase()),
              style: const TextStyle(color: textMain),
              decoration: inputDeco('Nam ba username khujo', CupertinoIcons.search),
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: db.collection('users').snapshots(),
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(color: purple));
                }
                final users = snap.data!.docs
                    .map(AppUser.fromDoc)
                    .where((u) =>
                        u.uid != me.uid &&
                        !u.banned &&
                        (q.isEmpty ||
                            u.name.toLowerCase().contains(q) ||
                            u.username.contains(q)))
                    .toList()
                  ..sort((a, b) => a.name.compareTo(b.name));
                if (users.isEmpty) {
                  return const Center(
                      child: Text('Keu paoa gelo na',
                          style: TextStyle(color: textDim)));
                }
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: users.length,
                  itemBuilder: (context, i) {
                    final u = users[i];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      leading: Avatar(user: u),
                      title: NameWithBadge(user: u),
                      subtitle: Text('@${u.username} • ${lastSeenLabel(u)}',
                          style: const TextStyle(color: textDim)),
                      trailing: IconButton(
                        icon: const Icon(CupertinoIcons.chat_bubble_2,
                            color: purple),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => ChatPage(me: me, other: u)),
                        ),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                UserProfilePage(me: me, other: u)),
                      ),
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
// 1-1 chat
// ---------------------------------------------------------------------------

class ChatPage extends StatefulWidget {
  final AppUser me;
  final AppUser other;
  const ChatPage({super.key, required this.me, required this.other});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final textC = TextEditingController();
  Timer? typingTimer;
  bool uploadingImage = false;
  late final String cid = convIdFor(widget.me.uid, widget.other.uid);

  DocumentReference<Map<String, dynamic>> get convRef =>
      db.collection('conversations').doc(cid);

  @override
  void initState() {
    super.initState();
    _ensureConv();
  }

  @override
  void dispose() {
    typingTimer?.cancel();
    _setTyping(false);
    textC.dispose();
    super.dispose();
  }

  Future<void> _ensureConv() async {
    final snap = await convRef.get();
    if (!snap.exists) {
      await convRef.set({
        'participants': [widget.me.uid, widget.other.uid],
        'lastMessage': '',
        'lastTime': FieldValue.serverTimestamp(),
        'unread': {widget.me.uid: 0, widget.other.uid: 0},
        'typing': {widget.me.uid: false, widget.other.uid: false},
        'streakCount': 0,
        'streakDate': '',
        'streakPendingDate': '',
        'streakPendingUsers': <String>[],
      });
    } else {
      await convRef.update({'unread.${widget.me.uid}': 0});
    }
  }

  Future<void> _setTyping(bool v) async {
    try {
      await convRef.update({'typing.${widget.me.uid}': v});
    } catch (_) {}
  }

  void _onTextChanged(String v) {
    _setTyping(v.isNotEmpty);
    typingTimer?.cancel();
    typingTimer = Timer(const Duration(seconds: 2), () => _setTyping(false));
  }

  Future<void> _send({String? imageUrl}) async {
    final text = textC.text.trim();
    if (text.isEmpty && imageUrl == null) return;
    textC.clear();
    _setTyping(false);
    await convRef.collection('messages').add({
      'senderId': widget.me.uid,
      'text': text,
      'type': imageUrl != null ? 'image' : 'text',
      'imageUrl': imageUrl ?? '',
      'seenBy': [widget.me.uid],
      'createdAt': FieldValue.serverTimestamp(),
    });
    await convRef.set({
      'participants': [widget.me.uid, widget.other.uid],
      'lastMessage': imageUrl != null ? '📷 Photo' : text,
      'lastTime': FieldValue.serverTimestamp(),
      'unread.${widget.other.uid}': FieldValue.increment(1),
      'unread.${widget.me.uid}': 0,
    }, SetOptions(merge: true));
    await _updateStreak();
    pushNotify(widget.other.uid, widget.me.name,
        imageUrl != null ? '📷 Photo pathiyeche' : text);
  }

  /// Daily streak: a day counts only when BOTH users messaged that day.
  Future<void> _updateStreak() async {
    final today = dateKey(DateTime.now());
    final yesterday =
        dateKey(DateTime.now().subtract(const Duration(days: 1)));
    try {
      await db.runTransaction((tx) async {
        final snap = await tx.get(convRef);
        final d = snap.data() ?? <String, dynamic>{};
        if ((d['streakDate'] ?? '') == today) return; // already counted
        final pendingDate = (d['streakPendingDate'] ?? '').toString();
        final pending = pendingDate == today
            ? List<String>.from(d['streakPendingUsers'] ?? const [])
            : <String>[];
        if (!pending.contains(widget.me.uid)) pending.add(widget.me.uid);
        final both = pending.contains(widget.me.uid) &&
            pending.contains(widget.other.uid);
        if (both) {
          final prev = (d['streakDate'] ?? '') == yesterday
              ? ((d['streakCount'] as num?)?.toInt() ?? 0)
              : 0;
          tx.update(convRef, {
            'streakCount': prev + 1,
            'streakDate': today,
            'streakPendingDate': '',
            'streakPendingUsers': <String>[],
          });
        } else {
          tx.update(convRef, {
            'streakPendingDate': today,
            'streakPendingUsers': pending,
          });
        }
      });
    } catch (_) {}
  }

  Future<void> _imageTap() async {
    if (uploadingImage) return;
    String? url;
    try {
      // Show spinner only once a photo is actually chosen: pick first via
      // helper would hide state, so set flag optimistically and clear on
      // cancel/finish.
      setState(() => uploadingImage = true);
      url = await pickAndUploadImage();
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString().replaceFirst('Exception: ', ''),
            error: true);
      }
    } finally {
      if (mounted) setState(() => uploadingImage = false);
    }
    if (url != null && mounted) await _send(imageUrl: url);
  }

  String _lastSeenMark = '';

  Future<void> _markSeen(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) async {
    final mark = docs.isEmpty ? '' : docs.first.id;
    var changed = mark != _lastSeenMark;
    _lastSeenMark = mark;
    for (final d in docs) {
      final seen = List<String>.from(d.data()['seenBy'] ?? const []);
      if (d.data()['senderId'] != widget.me.uid &&
          !seen.contains(widget.me.uid)) {
        changed = true;
        d.reference.update({
          'seenBy': FieldValue.arrayUnion([widget.me.uid])
        });
      }
    }
    if (!changed) return;
    try {
      await convRef.update({'unread.${widget.me.uid}': 0});
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: card,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context),
        ),
        titleSpacing: 0,
        title: StreamBuilder<AppUser?>(
          stream: userStream(widget.other.uid),
          builder: (context, snap) {
            final other = snap.data ?? widget.other;
            return Row(
              children: [
                Avatar(user: other, size: 40),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NameWithBadge(user: other, fontSize: 16),
                      StreamBuilder<
                          DocumentSnapshot<Map<String, dynamic>>>(
                        stream: convRef.snapshots(),
                        builder: (context, s2) {
                          final typing =
                              ((s2.data?.data()?['typing'] as Map?)
                                          ?[other.uid] ??
                                      false) ==
                                  true;
                          final streak = effectiveStreak(
                              s2.data?.data() ?? <String, dynamic>{});
                          return Text(
                            typing
                                ? 'typing...'
                                : '${lastSeenLabel(other)}'
                                    '${streak > 0 ? ' • 🔥 $streak' : ''}',
                            style: TextStyle(
                                fontSize: 12,
                                color: typing
                                    ? const Color(0xFF34D399)
                                    : textDim),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: convRef
                  .collection('messages')
                  .orderBy('createdAt', descending: true)
                  .limit(200)
                  .snapshots(),
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(color: purple));
                }
                final docs = snap.data!.docs;
                WidgetsBinding.instance
                    .addPostFrameCallback((_) => _markSeen(docs));
                if (docs.isEmpty) {
                  return const Center(
                      child: Text('Prothom message ta pathao 👋',
                          style: TextStyle(color: textDim)));
                }
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  itemCount: docs.length,
                  itemBuilder: (context, i) {
                    final d = docs[i].data();
                    final mine = d['senderId'] == widget.me.uid;
                    final seen = List<String>.from(d['seenBy'] ?? const [])
                        .contains(widget.other.uid);
                    return Align(
                      alignment:
                          mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                        constraints: BoxConstraints(
                            maxWidth:
                                MediaQuery.of(context).size.width * 0.74),
                        decoration: BoxDecoration(
                          gradient: mine
                              ? const LinearGradient(
                                  colors: [purple, purple2])
                              : null,
                          color: mine ? null : card2,
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(20),
                            topRight: const Radius.circular(20),
                            bottomLeft: Radius.circular(mine ? 20 : 6),
                            bottomRight: Radius.circular(mine ? 6 : 20),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (d['type'] == 'image' &&
                                (d['imageUrl'] ?? '').toString().isNotEmpty)
                              GestureDetector(
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => ImageViewerPage(
                                          url: d['imageUrl'].toString())),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: Image.network(
                                      d['imageUrl'].toString(),
                                      width: 220,
                                      fit: BoxFit.cover,
                                      loadingBuilder:
                                          (_, child, progress) =>
                                              progress == null
                                                  ? child
                                                  : const SizedBox(
                                                      width: 220,
                                                      height: 160,
                                                      child: Center(
                                                          child:
                                                              CircularProgressIndicator(
                                                                  color:
                                                                      purple)),
                                                    ),
                                      errorBuilder: (_, __, ___) =>
                                          const SizedBox(
                                              width: 220,
                                              height: 120,
                                              child: Icon(CupertinoIcons.photo,
                                                  color: textDim, size: 48))),
                                ),
                              ),
                            if ((d['text'] ?? '').toString().isNotEmpty)
                              Text(d['text'].toString(),
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15.5,
                                      height: 1.35)),
                            const SizedBox(height: 3),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(timeLabel(d['createdAt'] as Timestamp?),
                                    style: const TextStyle(
                                        color: Colors.white60, fontSize: 10.5)),
                                if (mine) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    seen
                                        ? CupertinoIcons
                                            .checkmark_alt_circle_fill
                                        : CupertinoIcons.checkmark_alt,
                                    size: 14,
                                    color: seen
                                        ? const Color(0xFF7DD3FC)
                                        : Colors.white60,
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Row(
                children: [
                  IconButton(
                    icon: uploadingImage
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                color: purple, strokeWidth: 2.5))
                        : const Icon(CupertinoIcons.photo_fill,
                            color: purple, size: 26),
                    onPressed: uploadingImage ? null : _imageTap,
                  ),
                  Expanded(
                    child: TextField(
                      controller: textC,
                      onChanged: _onTextChanged,
                      style: const TextStyle(color: textMain),
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: 'Message lekho...',
                        hintStyle: const TextStyle(color: textDim),
                        filled: true,
                        fillColor: card,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 13),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(26),
                            borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => _send(),
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(colors: [purple, purple2]),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(CupertinoIcons.paperplane_fill,
                          color: Colors.white, size: 21),
                    ),
                  ),
                ],
              ),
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
                if (photoC.text.trim().isNotEmpty) ...[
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
                        final url = await pickAndUploadImage();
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
                    label: const Text('Gallery theke photo nao',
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
                    'Profile song (nam)', CupertinoIcons.music_note_2)),
            const SizedBox(height: 12),
            TextField(
                controller: songUrlC,
                style: const TextStyle(color: textMain),
                decoration: inputDeco(
                    'Song link (YouTube/Spotify)', CupertinoIcons.link)),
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
      });
      if (context.mounted) showToast(context, 'Profile update hoyeche');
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
          Center(child: Avatar(user: me, size: 104)),
          const SizedBox(height: 16),
          Center(child: NameWithBadge(user: me, fontSize: 23)),
          const SizedBox(height: 5),
          Center(
              child: Text('@${me.username}',
                  style: const TextStyle(color: textDim, fontSize: 15))),
          if (me.bio.isNotEmpty) ...[
            const SizedBox(height: 10),
            Center(
                child: Text(me.bio,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: textMain, height: 1.45))),
          ],
          const SizedBox(height: 24),
          CountsRow(uid: me.uid),
          if (me.songTitle.isNotEmpty || me.songUrl.isNotEmpty) ...[
            const SizedBox(height: 16),
            SongCard(user: me),
          ],
          const SizedBox(height: 16),
          GradientButton(
              label: 'Edit profile', onTap: () => _edit(context)),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: () async {
              final ok = await confirmDialog(
                  context, 'Log out?', 'Tumi ki sure log out korte chao?',
                  action: 'Log out', destructive: true);
              if (ok) {
                await db.collection('users').doc(me.uid).update({
                  'online': false,
                  'lastSeen': FieldValue.serverTimestamp(),
                });
                await auth.signOut();
              }
            },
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
          const SizedBox(height: 22),
          const Center(
              child: Text('Lumi Chat v1.1.0',
                  style: TextStyle(color: textDim, fontSize: 12))),
        ],
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Social: counts, profile song, relationship buttons, friends, user profile
// ---------------------------------------------------------------------------

class CountsRow extends StatelessWidget {
  final String uid;
  const CountsRow({super.key, required this.uid});

  Widget _count(String label, Stream<QuerySnapshot<Map<String, dynamic>>> st) {
    return Expanded(
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: st,
        builder: (context, snap) => Column(
          children: [
            Text('${snap.data?.docs.length ?? 0}',
                style: const TextStyle(
                    color: textMain,
                    fontSize: 20,
                    fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(label,
                style: const TextStyle(color: textDim, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration:
          BoxDecoration(color: card, borderRadius: BorderRadius.circular(22)),
      child: Row(
        children: [
          _count(
              'Friends',
              db
                  .collection('friendships')
                  .where('users', arrayContains: uid)
                  .snapshots()),
          _count(
              'Followers',
              db
                  .collection('follows')
                  .where('followingUid', isEqualTo: uid)
                  .snapshots()),
          _count(
              'Following',
              db
                  .collection('follows')
                  .where('followerUid', isEqualTo: uid)
                  .snapshots()),
        ],
      ),
    );
  }
}

class SongCard extends StatelessWidget {
  final AppUser user;
  const SongCard({super.key, required this.user});

  Future<void> _open(BuildContext context) async {
    final url = user.songUrl.trim();
    if (url.isEmpty) return;
    final uri = Uri.tryParse(url);
    var opened = false;
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted) showToast(context, 'Song link copy hoyeche');
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _open(context),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration:
            BoxDecoration(color: card, borderRadius: BorderRadius.circular(22)),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                gradient:
                    const LinearGradient(colors: [purple, Color(0xFFEC4899)]),
                borderRadius: BorderRadius.circular(15),
              ),
              child: const Icon(CupertinoIcons.play_fill, color: Colors.white),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Profile song',
                      style: TextStyle(color: textDim, fontSize: 12)),
                  const SizedBox(height: 2),
                  Text(
                      user.songTitle.isNotEmpty
                          ? user.songTitle
                          : 'Song link',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: textMain,
                          fontWeight: FontWeight.w700,
                          fontSize: 15.5)),
                ],
              ),
            ),
            const Icon(CupertinoIcons.music_note_2, color: purple),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool filled;
  final VoidCallback onTap;
  const _ActionButton(
      {required this.label,
      required this.icon,
      required this.onTap,
      this.filled = false});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: filled
                ? const LinearGradient(colors: [purple, purple2])
                : null,
            color: filled ? null : card2,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: Colors.white),
              const SizedBox(width: 7),
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Add friend / accept / cancel / unfriend + follow + close-friend toggle.
class RelationshipButtons extends StatelessWidget {
  final AppUser me;
  final AppUser other;
  const RelationshipButtons({super.key, required this.me, required this.other});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: db
          .collection('friendships')
          .doc(convIdFor(me.uid, other.uid))
          .snapshots(),
      builder: (context, fs) {
        final isFriend = fs.data?.exists ?? false;
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: db
              .collection('friendRequests')
              .doc('${me.uid}_${other.uid}')
              .snapshots(),
          builder: (context, out) {
            final sent = out.data?.exists ?? false;
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: db
                  .collection('friendRequests')
                  .doc('${other.uid}_${me.uid}')
                  .snapshots(),
              builder: (context, inc) {
                final incoming = inc.data?.exists ?? false;
                return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: db
                      .collection('follows')
                      .doc('${me.uid}_${other.uid}')
                      .snapshots(),
                  builder: (context, fol) {
                    final following = fol.data?.exists ?? false;
                    return StreamBuilder<
                        DocumentSnapshot<Map<String, dynamic>>>(
                      stream: db
                          .collection('closeFriends')
                          .doc('${me.uid}_${other.uid}')
                          .snapshots(),
                      builder: (context, cf) {
                        final isClose = cf.data?.exists ?? false;
                        return Column(
                          children: [
                            Row(
                              children: [
                                if (isFriend)
                                  _ActionButton(
                                    label: 'Friends',
                                    icon: CupertinoIcons
                                        .checkmark_circle_fill,
                                    onTap: () async {
                                      final ok = await confirmDialog(
                                          context,
                                          'Unfriend?',
                                          '${other.name}-ke friend list theke soraba?',
                                          action: 'Unfriend',
                                          destructive: true);
                                      if (ok) {
                                        await unfriend(me.uid, other.uid);
                                      }
                                    },
                                  )
                                else if (incoming)
                                  _ActionButton(
                                    label: 'Accept request',
                                    icon: CupertinoIcons.checkmark_circle_fill,
                                    filled: true,
                                    onTap: () async {
                                      await acceptFriendRequest(
                                          me.uid, other.uid);
                                      if (context.mounted) {
                                        showToast(context,
                                            'Ekhon tomra friend 🎉');
                                      }
                                    },
                                  )
                                else if (sent)
                                  _ActionButton(
                                    label: 'Request sent',
                                    icon: CupertinoIcons.clock_fill,
                                    onTap: () =>
                                        cancelFriendRequest(me.uid, other.uid),
                                  )
                                else
                                  _ActionButton(
                                    label: 'Add friend',
                                    icon: CupertinoIcons.person_badge_plus,
                                    filled: true,
                                    onTap: () async {
                                      await sendFriendRequest(
                                          me.uid, other.uid);
                                      if (context.mounted) {
                                        showToast(
                                            context, 'Friend request pathano hoyeche');
                                      }
                                    },
                                  ),
                                const SizedBox(width: 10),
                                _ActionButton(
                                  label: following ? 'Following' : 'Follow',
                                  icon: following
                                      ? CupertinoIcons.checkmark
                                      : CupertinoIcons.plus,
                                  onTap: () => following
                                      ? unfollowUser(me.uid, other.uid)
                                      : followUser(me.uid, other.uid),
                                ),
                              ],
                            ),
                            if (incoming && !isFriend) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  _ActionButton(
                                    label: 'Decline request',
                                    icon: CupertinoIcons.xmark,
                                    onTap: () => declineFriendRequest(
                                        me.uid, other.uid),
                                  ),
                                ],
                              ),
                            ],
                            if (isFriend) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  _ActionButton(
                                    label: isClose
                                        ? 'Close friend 💚'
                                        : 'Close friend banaw',
                                    icon: isClose
                                        ? CupertinoIcons.heart_fill
                                        : CupertinoIcons.heart,
                                    filled: isClose,
                                    onTap: () async {
                                      await setCloseFriend(
                                          me.uid, other.uid, !isClose);
                                      if (context.mounted) {
                                        showToast(
                                            context,
                                            isClose
                                                ? 'Close friend theke sorano hoyeche'
                                                : 'Close friend add hoyeche 💚');
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ],
                        );
                      },
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}

class UserProfilePage extends StatelessWidget {
  final AppUser me;
  final AppUser other;
  const UserProfilePage({super.key, required this.me, required this.other});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: StreamBuilder<AppUser?>(
        stream: userStream(other.uid),
        builder: (context, snap) {
          final u = snap.data ?? other;
          return ListView(
            padding: const EdgeInsets.fromLTRB(22, 6, 22, 28),
            children: [
              Center(child: Avatar(user: u, size: 104)),
              const SizedBox(height: 16),
              Center(child: NameWithBadge(user: u, fontSize: 23)),
              const SizedBox(height: 5),
              Center(
                  child: Text('@${u.username} • ${lastSeenLabel(u)}',
                      style: const TextStyle(color: textDim, fontSize: 14))),
              if (u.bio.isNotEmpty) ...[
                const SizedBox(height: 10),
                Center(
                    child: Text(u.bio,
                        textAlign: TextAlign.center,
                        style:
                            const TextStyle(color: textMain, height: 1.45))),
              ],
              const SizedBox(height: 22),
              CountsRow(uid: u.uid),
              if (u.songTitle.isNotEmpty || u.songUrl.isNotEmpty) ...[
                const SizedBox(height: 16),
                SongCard(user: u),
              ],
              const SizedBox(height: 18),
              RelationshipButtons(me: me, other: u),
              const SizedBox(height: 12),
              GradientButton(
                label: 'Message dao',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ChatPage(me: me, other: u)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class FriendsPage extends StatelessWidget {
  final AppUser me;
  const FriendsPage({super.key, required this.me});

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
        child: Text(title,
            style: const TextStyle(
                color: textMain, fontSize: 18, fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('users').snapshots(),
        builder: (context, usersSnap) {
          final byId = <String, AppUser>{
            for (final d in usersSnap.data?.docs ?? [])
              d.id: AppUser.fromDoc(d)
          };
          Widget tile(String uid, List<Widget> actions) {
            final u = byId[uid];
            if (u == null) return const SizedBox.shrink();
            return ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 22, vertical: 5),
              leading: Avatar(user: u, size: 50),
              title: NameWithBadge(user: u, fontSize: 16),
              subtitle: Text('@${u.username}',
                  style: const TextStyle(color: textDim)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: actions),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => UserProfilePage(me: me, other: u)),
              ),
            );
          }

          IconButton act(IconData icon, Color color, VoidCallback fn) =>
              IconButton(
                  icon: Icon(icon, color: color), onPressed: fn);

          return ListView(
            children: [
              const PageHeader(title: 'Friends'),
              // Incoming requests
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: db
                    .collection('friendRequests')
                    .where('toUid', isEqualTo: me.uid)
                    .snapshots(),
                builder: (context, snap) {
                  final docs = snap.data?.docs ?? [];
                  if (docs.isEmpty) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _section('Friend requests (${docs.length})'),
                      for (final d in docs)
                        tile(d.data()['fromUid'].toString(), [
                          act(CupertinoIcons.checkmark_circle_fill,
                              const Color(0xFF34D399), () async {
                            await acceptFriendRequest(
                                me.uid, d.data()['fromUid'].toString());
                            if (context.mounted) {
                              showToast(context, 'Ekhon tomra friend 🎉');
                            }
                          }),
                          act(CupertinoIcons.xmark_circle_fill,
                              const Color(0xFFFF6B6B),
                              () => declineFriendRequest(
                                  me.uid, d.data()['fromUid'].toString())),
                        ]),
                    ],
                  );
                },
              ),
              // Outgoing requests
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: db
                    .collection('friendRequests')
                    .where('fromUid', isEqualTo: me.uid)
                    .snapshots(),
                builder: (context, snap) {
                  final docs = snap.data?.docs ?? [];
                  if (docs.isEmpty) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _section('Pathano request'),
                      for (final d in docs)
                        tile(d.data()['toUid'].toString(), [
                          act(CupertinoIcons.xmark_circle, textDim,
                              () => cancelFriendRequest(
                                  me.uid, d.data()['toUid'].toString())),
                        ]),
                    ],
                  );
                },
              ),
              // Friends + close friends
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: db
                    .collection('friendships')
                    .where('users', arrayContains: me.uid)
                    .snapshots(),
                builder: (context, fsnap) {
                  final friendIds = <String>[
                    for (final d in fsnap.data?.docs ?? [])
                      ...(List<String>.from(d.data()['users'] ?? const [])
                          .where((x) => x != me.uid)),
                  ];
                  return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: db
                        .collection('closeFriends')
                        .where('ownerUid', isEqualTo: me.uid)
                        .snapshots(),
                    builder: (context, csnap) {
                      final closeIds = <String>{
                        for (final d in csnap.data?.docs ?? [])
                          d.data()['friendUid'].toString()
                      }.intersection(friendIds.toSet());
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (closeIds.isNotEmpty) ...[
                            _section('Close friends 💚'),
                            for (final id in closeIds)
                              tile(id, [
                                act(CupertinoIcons.heart_fill,
                                    const Color(0xFF34D399),
                                    () => setCloseFriend(me.uid, id, false)),
                              ]),
                          ],
                          _section('Sob friend (${friendIds.length})'),
                          if (friendIds.isEmpty)
                            const Padding(
                              padding: EdgeInsets.fromLTRB(22, 6, 22, 24),
                              child: Text(
                                  'Ekhono friend nai. Search theke friend request pathaw.',
                                  style: TextStyle(
                                      color: textDim, height: 1.5)),
                            ),
                          for (final id in friendIds)
                            tile(id, [
                              act(
                                  closeIds.contains(id)
                                      ? CupertinoIcons.heart_fill
                                      : CupertinoIcons.heart,
                                  closeIds.contains(id)
                                      ? const Color(0xFF34D399)
                                      : textDim,
                                  () => setCloseFriend(
                                      me.uid, id, !closeIds.contains(id))),
                              act(CupertinoIcons.chat_bubble_2, purple, () {
                                final u = byId[id];
                                if (u != null) {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            ChatPage(me: me, other: u)),
                                  );
                                }
                              }),
                            ]),
                        ],
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 24),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Admin panel
// ---------------------------------------------------------------------------

class AdminPage extends StatelessWidget {
  final AppUser me;
  const AdminPage({super.key, required this.me});

  static const badges = [
    'none',
    'developer',
    'moderator',
    'vip',
    'premium',
    'verified'
  ];

  Future<void> _broadcast(BuildContext context) async {
    final c = TextEditingController();
    final ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (_) => CupertinoAlertDialog(
        title: const Text('Broadcast'),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
              controller: c,
              placeholder: 'Sob user ke announcement...',
              maxLines: 3),
        ),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send')),
        ],
      ),
    );
    if (ok == true && c.text.trim().isNotEmpty) {
      await db.collection('announcements').doc('latest').set({
        'text': c.text.trim(),
        'by': me.uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (context.mounted) showToast(context, 'Broadcast pathano hoyeche');
    }
  }

  Future<void> _userActions(BuildContext context, AppUser u) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NameWithBadge(user: u, fontSize: 19),
              const SizedBox(height: 4),
              Text('@${u.username} • ${u.role}${u.banned ? ' • BANNED' : ''}',
                  style: const TextStyle(color: textDim)),
              const SizedBox(height: 18),
              const Text('Badge dao',
                  style: TextStyle(
                      color: textMain, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final b in badges)
                    GestureDetector(
                      onTap: () async {
                        await db
                            .collection('users')
                            .doc(u.uid)
                            .update({'badge': b});
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          showToast(context, '${u.name}-er badge: $b');
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 8),
                        decoration: BoxDecoration(
                          color: u.badge == b ? purple : card2,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(b,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 13)),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () async {
                        await db.collection('users').doc(u.uid).update({
                          'role': u.isAdmin ? 'user' : 'admin',
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: Container(
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: card2,
                            borderRadius: BorderRadius.circular(15)),
                        child: Text(u.isAdmin ? 'Admin soraw' : 'Admin banaw',
                            style: const TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GestureDetector(
                      onTap: () async {
                        await db
                            .collection('users')
                            .doc(u.uid)
                            .update({'banned': !u.banned});
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          showToast(context,
                              u.banned ? 'Unban kora hoyeche' : 'Ban kora hoyeche');
                        }
                      },
                      child: Container(
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: const Color(0xFF3A1626),
                            borderRadius: BorderRadius.circular(15)),
                        child: Text(u.banned ? 'Unban' : 'Ban',
                            style: const TextStyle(
                                color: Color(0xFFFF6B6B),
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () async {
                  await db.collection('users').doc(u.uid).delete();
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (context.mounted) {
                    showToast(context, 'User profile delete hoyeche');
                  }
                },
                child: Container(
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: const Color(0xFF3A1626),
                      borderRadius: BorderRadius.circular(15)),
                  child: const Text('Profile delete koro',
                      style: TextStyle(
                          color: Color(0xFFFF6B6B),
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageHeader(
            title: 'Admin',
            trailing: GestureDetector(
              onTap: () => _broadcast(context),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                decoration: BoxDecoration(
                  gradient:
                      const LinearGradient(colors: [purple, purple2]),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.speaker_2_fill,
                        color: Colors.white, size: 16),
                    SizedBox(width: 6),
                    Text('Broadcast',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 13)),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: db.collection('users').snapshots(),
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(color: purple));
                }
                final users = snap.data!.docs.map(AppUser.fromDoc).toList()
                  ..sort((a, b) => a.name.compareTo(b.name));
                final online = users.where((u) => u.online).length;
                final banned = users.where((u) => u.banned).length;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 24),
                  children: [
                    Row(
                      children: [
                        _stat('Total user', '${users.length}',
                            CupertinoIcons.person_2_fill),
                        const SizedBox(width: 10),
                        _stat('Online', '$online',
                            CupertinoIcons.circle_fill),
                        const SizedBox(width: 10),
                        _stat('Banned', '$banned', CupertinoIcons.nosign),
                      ],
                    ),
                    const SizedBox(height: 18),
                    _appControl(context),
                    const SizedBox(height: 18),
                    const Text('Sob user',
                        style: TextStyle(
                            color: textMain,
                            fontSize: 18,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    for (final u in users)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 5),
                        leading: Avatar(user: u, size: 48),
                        title: NameWithBadge(user: u, fontSize: 16),
                        subtitle: Text(
                            '@${u.username} • ${u.role}${u.banned ? ' • BANNED' : ''}',
                            style: TextStyle(
                                color: u.banned
                                    ? const Color(0xFFFF6B6B)
                                    : textDim)),
                        trailing: const Icon(CupertinoIcons.ellipsis_circle,
                            color: textDim),
                        onTap: u.uid == me.uid
                            ? null
                            : () => _userActions(context, u),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _appControl(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: db.collection('config').doc('app').snapshots(),
      builder: (context, snap) {
        final cfg = snap.data?.data() ?? <String, dynamic>{};
        final maintenance = cfg['maintenance'] == true;
        final force = cfg['forceUpdate'] == true;
        Future<void> setCfg(Map<String, dynamic> v) =>
            db.collection('config').doc('app').set(v, SetOptions(merge: true));
        Widget row(String label, bool val, ValueChanged<bool> onChanged) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                  child: Text(label,
                      style: const TextStyle(
                          color: textMain, fontWeight: FontWeight.w600))),
              CupertinoSwitch(
                  value: val, onChanged: onChanged, activeTrackColor: purple),
            ],
          );
        }

        return Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
              color: card, borderRadius: BorderRadius.circular(22)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('App control',
                  style: TextStyle(
                      color: textMain,
                      fontSize: 18,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              const Text('Current version: $appVersionName ($appVersionCode)',
                  style: TextStyle(color: textDim, fontSize: 12)),
              const SizedBox(height: 14),
              row('Maintenance mode', maintenance,
                  (v) => setCfg({'maintenance': v})),
              const SizedBox(height: 8),
              row('Force update', force, (v) => setCfg({'forceUpdate': v})),
              const SizedBox(height: 14),
              GradientButton(
                label: 'Update settings',
                onTap: () => _updateSettings(context, cfg),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _updateSettings(
      BuildContext context, Map<String, dynamic> cfg) async {
    final latestC = TextEditingController(
        text: '${(cfg['latestVersionCode'] as num?)?.toInt() ?? appVersionCode}');
    final minC = TextEditingController(
        text: '${(cfg['minVersionCode'] as num?)?.toInt() ?? 0}');
    final urlC =
        TextEditingController(text: (cfg['updateUrl'] ?? '').toString());
    final msgC = TextEditingController(
        text: (cfg['updateMessage'] ?? 'Notun version esheche, update koro')
            .toString());
    final maintC = TextEditingController(
        text: (cfg['maintenanceMessage'] ??
                'App maintenance cholche, ektu por asho')
            .toString());
    Widget field(String label, TextEditingController c,
        {TextInputType? type}) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: CupertinoTextField(
          controller: c,
          keyboardType: type,
          placeholder: label,
          style: const TextStyle(color: textMain),
          placeholderStyle: const TextStyle(color: textDim),
          decoration: BoxDecoration(
              color: card2, borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.all(12),
        ),
      );
    }

    final ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (_) => CupertinoAlertDialog(
        title: const Text('App update settings'),
        content: SingleChildScrollView(
          child: Column(children: [
            field('Latest version code', latestC,
                type: TextInputType.number),
            field('Min version code (force)', minC,
                type: TextInputType.number),
            field('Update APK link', urlC),
            field('Update message', msgC),
            field('Maintenance message', maintC),
          ]),
        ),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok == true) {
      await db.collection('config').doc('app').set({
        'latestVersionCode': int.tryParse(latestC.text.trim()) ?? 0,
        'minVersionCode': int.tryParse(minC.text.trim()) ?? 0,
        'updateUrl': urlC.text.trim(),
        'updateMessage': msgC.text.trim(),
        'maintenanceMessage': maintC.text.trim(),
      }, SetOptions(merge: true));
      if (context.mounted) showToast(context, 'Settings save hoyeche');
    }
  }

  Widget _stat(String label, String value, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
            color: card, borderRadius: BorderRadius.circular(20)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: purple, size: 20),
            const SizedBox(height: 9),
            Text(value,
                style: const TextStyle(
                    color: textMain,
                    fontSize: 23,
                    fontWeight: FontWeight.w800)),
            Text(label,
                style: const TextStyle(color: textDim, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}
