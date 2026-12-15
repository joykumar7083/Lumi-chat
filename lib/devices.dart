part of 'main.dart';

// ---------------------------------------------------------------------------
// v1.11: device sessions, login alerts, saved-device account switching,
// remote logout, and the Messenger-style chat info page.
//
// Sessions: users/{uid}/sessions/{deviceId}
//   {model, platform, appVersion, fcmToken, createdAt, lastSeen, revoked}
// Saved accounts live ONLY in flutter_secure_storage (never plain prefs),
// and only after the user opts in with "Save this device" at login.
// ---------------------------------------------------------------------------

const FlutterSecureStorage _secure = FlutterSecureStorage();
const String _savedAccountsKey = 'lumi_saved_accounts';
const String _deviceIdKey = 'lumi_device_id';

/// Set just before a manual sign-in / silent switch so session
/// registration knows this is a fresh login (clears a revoked flag)
/// rather than an app restart with a remotely-logged-out session.
bool justSignedInFresh = false;

class SavedAccount {
  final String email;
  final String password;
  final String name;
  final String username;
  final String photoUrl;
  const SavedAccount({
    required this.email,
    required this.password,
    this.name = '',
    this.username = '',
    this.photoUrl = '',
  });
  Map<String, dynamic> toJson() => {
        'email': email,
        'password': password,
        'name': name,
        'username': username,
        'photoUrl': photoUrl,
      };
  factory SavedAccount.fromJson(Map<String, dynamic> j) => SavedAccount(
        email: (j['email'] ?? '').toString(),
        password: (j['password'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        username: (j['username'] ?? '').toString(),
        photoUrl: (j['photoUrl'] ?? '').toString(),
      );
}

Future<List<SavedAccount>> savedAccounts() async {
  try {
    final raw = await _secure.read(key: _savedAccountsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => SavedAccount.fromJson(
            Map<String, dynamic>.from(e as Map)))
        .where((a) => a.email.isNotEmpty && a.password.isNotEmpty)
        .toList();
  } catch (_) {
    return [];
  }
}

Future<void> _writeSavedAccounts(List<SavedAccount> accounts) async {
  try {
    await _secure.write(
        key: _savedAccountsKey,
        value: jsonEncode(accounts.map((a) => a.toJson()).toList()));
  } catch (_) {}
}

/// Save (or refresh) an account on this device. Called only when the
/// user opted in at login.
Future<void> saveAccountOnDevice(String email, String password) async {
  var name = '';
  var username = '';
  var photoUrl = '';
  try {
    final uid = auth.currentUser?.uid;
    if (uid != null) {
      final d = await db.collection('users').doc(uid).get();
      name = (d.data()?['name'] ?? '').toString();
      username = (d.data()?['username'] ?? '').toString();
      photoUrl = (d.data()?['photoUrl'] ?? '').toString();
    }
  } catch (_) {}
  final accounts = await savedAccounts();
  accounts.removeWhere((a) => a.email.toLowerCase() == email.toLowerCase());
  accounts.insert(
      0,
      SavedAccount(
          email: email,
          password: password,
          name: name,
          username: username,
          photoUrl: photoUrl));
  await _writeSavedAccounts(accounts);
}

Future<void> removeSavedAccount(String email) async {
  final accounts = await savedAccounts();
  accounts.removeWhere((a) => a.email.toLowerCase() == email.toLowerCase());
  await _writeSavedAccounts(accounts);
}

/// Stable per-install device id, kept in secure storage.
Future<String> lumiDeviceId() async {
  try {
    final existing = await _secure.read(key: _deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final rnd = math.Random.secure();
    final id =
        List.generate(16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'))
            .join();
    await _secure.write(key: _deviceIdKey, value: id);
    return id;
  } catch (_) {
    return 'unknown-device';
  }
}

Future<String> lumiDeviceModel() async {
  try {
    if (Platform.isAndroid) {
      final info = await DeviceInfoPlugin().androidInfo;
      final model = info.model.trim();
      final maker = info.manufacturer.trim();
      final label = model.isEmpty
          ? 'Android device'
          : (maker.isNotEmpty &&
                  !model.toLowerCase().startsWith(maker.toLowerCase())
              ? '$maker $model'
              : model);
      return '$label (Android ${info.version.release})';
    }
    if (Platform.isIOS) {
      final info = await DeviceInfoPlugin().iosInfo;
      return '${info.name} (${info.model})';
    }
  } catch (_) {}
  return Platform.isAndroid ? 'Android device' : 'Device';
}

/// Push to one FCM token through the Worker (used for other devices).
Future<void> pushToToken(String token, String title, String body,
    {Map<String, String> data = const {}}) async {
  if (token.isEmpty) return;
  try {
    await http
        .post(
          Uri.parse('$r2UploadEndpoint/notify'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'token': token,
            'title': title,
            'body': body,
            'data': {...data, 'title': title, 'body': body},
          }),
        )
        .timeout(const Duration(seconds: 10));
  } catch (_) {}
}

/// Register/refresh this device's session. Returns false when this
/// session was remotely logged out and this is not a fresh login —
/// the caller must sign out. On a brand-new device, sends a login
/// alert (in-app notification + push to the account's other devices).
Future<bool> registerSession(AppUser me, {required bool freshLogin}) async {
  try {
    final deviceId = await lumiDeviceId();
    final model = await lumiDeviceModel();
    String token = '';
    try {
      token = await FirebaseMessaging.instance.getToken() ?? '';
    } catch (_) {}
    final ref = db
        .collection('users')
        .doc(me.uid)
        .collection('sessions')
        .doc(deviceId);
    final snap = await ref.get();
    final isNew = !snap.exists;
    final wasRevoked = snap.data()?['revoked'] == true;
    if (wasRevoked && !freshLogin) return false;
    await ref.set({
      'model': model,
      'platform': Platform.isAndroid ? 'Android' : Platform.operatingSystem,
      'appVersion': appVersionName,
      'fcmToken': token,
      'revoked': false,
      'lastSeen': FieldValue.serverTimestamp(),
      if (isNew) 'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (isNew) {
      final now = DateTime.now();
      final hh = now.hour % 12 == 0 ? 12 : now.hour % 12;
      final mm = now.minute.toString().padLeft(2, '0');
      final when =
          '${now.day}/${now.month}/${now.year} $hh:$mm ${now.hour >= 12 ? 'PM' : 'AM'}';
      final text = 'New login on $model at $when. '
          'If this was not you, open Settings > Devices and log it out.';
      // In-app alert (visible on every device).
      try {
        await db.collection('notifications').add({
          'toUid': me.uid,
          'fromUid': me.uid,
          'fromName': 'Lumi Chat Security',
          'fromPhoto': '',
          'type': 'login_alert',
          'text': text,
          'targetId': deviceId,
          'postId': '',
          'commentId': '',
          'read': false,
          'createdAt': FieldValue.serverTimestamp(),
        });
      } catch (_) {}
      // Push to the account's other devices.
      try {
        final sessions = await db
            .collection('users')
            .doc(me.uid)
            .collection('sessions')
            .get();
        for (final s in sessions.docs) {
          if (s.id == deviceId) continue;
          if (s.data()['revoked'] == true) continue;
          final t = (s.data()['fcmToken'] ?? '').toString();
          if (t.isNotEmpty && t != token) {
            await pushToToken(t, 'New login to Lumi Chat', text,
                data: {'type': 'login_alert'});
          }
        }
      } catch (_) {}
    }
    return true;
  } catch (_) {
    return true; // Never lock the user out on a session-check error.
  }
}

// ---------------------------------------------------------------------------
// Settings > Devices (remote logout)
// ---------------------------------------------------------------------------

class DevicesPage extends StatelessWidget {
  final AppUser me;
  const DevicesPage({super.key, required this.me});

  Future<void> _logoutSession(
      BuildContext context, DocumentReference<Map<String, dynamic>> ref,
      String model) async {
    final ok = await lumiConfirm(context, 'Log out this device?',
        '$model will be signed out of your account.',
        action: 'Log out', destructive: true);
    if (!ok) return;
    await ref.set({
      'revoked': true,
      'revokedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (context.mounted) showToast(context, 'Device logged out');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Devices'),
      body: FutureBuilder<String>(
        future: lumiDeviceId(),
        builder: (context, idSnap) {
          final myDevice = idSnap.data ?? '';
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db
                .collection('users')
                .doc(me.uid)
                .collection('sessions')
                .snapshots(),
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Center(
                    child: CircularProgressIndicator(color: purple));
              }
              final docs = [...snap.data!.docs]..sort((a, b) =>
                  ((b.data()['lastSeen'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0)
                      .compareTo((a.data()['lastSeen'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0));
              final others = docs
                  .where((d) =>
                      d.id != myDevice && d.data()['revoked'] != true)
                  .toList();
              return ListView(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 30),
                  children: [
                    const Text(
                        'Devices signed in to your account. '
                        'Log out any device you do not recognize.',
                        style: TextStyle(color: textDim, height: 1.5)),
                    const SizedBox(height: 16),
                    if (docs.isEmpty)
                      const EmptyState(
                        icon: CupertinoIcons.device_phone_portrait,
                        title: 'No devices yet',
                        subtitle:
                            'Your signed-in devices will appear here.',
                      ),
                    for (final d in docs)
                      _deviceCard(context, d, d.id == myDevice),
                    if (others.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      GradientButton(
                        label: 'Log out all other devices',
                        onTap: () async {
                          final ok = await lumiConfirm(
                              context,
                              'Log out all other devices?',
                              'Every other device will be signed out. '
                                  'This device stays signed in.',
                              action: 'Log out all',
                              destructive: true);
                          if (!ok) return;
                          final batch = db.batch();
                          for (final d in others) {
                            batch.set(
                                d.reference,
                                {
                                  'revoked': true,
                                  'revokedAt':
                                      FieldValue.serverTimestamp(),
                                },
                                SetOptions(merge: true));
                          }
                          await batch.commit();
                          if (context.mounted) {
                            showToast(
                                context, 'All other devices logged out');
                          }
                        },
                      ),
                    ],
                  ]);
            },
          );
        },
      ),
    );
  }

  Widget _deviceCard(BuildContext context,
      QueryDocumentSnapshot<Map<String, dynamic>> d, bool isThis) {
    final data = d.data();
    final model = (data['model'] ?? 'Device').toString();
    final revoked = data['revoked'] == true;
    final lastSeen = data['lastSeen'] as Timestamp?;
    final created = data['createdAt'] as Timestamp?;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: GlowCard(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                accentColors.$1.withValues(alpha: 0.35),
                accentColors.$2.withValues(alpha: 0.18),
              ]),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Icon(CupertinoIcons.device_phone_portrait,
                color: accentColors.$1, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(model,
                          maxLines: 2,
                          style: const TextStyle(
                              color: textMain,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800)),
                    ),
                    if (isThis) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF22C55E)
                              .withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text('This device',
                            style: TextStyle(
                                color: Color(0xFF22C55E),
                                fontSize: 11,
                                fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 4),
                  Text(
                    revoked
                        ? 'Logged out'
                        : 'Last active ${lastSeen == null ? 'recently' : timeLabel(lastSeen)}'
                            '${created == null ? '' : ' - since ${timeLabel(created)}'}',
                    style: const TextStyle(color: textDim, fontSize: 12.5),
                  ),
                ]),
          ),
          if (!isThis && !revoked)
            TextButton(
              onPressed: () => _logoutSession(context, d.reference, model),
              child: const Text('Log out',
                  style: TextStyle(
                      color: Color(0xFFFF6B6B),
                      fontWeight: FontWeight.w800)),
            ),
          if (revoked)
            IconButton(
              icon: const Icon(CupertinoIcons.trash_fill,
                  color: textDim, size: 19),
              tooltip: 'Remove',
              onPressed: () => d.reference.delete(),
            ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Messenger-style chat info page (dark premium)
// ---------------------------------------------------------------------------

class ChatInfoPage extends StatefulWidget {
  final AppUser me;
  final AppUser other;
  const ChatInfoPage({super.key, required this.me, required this.other});
  @override
  State<ChatInfoPage> createState() => _ChatInfoPageState();
}

class _ChatInfoPageState extends State<ChatInfoPage> {
  int _tab = 0; // 0 shared media, 1 links & files

  AppUser get me => widget.me;
  DocumentReference<Map<String, dynamic>> get convRef => db
      .collection('conversations')
      .doc(convIdFor(me.uid, widget.other.uid));

  Future<void> _toggleMute(bool muted) async {
    await convRef.set({
      'participants': sortedPair(me.uid, widget.other.uid),
      'mutedBy': muted
          ? FieldValue.arrayRemove([me.uid])
          : FieldValue.arrayUnion([me.uid]),
    }, SetOptions(merge: true));
    if (mounted) {
      showToast(context, muted ? 'Notifications on' : 'Notifications muted');
    }
  }

  Future<void> _customize(AppUser other) async {
    final colors = <int>[
      0xFF151A2E, 0xFF3B0764, 0xFF500724, 0xFF052E16,
      0xFF082F49, 0xFF451A03, 0xFF111827, 0xFF4A044E,
    ];
    await lumiSheet<void>(context,
        title: 'Customize',
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Theme color',
                  style: TextStyle(
                      color: textDim, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Wrap(spacing: 14, runSpacing: 14, children: [
                for (final c in colors)
                  GestureDetector(
                    onTap: () async {
                      await convRef.set({
                        'participants': sortedPair(me.uid, other.uid),
                        'themeColor': c,
                      }, SetOptions(merge: true));
                      if (context.mounted) Navigator.pop(context);
                      if (mounted) showToast(context, 'Chat theme set');
                    },
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(color: purple, width: 2),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              MenuRow(
                icon: CupertinoIcons.textformat_size,
                title: 'Font size',
                subtitle:
                    '${(prefDouble('fontScale') * 100).round()}% - applies everywhere',
                onTap: () async {
                  var v = prefDouble('fontScale');
                  await lumiSheet<void>(context,
                      title: 'Font size',
                      child: StatefulBuilder(
                          builder: (ctx, setSheet) => Column(children: [
                                Slider(
                                  value: v,
                                  min: 0.85,
                                  max: 1.3,
                                  divisions: 9,
                                  activeColor: accentColors.$1,
                                  label: '${(v * 100).round()}%',
                                  onChanged: (x) => setSheet(() => v = x),
                                ),
                                Text('Preview text Aa Bb Cc',
                                    style: TextStyle(
                                        color: textMain, fontSize: 17 * v)),
                                const SizedBox(height: 16),
                                GradientButton(
                                    label: 'Apply',
                                    onTap: () async {
                                      await setSetting(me, 'fontScale', v);
                                      if (ctx.mounted) Navigator.pop(ctx);
                                    }),
                              ])));
                },
              ),
              MenuRow(
                icon: CupertinoIcons.photo_fill,
                title: 'Chat wallpaper',
                subtitle: 'Your own photo for this chat',
                color: const Color(0xFFEC4899),
                onTap: () =>
                    chatWallpaperFlow(context, me, convId: convRef.id),
              ),
            ]));
  }

  Future<void> _disappearing() async {
    final cur = prefDouble('disappearHours');
    final picked = await lumiSheet<int>(context,
        title: 'Disappearing messages',
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final h in [0, 1, 24, 168])
            ListTile(
              leading: Icon(
                  cur == h
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.timer,
                  color: accentColors.$1),
              title: Text(
                  h == 0
                      ? 'Off'
                      : h == 1
                          ? 'After 1 hour'
                          : h == 24
                              ? 'After 24 hours'
                              : 'After 7 days',
                  style: const TextStyle(color: textMain)),
              onTap: () => Navigator.pop(context, h),
            ),
        ]));
    if (picked != null) {
      await setPref('disappearHours', picked);
      if (mounted) {
        setState(() {});
        showToast(
            context,
            picked == 0
                ? 'Disappearing messages off'
                : 'New messages will disappear');
      }
    }
  }

  Future<void> _privacy(AppUser other, bool muted) async {
    await lumiSheet<void>(context,
        title: 'Privacy & safety',
        child: StreamBuilder<bool>(
          stream: blockedEitherStream(me.uid, other.uid),
          builder: (context, bs) {
            final iBlocked = bs.data ?? false;
            return Column(mainAxisSize: MainAxisSize.min, children: [
              MenuRow(
                icon: CupertinoIcons.bell_slash_fill,
                title: muted ? 'Unmute notifications' : 'Mute notifications',
                onTap: () => _toggleMute(muted),
              ),
              FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: db.collection('users').doc(me.uid).get(),
                builder: (context, snap) {
                  final settings =
                      (snap.data?.data()?['settings'] as Map?) ??
                          const <String, dynamic>{};
                  final restricted = List<String>.from(
                      settings['restrictedUsers'] ?? const []);
                  final isRestricted = restricted.contains(other.uid);
                  return MenuRow(
                    icon: CupertinoIcons.eye_slash_fill,
                    title: isRestricted ? 'Unrestrict' : 'Restrict',
                    subtitle: isRestricted
                        ? 'Their notifications are limited'
                        : 'Limit their notifications and activity',
                    color: const Color(0xFFF59E0B),
                    onTap: () async {
                      final next = [...restricted];
                      if (isRestricted) {
                        next.remove(other.uid);
                      } else {
                        next.add(other.uid);
                      }
                      await setSetting(me, 'restrictedUsers', next);
                      if (context.mounted) Navigator.pop(context);
                      if (mounted) {
                        showToast(context,
                            isRestricted ? 'Unrestricted' : 'Restricted');
                      }
                    },
                  );
                },
              ),
              MenuRow(
                icon: CupertinoIcons.flag_fill,
                title: 'Report',
                color: const Color(0xFFF59E0B),
                onTap: () => reportContent(context, me,
                    type: 'user',
                    targetId: other.uid,
                    targetUid: other.uid,
                    preview: '@${other.username}'),
              ),
              MenuRow(
                icon: CupertinoIcons.nosign,
                title: iBlocked ? 'Unblock' : 'Block',
                subtitle: iBlocked
                    ? null
                    : 'They will see "Account not found"',
                color: const Color(0xFFFF6B6B),
                onTap: () async {
                  if (iBlocked) {
                    await unblockUser(me.uid, other.uid);
                    if (context.mounted) Navigator.pop(context);
                    if (mounted) showToast(context, '${other.name} unblocked');
                  } else {
                    final ok = await confirmDialog(context,
                        'Block ${other.name}?',
                        'They will not be able to message you and will '
                            'see "Account not found".',
                        action: 'Block',
                        destructive: true);
                    if (ok) {
                      await blockUser(me.uid, other.uid);
                      if (context.mounted) Navigator.pop(context);
                      if (mounted) showToast(context, '${other.name} blocked');
                    }
                  }
                },
              ),
            ]);
          },
        ));
  }

  Future<void> _options(AppUser other, Map<String, dynamic> conv) async {
    final pinned =
        List<String>.from(conv['pinnedBy'] ?? const []).contains(me.uid);
    final vanishOn = conv['vanishMode'] == true;
    await lumiSheet<void>(context,
        title: 'Options',
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          MenuRow(
            icon: CupertinoIcons.pin_fill,
            title: pinned ? 'Unpin chat' : 'Pin chat',
            onTap: () async {
              await convRef.set({
                'participants': sortedPair(me.uid, other.uid),
                'pinnedBy': pinned
                    ? FieldValue.arrayRemove([me.uid])
                    : FieldValue.arrayUnion([me.uid]),
              }, SetOptions(merge: true));
              if (context.mounted) Navigator.pop(context);
              if (mounted) {
                showToast(context, pinned ? 'Chat unpinned' : 'Chat pinned');
              }
            },
          ),
          MenuRow(
            icon: CupertinoIcons.timer_fill,
            title: vanishOn ? 'Turn off vanish mode' : 'Vanish mode',
            subtitle: 'Messages disappear after being seen',
            onTap: () async {
              await convRef.set({
                'participants': sortedPair(me.uid, other.uid),
                'vanishMode': !vanishOn,
              }, SetOptions(merge: true));
              if (context.mounted) Navigator.pop(context);
              if (mounted) {
                showToast(
                    context, vanishOn ? 'Vanish mode off' : 'Vanish mode on');
              }
            },
          ),
          MenuRow(
            icon: CupertinoIcons.mail,
            title: 'Send mail',
            color: const Color(0xFFEC4899),
            onTap: () {
              Navigator.pop(context);
              Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) =>
                          ComposeMailPage(me: me, toUser: other)));
            },
          ),
          MenuRow(
            icon: CupertinoIcons.doc_on_doc,
            title: 'Export chat (copy)',
            onTap: () async {
              final snap = await convRef
                  .collection('messages')
                  .orderBy('createdAt')
                  .limit(500)
                  .get();
              final buf = StringBuffer('Lumi Chat export - ${other.name}\n\n');
              for (final d in snap.docs) {
                final m = d.data();
                buf.writeln(
                    '${m['senderName'] ?? ''}: ${(m['text'] ?? '').toString().isEmpty ? '[${m['type']}]' : m['text']}');
              }
              await Clipboard.setData(ClipboardData(text: buf.toString()));
              if (context.mounted) Navigator.pop(context);
              if (mounted) showToast(context, 'Chat copied to clipboard');
            },
          ),
          MenuRow(
            icon: CupertinoIcons.clock_fill,
            title: 'Schedule message',
            onTap: () {
              Navigator.pop(context);
              scheduleMessageFlow(context, me,
                  toUid: other.uid, toName: other.name);
            },
          ),
        ]));
  }

  Future<void> _nickname(String current) async {
    final t = await lumiTextDialog(context,
        title: 'Set nickname',
        initial: current,
        hint: 'Nickname (empty to clear)',
        action: 'Save');
    if (t != null) {
      await convRef.set({
        'participants': sortedPair(me.uid, widget.other.uid),
        'nicknames': {me.uid: t.trim()},
      }, SetOptions(merge: true));
      if (mounted) showToast(context, 'Nickname saved');
    }
  }

  Widget _actionBtn(
      IconData icon, String label, VoidCallback onTap, Color color) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                color.withValues(alpha: 0.32),
                color.withValues(alpha: 0.14),
              ]),
              shape: BoxShape.circle,
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Icon(icon, color: color, size: 25),
          ),
          const SizedBox(height: 8),
          Text(label,
              style: const TextStyle(
                  color: textMain,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AppUser?>(
      stream: userStream(widget.other.uid),
      builder: (context, usnap) {
        final other = usnap.data ?? widget.other;
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: convRef.snapshots(),
          builder: (context, csnap) {
            final conv = csnap.data?.data() ?? <String, dynamic>{};
            final nickname =
                ((conv['nicknames'] as Map?)?[me.uid] ?? '').toString();
            final muted =
                List<String>.from(conv['mutedBy'] ?? const []).contains(me.uid);
            final disappear = prefDouble('disappearHours');
            return Scaffold(
              appBar: AppBar(
                backgroundColor: bg,
                elevation: 0,
                leading: IconButton(
                  icon: const Icon(CupertinoIcons.back, color: textMain),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              body: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
                  children: [
                    Center(
                      child: GestureDetector(
                        onTap: other.photoUrl.isEmpty
                            ? null
                            : () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        ImageViewerPage(url: other.photoUrl))),
                        child: Avatar(user: other, size: 112),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(child: NameWithBadge(user: other, fontSize: 25)),
                    const SizedBox(height: 5),
                    Center(
                      child: ValueListenableBuilder<Set<String>>(
                        valueListenable: blockedEitherUids,
                        builder: (context, blocked, _) => Text(
                            nickname.isNotEmpty ||
                                    blocked.contains(other.uid)
                                ? '${nickname.isNotEmpty ? '$nickname - ' : ''}@${other.username}'
                                : '@${other.username} - ${lastSeenLabel(other)}',
                            style: const TextStyle(color: textDim)),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Row(children: [
                      _actionBtn(
                          CupertinoIcons.person_fill,
                          'Profile',
                          () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => UserProfilePage(
                                      me: me, other: other))),
                          accentColors.$1),
                      _actionBtn(
                          CupertinoIcons.search,
                          'Search',
                          () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => GlobalMessageSearchPage(
                                      me: me, convId: convRef.id))),
                          const Color(0xFF38BDF8)),
                      _actionBtn(
                          muted
                              ? CupertinoIcons.bell_slash_fill
                              : CupertinoIcons.bell_fill,
                          muted ? 'Unmute' : 'Mute',
                          () => _toggleMute(muted),
                          const Color(0xFFF5C542)),
                      _actionBtn(CupertinoIcons.ellipsis, 'Options',
                          () => _options(other, conv),
                          const Color(0xFFEC4899)),
                    ]),
                    const SizedBox(height: 22),
                    GlowCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 8),
                      child: Column(children: [
                        MenuRow(
                          icon: CupertinoIcons.paintbrush_fill,
                          title: 'Customize',
                          subtitle: 'Theme, font and wallpaper',
                          color: accentColors.$1,
                          onTap: () => _customize(other),
                        ),
                        MenuRow(
                          icon: CupertinoIcons.timer,
                          title: 'Disappearing messages',
                          subtitle: disappear <= 0
                              ? 'Off'
                              : disappear == 1
                                  ? 'After 1 hour'
                                  : disappear == 24
                                      ? 'After 24 hours'
                                      : 'After 7 days',
                          color: const Color(0xFF2DD4BF),
                          onTap: _disappearing,
                        ),
                        MenuRow(
                          icon: CupertinoIcons.lock_fill,
                          title: 'Privacy & safety',
                          subtitle: 'Block, report, restrict',
                          color: const Color(0xFFF59E0B),
                          onTap: () => _privacy(other, muted),
                        ),
                        MenuRow(
                          icon: CupertinoIcons.person_crop_circle,
                          title: 'Nicknames',
                          subtitle: nickname.isEmpty
                              ? 'Set a nickname for ${other.name}'
                              : nickname,
                          color: const Color(0xFF38BDF8),
                          onTap: () => _nickname(nickname),
                        ),
                        MenuRow(
                          icon: CupertinoIcons.person_3_fill,
                          title: 'Create a group chat',
                          subtitle: 'Start a group with ${other.name}',
                          color: const Color(0xFFEC4899),
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => CreateGroupPage(
                                      me: me,
                                      initialSelectedUid: other.uid))),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 22),
                    Row(children: [
                      _tabBtn(0, CupertinoIcons.photo_fill, 'Shared media'),
                      const SizedBox(width: 10),
                      _tabBtn(1, CupertinoIcons.link, 'Links & files'),
                    ]),
                    const SizedBox(height: 16),
                    _sharedTab(other),
                  ]),
            );
          },
        );
      },
    );
  }

  Widget _tabBtn(int index, IconData icon, String label) {
    final selected = _tab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    colors: [accentColors.$1, accentColors.$2])
                : null,
            color: selected ? null : card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color: selected ? Colors.transparent : const Color(0xFF232B4D)),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon,
                color: selected ? Colors.white : textDim, size: 18),
            const SizedBox(width: 8),
            Text(label,
                style: TextStyle(
                    color: selected ? Colors.white : textDim,
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5)),
          ]),
        ),
      ),
    );
  }

  Widget _sharedTab(AppUser other) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: convRef
          .collection('messages')
          .orderBy('createdAt', descending: true)
          .limit(300)
          .snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Padding(
            padding: EdgeInsets.all(30),
            child: Center(child: CircularProgressIndicator(color: purple)),
          );
        }
        final msgs = snap.data!.docs.map((d) => d.data()).toList();
        if (_tab == 0) {
          final media = msgs
              .where((m) =>
                  (m['imageUrl'] ?? '').toString().isNotEmpty &&
                  m['viewOnce'] != true)
              .toList();
          if (media.isEmpty) {
            return const EmptyState(
              icon: CupertinoIcons.photo,
              title: 'Shared media',
              subtitle:
                  'Photos and videos shared in this chat will appear here.',
            );
          }
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, crossAxisSpacing: 6, mainAxisSpacing: 6),
            itemCount: media.length,
            itemBuilder: (context, i) {
              final m = media[i];
              final url = (m['imageUrl'] ?? '').toString();
              final isVideo = m['type'] == 'video';
              return GestureDetector(
                onTap: () {
                  if (isVideo) {
                    launchUrl(Uri.parse(url),
                        mode: LaunchMode.externalApplication);
                  } else {
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => ImageViewerPage(url: url)));
                  }
                },
                onLongPress: () => downloadMedia(context, url,
                    kind: isVideo ? 'video' : 'image'),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.network(url, fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                            color: card2,
                            child: const Icon(CupertinoIcons.photo,
                                color: textDim))),
                    if (isVideo)
                      const Center(
                          child: Icon(CupertinoIcons.play_circle_fill,
                              color: Colors.white, size: 34)),
                  ]),
                ),
              );
            },
          );
        }
        // Links & files tab.
        final linkRe = RegExp(r'https?://[^\s]+');
        final rows = <Widget>[];
        for (final m in msgs) {
          final text = (m['text'] ?? '').toString();
          for (final match in linkRe.allMatches(text)) {
            final url = match.group(0)!;
            rows.add(MenuRow(
              icon: CupertinoIcons.link,
              title: url,
              subtitle: timeLabel(m['createdAt'] as Timestamp?),
              color: const Color(0xFF38BDF8),
              onTap: () => launchUrl(Uri.parse(url),
                  mode: LaunchMode.externalApplication),
              trailing: IconButton(
                icon: const Icon(CupertinoIcons.doc_on_doc,
                    color: textDim, size: 18),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (context.mounted) showToast(context, 'Link copied');
                },
              ),
            ));
          }
          final audio = (m['audioUrl'] ?? '').toString();
          if (audio.isNotEmpty) {
            rows.add(MenuRow(
              icon: CupertinoIcons.mic_fill,
              title: 'Voice message',
              subtitle:
                  '${m['durationSec'] ?? 0}s - ${timeLabel(m['createdAt'] as Timestamp?)}',
              color: accentColors.$1,
              onTap: () => downloadMedia(context, audio, kind: 'voice'),
              trailing: const Icon(CupertinoIcons.arrow_down_circle,
                  color: textDim, size: 20),
            ));
          }
        }
        if (rows.isEmpty) {
          return const EmptyState(
            icon: CupertinoIcons.link,
            title: 'Links & files',
            subtitle: 'Links and voice files shared here will appear here.',
          );
        }
        return GlowCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Column(children: rows),
        );
      },
    );
  }
}
