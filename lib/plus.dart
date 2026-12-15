part of 'main.dart';

// ---------------------------------------------------------------------------
// v1.10 plus layer: legacy-account backfill, admin notifications, sounds
// (call tune / ringtone / notification tones), custom chat wallpaper,
// password change, in-app mail, and extra working settings/tools.
// ---------------------------------------------------------------------------

/// Old accounts may miss fields newer code/rules expect (badge, role,
/// banned, settings...). Backfill defaults once per session (merge, so
/// existing values are never overwritten with different ones except the
/// missing defaults below, which only fill absent keys client-side).
Future<void> backfillProfile(AppUser me) async {
  try {
    final ref = db.collection('users').doc(me.uid);
    final snap = await ref.get();
    final d = snap.data() ?? <String, dynamic>{};
    final fill = <String, dynamic>{};
    void put(String k, dynamic v) {
      if (!d.containsKey(k) || d[k] == null) fill[k] = v;
    }

    put('badge', 'none');
    put('role', 'user');
    put('banned', false);
    put('bio', '');
    put('photoUrl', '');
    put('songTitle', '');
    put('songUrl', '');
    put('isPrivate', false);
    put('followerListVisibility', 'everyone');
    put('profileViews', 0);
    put('showBadgeName', false);
    put('shadowMuted', false);
    put('postingLimited', false);
    put('settings', <String, dynamic>{});
    put('email', auth.currentUser?.email ?? '');
    // Force-logout flag set by admin: sign out once, then clear it.
    if (d['forceLogout'] == true) {
      await ref.set({'forceLogout': false}, SetOptions(merge: true));
      await lumiSignOut();
      return;
    }
    // Temporary ban expiry: auto-unban when the time has passed.
    final until = d['banUntil'] as Timestamp?;
    if (d['banned'] == true &&
        until != null &&
        until.toDate().isBefore(DateTime.now())) {
      fill['banned'] = false;
      fill['banReason'] = '';
      fill['banUntil'] = null;
    }
    if (fill.isNotEmpty) await ref.set(fill, SetOptions(merge: true));
  } catch (_) {}
}

/// Notify every admin (in-app + push) with full details. Used for ban
/// appeals and verified-badge applications.
Future<void> notifyAdmins(AppUser from, String type, String text,
    {String targetId = ''}) async {
  try {
    final admins =
        await db.collection('users').where('role', isEqualTo: 'admin').limit(50).get();
    for (final a in admins.docs) {
      if (a.id == from.uid) continue;
      // Direct write (bypasses receiver mute/settings on purpose:
      // admin review requests must always arrive).
      await db.collection('notifications').add({
        'toUid': a.id,
        'fromUid': from.uid,
        'fromName': from.name,
        'fromPhoto': from.photoUrl,
        'type': type,
        'text': text,
        'targetId': targetId,
        'postId': '',
        'commentId': '',
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });
      pushNotify(a.id, 'Lumi Chat Admin', text,
          data: {'type': type, 'fromUid': from.uid, 'targetId': targetId});
    }
  } catch (_) {}
}

// ---------------------------------------------------------------------------
// Sounds: tones are synthesized in Dart at runtime (PCM WAV bytes written
// once to the app documents dir, then played from file). No bundled audio
// assets, so nothing binary needs to ship with the code.
// ---------------------------------------------------------------------------

final AudioPlayer _ringPlayer = AudioPlayer();
final AudioPlayer _tonePlayer = AudioPlayer();

const List<(String, String)> ringtoneOptions = [
  ('ringtone1', 'Aurora'),
  ('ringtone2', 'Moonbell'),
  ('ringtone3', 'Playful'),
  ('none', 'Silent'),
];
const List<(String, String)> notifSoundOptions = [
  ('notif1', 'Ding Dong'),
  ('notif2', 'Rise'),
  ('notif3', 'Chime'),
  ('notif4', 'Pop'),
  ('notif5', 'Marimba'),
  ('none', 'Silent'),
];

/// One note: (frequency Hz, start sec, duration sec). Frequency 0 = rest.
/// A second simultaneous frequency (ringback dual tone) uses [freq2].
typedef _Note = ({double freq, double freq2, double start, double dur});

_Note _n(double freq, double start, double dur, [double freq2 = 0]) =>
    (freq: freq, freq2: freq2, start: start, dur: dur);

/// Melodies for every sound, matching the original generated tones:
/// ringtone1-3 (4s loops), ringback (440+480Hz, 1s on / 1s off x2),
/// notif1-5, sent (rising sweep) and received (falling two-tone).
final Map<String, ({double total, List<_Note> notes})> _toneDefs = {
  'ringtone1': (
    total: 4.0,
    notes: [
      for (var r = 0; r < 2; r++) ...[
        _n(659.25, r * 2.0, 0.22), // E5
        _n(783.99, r * 2.0 + 0.22, 0.22), // G5
        _n(880.00, r * 2.0 + 0.44, 0.22), // A5
        _n(1046.50, r * 2.0 + 0.66, 0.34), // C6
        _n(880.00, r * 2.0 + 1.00, 0.22),
        _n(1046.50, r * 2.0 + 1.22, 0.22),
        _n(783.99, r * 2.0 + 1.44, 0.22),
        _n(659.25, r * 2.0 + 1.66, 0.34),
      ],
    ],
  ),
  'ringtone2': (
    total: 4.0,
    notes: [
      _n(880.00, 0.0, 0.45), // A5
      _n(1174.66, 0.45, 0.45), // D6
      _n(1318.51, 0.90, 0.45), // E6
      _n(1046.50, 1.35, 0.45), // C6
      _n(880.00, 1.80, 0.45),
      _n(783.99, 2.25, 0.45), // G5
      _n(659.25, 2.70, 0.45), // E5
      _n(880.00, 3.15, 0.80),
    ],
  ),
  'ringtone3': (
    total: 4.0,
    notes: [
      _n(783.99, 0.0, 0.20), // G5
      _n(880.00, 0.20, 0.20), // A5
      _n(1046.50, 0.40, 0.20), // C6
      _n(1174.66, 0.60, 0.30), // D6
      _n(1046.50, 0.90, 0.20),
      _n(880.00, 1.10, 0.30),
      _n(783.99, 1.40, 0.20),
      _n(659.25, 1.60, 0.30), // E5
      _n(783.99, 1.90, 0.20),
      _n(880.00, 2.10, 0.30),
      _n(783.99, 2.40, 0.20),
      _n(880.00, 2.60, 0.20),
      _n(1046.50, 2.80, 0.20),
      _n(1318.51, 3.00, 0.35), // E6
      _n(1174.66, 3.35, 0.35),
      _n(1046.50, 3.70, 0.30),
    ],
  ),
  'ringback': (
    total: 4.0,
    notes: [
      _n(440, 0.0, 1.0, 480),
      _n(440, 2.0, 1.0, 480),
    ],
  ),
  'notif1': (
    total: 0.75,
    notes: [_n(1318.51, 0.0, 0.35), _n(1046.50, 0.35, 0.40)],
  ),
  'notif2': (
    total: 0.65,
    notes: [
      _n(783.99, 0.0, 0.18),
      _n(987.77, 0.18, 0.18),
      _n(1174.66, 0.36, 0.29),
    ],
  ),
  'notif3': (
    total: 0.90,
    notes: [
      _n(880.00, 0.0, 0.15),
      _n(1318.51, 0.15, 0.20),
      _n(1046.50, 0.35, 0.15),
      _n(880.00, 0.50, 0.15),
      _n(1318.51, 0.65, 0.25),
    ],
  ),
  'notif4': (
    total: 0.45,
    notes: [
      _n(740, 0.0, 0.07),
      _n(880, 0.07, 0.07),
      _n(1046.50, 0.14, 0.07),
      _n(1244.51, 0.21, 0.07),
      _n(1396.91, 0.28, 0.17),
    ],
  ),
  'notif5': (
    total: 0.85,
    notes: [
      _n(1174.66, 0.0, 0.17),
      _n(1046.50, 0.17, 0.17),
      _n(987.77, 0.34, 0.17),
      _n(880.00, 0.51, 0.17),
      _n(783.99, 0.68, 0.17),
    ],
  ),
  'sent': (
    total: 0.35,
    notes: [
      _n(659.25, 0.0, 0.07),
      _n(783.99, 0.07, 0.07),
      _n(880.00, 0.14, 0.07),
      _n(1046.50, 0.21, 0.14),
    ],
  ),
  'received': (
    total: 0.65,
    notes: [_n(783.99, 0.0, 0.25), _n(659.25, 0.25, 0.40)],
  ),
};

/// Render [name] to 16-bit mono PCM WAV bytes (22050 Hz), sine + soft
/// harmonics with a short attack and exponential decay per note.
Uint8List _synthWav(String name) {
  final def = _toneDefs[name]!;
  const sampleRate = 22050;
  final frames = (def.total * sampleRate).round();
  final pcm = Int16List(frames);
  for (final note in def.notes) {
    if (note.freq <= 0) continue;
    final startFrame = (note.start * sampleRate).round();
    final noteFrames = (note.dur * sampleRate).round();
    for (var i = 0; i < noteFrames; i++) {
      final idx = startFrame + i;
      if (idx < 0 || idx >= frames) continue;
      final t = i / sampleRate;
      final attack = math.min(1.0, t / 0.01);
      final decay = math.exp(-2.2 * t / note.dur);
      final env = attack * (0.35 + 0.65 * decay);
      double wave(double f) =>
          math.sin(2 * math.pi * f * t) +
          0.30 * math.sin(2 * math.pi * f * 2 * t) +
          0.10 * math.sin(2 * math.pi * f * 3 * t);
      var v = wave(note.freq);
      if (note.freq2 > 0) v = (v + wave(note.freq2)) / 2;
      final mixed = pcm[idx] / 32767.0 + v * env * 0.55;
      pcm[idx] = (mixed.clamp(-1.0, 1.0) * 32767).round();
    }
  }
  final dataBytes = frames * 2;
  final out = ByteData(44 + dataBytes);
  void tag(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      out.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  out.setUint32(4, 36 + dataBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  out.setUint32(16, 16, Endian.little); // fmt chunk size
  out.setUint16(20, 1, Endian.little); // PCM
  out.setUint16(22, 1, Endian.little); // mono
  out.setUint32(24, sampleRate, Endian.little);
  out.setUint32(28, sampleRate * 2, Endian.little); // byte rate
  out.setUint16(32, 2, Endian.little); // block align
  out.setUint16(34, 16, Endian.little); // bits per sample
  tag(36, 'data');
  out.setUint32(40, dataBytes, Endian.little);
  for (var i = 0; i < frames; i++) {
    out.setInt16(44 + i * 2, pcm[i], Endian.little);
  }
  return out.buffer.asUint8List();
}

final Map<String, Future<String?>> _toneFileCache = {};

/// Write the synthesized WAV for [name] once (memoized) and return its path.
Future<String?> _toneFile(String name) {
  if (!_toneDefs.containsKey(name)) return Future.value(null);
  return _toneFileCache.putIfAbsent(name, () async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/lumi_sounds');
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File('${dir.path}/$name.wav');
      if (!await file.exists() || await file.length() == 0) {
        await file.writeAsBytes(_synthWav(name), flush: true);
      }
      return file.path;
    } catch (_) {
      return null;
    }
  });
}

Future<void> _playToneLoop(String name) async {
  if (name == 'none' || name.isEmpty) return;
  try {
    final path = await _toneFile(name);
    if (path == null) return;
    await _ringPlayer.stop();
    await _ringPlayer.setReleaseMode(ReleaseMode.loop);
    await _ringPlayer.play(DeviceFileSource(path));
  } catch (_) {}
}

Future<void> playRingtone() =>
    _playToneLoop(prefString('ringtone', def: 'ringtone1'));
Future<void> stopRingtone() async {
  try {
    await _ringPlayer.stop();
  } catch (_) {}
}

Future<void> playRingback() async {
  if (!prefBool('ringbackTone')) return;
  await _playToneLoop('ringback');
}

Future<void> stopRingback() => stopRingtone();

Future<void> playTone(String name) async {
  if (name == 'none' || name.isEmpty) return;
  try {
    final path = await _toneFile(name);
    if (path == null) return;
    await _tonePlayer.stop();
    await _tonePlayer.setReleaseMode(ReleaseMode.stop);
    await _tonePlayer.play(DeviceFileSource(path));
  } catch (_) {}
}

Future<void> playNotifSound() =>
    playTone(prefString('notifSound', def: 'notif1'));
Future<void> playSentSound() async {
  if (prefBool('sentSound', def: false)) await playTone('sent');
}

Future<void> playReceivedSound() async {
  if (prefBool('receivedSound', def: false)) await playTone('received');
}

/// Selectable vibration patterns (in-app; no extra permission needed).
void vibratePattern() {
  final p = prefString('vibrationPattern', def: 'pulse');
  switch (p) {
    case 'off':
      break;
    case 'strong':
      HapticFeedback.heavyImpact();
      Future.delayed(const Duration(milliseconds: 180),
          () => HapticFeedback.heavyImpact());
    case 'double':
      HapticFeedback.mediumImpact();
      Future.delayed(const Duration(milliseconds: 220),
          () => HapticFeedback.mediumImpact());
    case 'soft':
      HapticFeedback.lightImpact();
    default:
      HapticFeedback.mediumImpact();
  }
}

// ---------------------------------------------------------------------------
// Custom chat wallpaper (own photo, per-chat or global)
// ---------------------------------------------------------------------------

BoxDecoration chatWallpaperDecoration(
    Map<String, dynamic> conv, String myUid) {
  final perChat =
      (((conv['wallpapers'] as Map?)?[myUid]) ?? '').toString();
  final url =
      perChat.isNotEmpty ? perChat : prefString('chatWallpaperUrl');
  if (url.startsWith('http')) {
    return BoxDecoration(
      color: bg,
      image: DecorationImage(
        image: NetworkImage(url),
        fit: BoxFit.cover,
        colorFilter: ColorFilter.mode(
            Colors.black.withValues(alpha: prefDouble('wallpaperDim', def: 0.45)),
            BlendMode.darken),
      ),
    );
  }
  return BoxDecoration(color: chatWallpaperColor());
}

Future<void> chatWallpaperFlow(BuildContext context, AppUser me,
    {String convId = ''}) async {
  final choice = await lumiSheet<String>(context,
      title: 'Chat wallpaper',
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        MenuRow(
            icon: CupertinoIcons.photo_fill,
            title: 'Choose photo from gallery',
            subtitle: convId.isEmpty
                ? 'Applies to all chats'
                : 'Applies to this chat only',
            color: const Color(0xFFEC4899),
            onTap: () => Navigator.pop(context, 'pick')),
        MenuRow(
            icon: CupertinoIcons.photo,
            title: 'Choose photo for all chats',
            color: const Color(0xFF38BDF8),
            onTap: () => Navigator.pop(context, 'pickGlobal')),
        MenuRow(
            icon: CupertinoIcons.trash_fill,
            title: 'Remove wallpaper photo',
            color: const Color(0xFFFF6B6B),
            onTap: () => Navigator.pop(context, 'remove')),
      ]));
  if (choice == null || !context.mounted) return;
  if (choice == 'remove') {
    if (convId.isNotEmpty) {
      await db.collection('conversations').doc(convId).set({
        'wallpapers': {me.uid: ''}
      }, SetOptions(merge: true));
    }
    await setSetting(me, 'chatWallpaperUrl', '');
    if (context.mounted) showToast(context, 'Wallpaper removed');
    return;
  }
  try {
    final url = await pickAndUploadImage(kind: ImageCropKind.chat);
    if (url == null) return;
    if (choice == 'pick' && convId.isNotEmpty) {
      await db.collection('conversations').doc(convId).set({
        'wallpapers': {me.uid: url}
      }, SetOptions(merge: true));
    } else {
      await setSetting(me, 'chatWallpaperUrl', url);
    }
    if (context.mounted) showToast(context, 'Wallpaper set');
  } catch (e) {
    if (context.mounted) {
      showToast(context, e.toString().replaceFirst('Exception: ', ''),
          error: true);
    }
  }
}

// ---------------------------------------------------------------------------
// Password change / reset
// ---------------------------------------------------------------------------

Future<void> changePasswordFlow(BuildContext context, AppUser me) async {
  final curC = TextEditingController();
  final newC = TextEditingController();
  final ok = await lumiDialog<bool>(context,
      title: 'Change password',
      subtitle: 'Enter your current password, then a new one (6+ characters).',
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
            controller: curC,
            obscureText: true,
            style: const TextStyle(color: textMain),
            decoration: inputDeco('Current password', CupertinoIcons.lock)),
        const SizedBox(height: 12),
        TextField(
            controller: newC,
            obscureText: true,
            style: const TextStyle(color: textMain),
            decoration:
                inputDeco('New password', CupertinoIcons.lock_shield_fill)),
      ]),
      actions: [
        lumiCancelBtn(context),
        lumiActionBtn('Change', () => Navigator.pop(context, true)),
      ]);
  if (ok != true || !context.mounted) return;
  if (newC.text.length < 6) {
    showToast(context, 'New password must be at least 6 characters',
        error: true);
    return;
  }
  try {
    final user = auth.currentUser!;
    final cred = EmailAuthProvider.credential(
        email: user.email ?? '', password: curC.text);
    await user.reauthenticateWithCredential(cred);
    await user.updatePassword(newC.text);
    if (context.mounted) showToast(context, 'Password changed');
  } on FirebaseAuthException catch (e) {
    if (context.mounted) {
      showToast(context, e.message ?? 'Could not change password',
          error: true);
    }
  }
}

Future<void> forgotPasswordFlow(BuildContext context) async {
  final email = await lumiTextDialog(context,
      title: 'Forgot password',
      hint: 'Your account email',
      action: 'Send reset email',
      keyboardType: TextInputType.emailAddress);
  if (email == null || email.isEmpty || !context.mounted) return;
  try {
    await auth.sendPasswordResetEmail(email: email);
    if (context.mounted) {
      showToast(context, 'Password reset email sent to $email');
    }
  } on FirebaseAuthException catch (e) {
    if (context.mounted) {
      showToast(context, e.message ?? 'Could not send reset email',
          error: true);
    }
  }
}

// ---------------------------------------------------------------------------
// In-app mail: mails/{id} {fromUid,fromName,fromPhoto,toUid,toName,
// subject,body,attachmentUrl,read,starredBy[],trashedBy[],createdAt}
// ---------------------------------------------------------------------------

class MailPage extends StatefulWidget {
  final AppUser me;
  const MailPage({super.key, required this.me});
  @override
  State<MailPage> createState() => _MailPageState();
}

class _MailPageState extends State<MailPage> {
  int tab = 0; // 0 inbox 1 sent 2 starred 3 trash
  String query = '';

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    final stream = tab == 1
        ? db
            .collection('mails')
            .where('fromUid', isEqualTo: me.uid)
            .limit(50)
            .snapshots()
        : db
            .collection('mails')
            .where('toUid', isEqualTo: me.uid)
            .limit(50)
            .snapshots();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Mail',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.pencil, color: purple),
            tooltip: 'Compose',
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => ComposeMailPage(me: me))),
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
          child: TextField(
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            style: const TextStyle(color: textMain),
            decoration:
                inputDeco('Search mail', CupertinoIcons.search),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(children: [
            for (final (i, label, icon) in [
              (0, 'Inbox', CupertinoIcons.tray_fill),
              (1, 'Sent', CupertinoIcons.paperplane_fill),
              (2, 'Starred', CupertinoIcons.star_fill),
              (3, 'Trash', CupertinoIcons.trash_fill),
            ])
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => tab = i),
                  child: Container(
                    margin: EdgeInsets.only(right: i == 3 ? 0 : 8),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      gradient: tab == i
                          ? LinearGradient(
                              colors: [accentColors.$1, accentColors.$2])
                          : null,
                      color: tab == i ? null : card,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(icon,
                          size: 18,
                          color: tab == i ? Colors.white : textDim),
                      const SizedBox(height: 3),
                      Text(label,
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: tab == i ? Colors.white : textDim)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: stream,
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Center(
                    child: CircularProgressIndicator(color: purple));
              }
              var docs = snap.data!.docs.where((d) {
                final m = d.data();
                final trashed =
                    List<String>.from(m['trashedBy'] ?? const [])
                        .contains(me.uid);
                final starred =
                    List<String>.from(m['starredBy'] ?? const [])
                        .contains(me.uid);
                if (tab == 3) return trashed;
                if (trashed) return false;
                if (tab == 2 && !starred) return false;
                if (query.isNotEmpty &&
                    !'${m['subject']} ${m['body']} ${m['fromName']} ${m['toName']}'
                        .toLowerCase()
                        .contains(query)) {
                  return false;
                }
                return true;
              }).toList()
                ..sort((a, b) => ((b.data()['createdAt'] as Timestamp?)
                            ?.millisecondsSinceEpoch ??
                        0)
                    .compareTo((a.data()['createdAt'] as Timestamp?)
                            ?.millisecondsSinceEpoch ??
                        0));
              if (docs.isEmpty) {
                return const EmptyState(
                    icon: CupertinoIcons.mail,
                    title: 'No mail here',
                    subtitle: 'Tap the pencil to compose a mail.');
              }
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                itemCount: docs.length,
                itemBuilder: (context, i) {
                  final d = docs[i];
                  final m = d.data();
                  final unread = tab != 1 && m['read'] != true;
                  final starred =
                      List<String>.from(m['starredBy'] ?? const [])
                          .contains(me.uid);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: GlowCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 13),
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) =>
                                  MailDetailPage(me: me, mailId: d.id))),
                      child: Row(children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [
                              accentColors.$1,
                              accentColors.$2
                            ]),
                            shape: BoxShape.circle,
                            image: (m['fromPhoto'] ?? '')
                                    .toString()
                                    .isNotEmpty
                                ? DecorationImage(
                                    image: NetworkImage(
                                        m['fromPhoto'].toString()),
                                    fit: BoxFit.cover)
                                : null,
                          ),
                          alignment: Alignment.center,
                          child: (m['fromPhoto'] ?? '').toString().isEmpty
                              ? const Icon(CupertinoIcons.mail,
                                  color: Colors.white, size: 20)
                              : null,
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [
                                  Expanded(
                                    child: Text(
                                        tab == 1
                                            ? 'To: ${m['toName'] ?? ''}'
                                            : (m['fromName'] ?? '')
                                                .toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            color: textMain,
                                            fontWeight: unread
                                                ? FontWeight.w900
                                                : FontWeight.w700)),
                                  ),
                                  Text(
                                      timeLabel(
                                          m['createdAt'] as Timestamp?),
                                      style: const TextStyle(
                                          color: textDim, fontSize: 11.5)),
                                ]),
                                Text((m['subject'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: unread ? textMain : textDim,
                                        fontWeight: unread
                                            ? FontWeight.w700
                                            : FontWeight.w400)),
                                Text((m['body'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: textDim, fontSize: 12.5)),
                              ]),
                        ),
                        const SizedBox(width: 8),
                        Column(mainAxisSize: MainAxisSize.min, children: [
                          if (unread)
                            Container(
                                width: 9,
                                height: 9,
                                decoration: const BoxDecoration(
                                    color: Color(0xFFEC4899),
                                    shape: BoxShape.circle)),
                          const SizedBox(height: 6),
                          GestureDetector(
                            onTap: () => d.reference.set({
                              'starredBy': starred
                                  ? FieldValue.arrayRemove([me.uid])
                                  : FieldValue.arrayUnion([me.uid]),
                            }, SetOptions(merge: true)),
                            child: Icon(
                                starred
                                    ? CupertinoIcons.star_fill
                                    : CupertinoIcons.star,
                                color: starred
                                    ? const Color(0xFFF5C542)
                                    : textDim,
                                size: 19),
                          ),
                        ]),
                      ]),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

class MailDetailPage extends StatelessWidget {
  final AppUser me;
  final String mailId;
  const MailDetailPage({super.key, required this.me, required this.mailId});

  @override
  Widget build(BuildContext context) {
    final ref = db.collection('mails').doc(mailId);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: ref.snapshots(),
      builder: (context, snap) {
        final m = snap.data?.data();
        if (m == null) {
          return Scaffold(
              appBar: AppBar(backgroundColor: bg, elevation: 0),
              body: const Center(
                  child: CircularProgressIndicator(color: purple)));
        }
        if (m['toUid'] == me.uid && m['read'] != true) {
          ref.set({'read': true}, SetOptions(merge: true));
        }
        final starred =
            List<String>.from(m['starredBy'] ?? const []).contains(me.uid);
        final trashed =
            List<String>.from(m['trashedBy'] ?? const []).contains(me.uid);
        return Scaffold(
          appBar: AppBar(
            backgroundColor: bg,
            elevation: 0,
            leading: IconButton(
                icon: const Icon(CupertinoIcons.back, color: textMain),
                onPressed: () => Navigator.pop(context)),
            title: const Text('Mail',
                style:
                    TextStyle(color: textMain, fontWeight: FontWeight.w900)),
            actions: [
              IconButton(
                icon: Icon(
                    starred
                        ? CupertinoIcons.star_fill
                        : CupertinoIcons.star,
                    color: const Color(0xFFF5C542)),
                onPressed: () => ref.set({
                  'starredBy': starred
                      ? FieldValue.arrayRemove([me.uid])
                      : FieldValue.arrayUnion([me.uid]),
                }, SetOptions(merge: true)),
              ),
              IconButton(
                icon: Icon(
                    trashed
                        ? CupertinoIcons.arrow_2_circlepath
                        : CupertinoIcons.trash_fill,
                    color: const Color(0xFFFF6B6B)),
                tooltip: trashed ? 'Restore' : 'Move to trash',
                onPressed: () async {
                  await ref.set({
                    'trashedBy': trashed
                        ? FieldValue.arrayRemove([me.uid])
                        : FieldValue.arrayUnion([me.uid]),
                  }, SetOptions(merge: true));
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
            children: [
              Text((m['subject'] ?? '').toString(),
                  style: const TextStyle(
                      color: textMain,
                      fontSize: 23,
                      fontWeight: FontWeight.w900)),
              const SizedBox(height: 14),
              Row(children: [
                const Icon(CupertinoIcons.person_crop_circle,
                    color: purple, size: 34),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((m['fromName'] ?? '').toString(),
                            style: const TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w800)),
                        Text(
                            'To ${m['toName'] ?? ''} - ${timeLabel(m['createdAt'] as Timestamp?)}',
                            style: const TextStyle(
                                color: textDim, fontSize: 12.5)),
                      ]),
                ),
              ]),
              const SizedBox(height: 20),
              GlowCard(
                child: SelectableText((m['body'] ?? '').toString(),
                    style: const TextStyle(
                        color: textMain, height: 1.6, fontSize: 15.5)),
              ),
              if ((m['attachmentUrl'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => ImageViewerPage(
                              url: m['attachmentUrl'].toString()))),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.network(m['attachmentUrl'].toString(),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(
                            CupertinoIcons.photo,
                            color: textDim,
                            size: 48)),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Row(children: [
                Expanded(
                  child: GradientButton(
                    label: 'Reply',
                    onTap: () async {
                      final fromDoc = await db
                          .collection('users')
                          .doc((m['fromUid'] ?? '').toString())
                          .get();
                      if (!context.mounted || !fromDoc.exists) return;
                      Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => ComposeMailPage(
                                    me: me,
                                    toUser: AppUser.fromDoc(fromDoc),
                                    subject:
                                        'Re: ${m['subject'] ?? ''}',
                                    body:
                                        '\n\n--- Original mail ---\n${m['body'] ?? ''}',
                                  )));
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => ComposeMailPage(
                                  me: me,
                                  subject: 'Fwd: ${m['subject'] ?? ''}',
                                  body:
                                      '\n\n--- Forwarded mail ---\n${m['body'] ?? ''}',
                                ))),
                    child: Container(
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                          color: card,
                          borderRadius: BorderRadius.circular(18),
                          border:
                              Border.all(color: const Color(0xFF232B4D))),
                      child: const Text('Forward',
                          style: TextStyle(
                              color: textMain, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              MenuRow(
                  icon: CupertinoIcons.doc_on_doc,
                  title: 'Copy mail text',
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(
                        text: '${m['subject']}\n\n${m['body']}'));
                    if (context.mounted) showToast(context, 'Mail copied');
                  }),
              MenuRow(
                  icon: CupertinoIcons.mail,
                  title: 'Mark as unread',
                  onTap: () async {
                    await ref.set(
                        {'read': false}, SetOptions(merge: true));
                    if (context.mounted) Navigator.pop(context);
                  }),
            ],
          ),
        );
      },
    );
  }
}

class ComposeMailPage extends StatefulWidget {
  final AppUser me;
  final AppUser? toUser;
  final String subject;
  final String body;
  const ComposeMailPage(
      {super.key,
      required this.me,
      this.toUser,
      this.subject = '',
      this.body = ''});
  @override
  State<ComposeMailPage> createState() => _ComposeMailPageState();
}

class _ComposeMailPageState extends State<ComposeMailPage> {
  AppUser? to;
  late final subjectC = TextEditingController(text: widget.subject);
  late final bodyC = TextEditingController(
      text: widget.body.isNotEmpty
          ? widget.body
          : prefString('mailDraft'));
  String attachmentUrl = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    to = widget.toUser;
    bodyC.addListener(() => setPref('mailDraft', bodyC.text));
  }

  @override
  void dispose() {
    subjectC.dispose();
    bodyC.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (to == null) {
      showToast(context, 'Choose who to send to', error: true);
      return;
    }
    if (subjectC.text.trim().isEmpty || bodyC.text.trim().isEmpty) {
      showToast(context, 'Write a subject and message', error: true);
      return;
    }
    setState(() => busy = true);
    try {
      await db.collection('mails').add({
        'fromUid': widget.me.uid,
        'fromName': widget.me.name,
        'fromPhoto': widget.me.photoUrl,
        'toUid': to!.uid,
        'toName': to!.name,
        'subject': subjectC.text.trim(),
        'body': bodyC.text.trim(),
        'attachmentUrl': attachmentUrl,
        'read': false,
        'starredBy': <String>[],
        'trashedBy': <String>[],
        'createdAt': FieldValue.serverTimestamp(),
      });
      await setPref('mailDraft', '');
      await createNotification(
          from: widget.me,
          toUid: to!.uid,
          type: 'mail',
          text: 'New mail: ${subjectC.text.trim()}');
      if (mounted) {
        showToast(context, 'Mail sent');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) showToast(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Compose mail',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.paperplane_fill, color: purple),
            onPressed: busy ? null : _send,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
        children: [
          MenuRow(
            icon: CupertinoIcons.person_crop_circle,
            title: to == null ? 'Choose recipient' : to!.name,
            subtitle: to == null ? 'Tap to pick a user' : '@${to!.username}',
            color: const Color(0xFFEC4899),
            onTap: () async {
              final picked = await Navigator.push<AppUser>(
                  context,
                  MaterialPageRoute(
                      builder: (_) => PickUserPage(me: widget.me)));
              if (picked != null) setState(() => to = picked);
            },
          ),
          const SizedBox(height: 14),
          TextField(
              controller: subjectC,
              style: const TextStyle(color: textMain),
              decoration: inputDeco('Subject', CupertinoIcons.text_bubble)),
          const SizedBox(height: 14),
          TextField(
              controller: bodyC,
              maxLines: 12,
              style: const TextStyle(color: textMain, height: 1.5),
              decoration: inputDeco('Write your mail...', CupertinoIcons.mail)),
          const SizedBox(height: 14),
          if (attachmentUrl.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Image.network(attachmentUrl,
                  height: 180, width: double.infinity, fit: BoxFit.cover),
            ),
          MenuRow(
              icon: Icons.attach_file,
              title: attachmentUrl.isEmpty
                  ? 'Attach photo'
                  : 'Change attachment',
              color: const Color(0xFF38BDF8),
              onTap: () async {
                try {
                  final url =
                      await pickAndUploadImage(kind: ImageCropKind.chat);
                  if (url != null) setState(() => attachmentUrl = url);
                } catch (e) {
                  if (context.mounted) {
                    showToast(
                        context,
                        e.toString().replaceFirst('Exception: ', ''),
                        error: true);
                  }
                }
              }),
          const SizedBox(height: 18),
          GradientButton(
              label: busy ? 'Sending...' : 'Send mail',
              loading: busy,
              onTap: _send),
        ],
      ),
    );
  }
}

class PickUserPage extends StatelessWidget {
  final AppUser me;
  const PickUserPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Choose recipient',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: usersStream(),
        builder: (context, snap) {
          final users = (snap.data?.docs ?? [])
              .map(AppUser.fromDoc)
              .where((u) => u.uid != me.uid && !u.banned)
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));
          return ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: users.length,
            itemBuilder: (context, i) => ListTile(
              leading: Avatar(user: users[i], size: 48),
              title: NameWithBadge(user: users[i], fontSize: 16),
              subtitle: Text('@${users[i].username}',
                  style: const TextStyle(color: textDim)),
              onTap: () => Navigator.pop(context, users[i]),
            ),
          );
        },
      ),
    );
  }
}

/// Unread mail count badge (for settings/menu rows).
class MailUnreadBadge extends StatelessWidget {
  final AppUser me;
  const MailUnreadBadge({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db
          .collection('mails')
          .where('toUid', isEqualTo: me.uid)
          .where('read', isEqualTo: false)
          .limit(50)
          .snapshots(),
      builder: (context, snap) {
        final n = (snap.data?.docs ?? [])
            .where((d) =>
                d.data()['read'] != true &&
                !List<String>.from(d.data()['trashedBy'] ?? const [])
                    .contains(me.uid))
            .length;
        if (n == 0) {
          return const Icon(CupertinoIcons.chevron_right,
              color: textDim, size: 17);
        }
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
              color: const Color(0xFFEC4899),
              borderRadius: BorderRadius.circular(12)),
          child: Text('$n',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800)),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Extra working settings + tools (all wired to real behaviour)
// ---------------------------------------------------------------------------

class SoundSettingsSection extends StatefulWidget {
  final AppUser me;
  const SoundSettingsSection({super.key, required this.me});
  @override
  State<SoundSettingsSection> createState() => _SoundSettingsSectionState();
}

class _SoundSettingsSectionState extends State<SoundSettingsSection> {
  AppUser get me => widget.me;

  Widget _toggle(String key, String title, String sub, IconData icon,
      {bool def = true}) {
    return MenuRow(
      icon: icon,
      title: title,
      subtitle: sub,
      trailing: LumiSwitch(
        value: prefBool(key, def: def),
        onChanged: (v) async {
          await setSetting(me, key, v);
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Future<void> _pick(String key, String title,
      List<(String, String)> options, String def,
      {bool loop = false}) async {
    await lumiSheet<void>(context,
        title: title,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final o in options)
            MenuRow(
              icon: o.$1 == 'none'
                  ? CupertinoIcons.speaker_slash_fill
                  : CupertinoIcons.music_note_2,
              title: o.$2,
              trailing: prefString(key, def: def) == o.$1
                  ? const Icon(CupertinoIcons.checkmark, color: purple)
                  : IconButton(
                      icon: const Icon(CupertinoIcons.play_circle_fill,
                          color: purple),
                      onPressed: () =>
                          loop ? _playToneLoop(o.$1) : playTone(o.$1),
                    ),
              onTap: () async {
                await setSetting(me, key, o.$1);
                await stopRingtone();
                if (context.mounted) Navigator.pop(context);
                if (mounted) setState(() {});
              },
            ),
        ]));
    await stopRingtone();
  }

  String _label(List<(String, String)> options, String key, String def) =>
      options
          .firstWhere((o) => o.$1 == prefString(key, def: def),
              orElse: () => options.first)
          .$2;

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      MenuRow(
          icon: CupertinoIcons.phone_fill,
          title: 'Incoming call ringtone',
          subtitle: _label(ringtoneOptions, 'ringtone', 'ringtone1'),
          color: const Color(0xFF22C55E),
          onTap: () => _pick('ringtone', 'Call ringtone', ringtoneOptions,
              'ringtone1',
              loop: true)),
      _toggle('ringbackTone', 'Calling tune',
          'Tone you hear while the other phone rings',
          CupertinoIcons.speaker_2_fill),
      MenuRow(
          icon: CupertinoIcons.bell_fill,
          title: 'Notification sound',
          subtitle: _label(notifSoundOptions, 'notifSound', 'notif1'),
          color: const Color(0xFFF5C542),
          onTap: () => _pick(
              'notifSound', 'Notification sound', notifSoundOptions, 'notif1')),
      MenuRow(
          icon: Icons.graphic_eq,
          title: 'Vibration pattern',
          subtitle: prefString('vibrationPattern', def: 'pulse'),
          onTap: () async {
            const opts = ['pulse', 'strong', 'double', 'soft', 'off'];
            await lumiSheet<void>(context,
                title: 'Vibration pattern',
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final o in opts)
                    MenuRow(
                      icon: Icons.graphic_eq,
                      title: o[0].toUpperCase() + o.substring(1),
                      trailing:
                          prefString('vibrationPattern', def: 'pulse') == o
                              ? const Icon(CupertinoIcons.checkmark,
                                  color: purple)
                              : null,
                      onTap: () async {
                        await setSetting(me, 'vibrationPattern', o);
                        vibratePattern();
                        if (context.mounted) Navigator.pop(context);
                        if (mounted) setState(() {});
                      },
                    ),
                ]));
          }),
      _toggle('sentSound', 'Message sent sound', 'Soft pop when you send',
          CupertinoIcons.paperplane_fill,
          def: false),
      _toggle('receivedSound', 'Message received sound',
          'Tone when a message arrives in open app',
          CupertinoIcons.tray_fill,
          def: false),
      _toggle('haptics', 'Haptic feedback', 'Vibrate on key actions',
          CupertinoIcons.hand_raised_fill),
      _toggle('enterToSend', 'Enter to send', 'Keyboard enter sends message',
          Icons.keyboard_return,
          def: false),
      _toggle('showStreak', 'Show streak flame', 'Streak count in chat list',
          Icons.local_fire_department),
      _toggle('showOnlineDot', 'Online dot', 'Green dot on avatars',
          CupertinoIcons.circle_fill),
      _toggle('compactChats', 'Compact chat list', 'Smaller chat rows',
          CupertinoIcons.list_bullet,
          def: false),
      _toggle('bubbleSharp', 'Sharp message bubbles',
          'Less rounded chat bubbles', CupertinoIcons.chat_bubble_fill,
          def: false),
      _toggle('autoPlaySong', 'Profile song note',
          'Show song card on profiles', CupertinoIcons.music_note_2),
      _toggle('messagePreview', 'Message preview',
          'Show last message in chat list', CupertinoIcons.text_bubble_fill),
      _toggle('callSpeakerDefault', 'Speaker on by default',
          'Audio calls start on speaker', CupertinoIcons.speaker_2_fill,
          def: false),
      _toggle('micMutedDefault', 'Start calls muted',
          'Microphone off when call connects', CupertinoIcons.mic_slash_fill,
          def: false),
      _toggle('storySound', 'Story sound',
          'Play story videos with sound', CupertinoIcons.music_note_2),
      MenuRow(
          icon: CupertinoIcons.chart_bar_fill,
          title: 'My activity',
          subtitle: 'Your posts, friends, mail, calls and more',
          color: const Color(0xFFEC4899),
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => MyActivityPage(me: me)))),
      MenuRow(
          icon: CupertinoIcons.photo_fill,
          title: 'Wallpaper photo (all chats)',
          subtitle: prefString('chatWallpaperUrl').isEmpty
              ? 'Use your own photo'
              : 'Photo wallpaper is on',
          color: const Color(0xFFEC4899),
          onTap: () async {
            await chatWallpaperFlow(context, me);
            if (mounted) setState(() {});
          }),
      MenuRow(
          icon: CupertinoIcons.sun_max_fill,
          title: 'Wallpaper darkness',
          subtitle:
              '${(prefDouble('wallpaperDim', def: 0.45) * 100).round()}% dark overlay',
          onTap: () async {
            var v = prefDouble('wallpaperDim', def: 0.45);
            await lumiSheet<void>(context,
                title: 'Wallpaper darkness',
                child: StatefulBuilder(
                    builder: (ctx, setSheet) => Column(children: [
                          Slider(
                            value: v,
                            min: 0,
                            max: 0.85,
                            divisions: 17,
                            activeColor: accentColors.$1,
                            onChanged: (x) => setSheet(() => v = x),
                          ),
                          GradientButton(
                              label: 'Apply',
                              onTap: () async {
                                await setSetting(me, 'wallpaperDim', v);
                                if (ctx.mounted) Navigator.pop(ctx);
                              }),
                        ])));
            if (mounted) setState(() {});
          }),
    ]);
  }
}

/// Small working tools page.
class LumiToolsPage extends StatefulWidget {
  final AppUser me;
  const LumiToolsPage({super.key, required this.me});
  @override
  State<LumiToolsPage> createState() => _LumiToolsPageState();
}

class _LumiToolsPageState extends State<LumiToolsPage> {
  String result = '';

  String _genPassword() {
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789!@#%';
    final r = DateTime.now().microsecondsSinceEpoch;
    var seed = r;
    return List.generate(16, (_) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return chars[seed % chars.length];
    }).join();
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Tools',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 30),
        children: [
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              MenuRow(
                  icon: CupertinoIcons.lock_shield_fill,
                  title: 'Password generator',
                  subtitle: 'Strong 16-character password, copied',
                  onTap: () async {
                    final p = _genPassword();
                    await Clipboard.setData(ClipboardData(text: p));
                    setState(() => result = p);
                    if (context.mounted) {
                      showToast(context, 'Password copied');
                    }
                  }),
              MenuRow(
                  icon: CupertinoIcons.at,
                  title: 'Username ideas',
                  subtitle: 'Based on your name',
                  onTap: () {
                    final base = me.name
                        .toLowerCase()
                        .replaceAll(RegExp(r'[^a-z0-9]'), '');
                    setState(() => result =
                        [for (var i = 1; i <= 5; i++) '$base${i * 7}']
                            .join('\n'));
                  }),
              MenuRow(
                  icon: CupertinoIcons.textformat,
                  title: 'Word counter',
                  subtitle: 'Count words in copied text',
                  onTap: () async {
                    final t = await lumiTextDialog(context,
                        title: 'Paste text', hint: 'Text...', maxLines: 5);
                    if (t == null) return;
                    final words =
                        t.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
                    setState(() =>
                        result = '$words words, ${t.length} characters');
                  }),
              MenuRow(
                  icon: CupertinoIcons.qrcode,
                  title: 'My QR code',
                  onTap: () => showQrProfile(context, me)),
              MenuRow(
                  icon: CupertinoIcons.share,
                  title: 'Share my profile',
                  onTap: () => showProfileShareCard(context, me)),
              MenuRow(
                  icon: CupertinoIcons.mail,
                  title: 'Mail inbox',
                  trailing: MailUnreadBadge(me: me),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => MailPage(me: me)))),
              MenuRow(
                  icon: CupertinoIcons.star_fill,
                  title: 'Starred messages',
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => StarredMessagesPage(me: me)))),
              MenuRow(
                  icon: CupertinoIcons.bell_fill,
                  title: 'Reminders',
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => RemindersPage(me: me)))),
            ]),
          ),
          if (result.isNotEmpty) ...[
            const SizedBox(height: 18),
            GlowCard(
              child: SelectableText(result,
                  style: const TextStyle(color: textMain, height: 1.6)),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Download media to gallery / Downloads (images, videos, voice, files).
// Uses gal for gallery saving; falls back to app Downloads folder + open.
// ---------------------------------------------------------------------------

Future<void> downloadMedia(BuildContext context, String url,
    {String kind = 'image'}) async {
  if (url.isEmpty) return;
  showToast(context, 'Downloading...');
  try {
    final res = await http
        .get(Uri.parse(url))
        .timeout(const Duration(minutes: 3));
    if (res.statusCode != 200) {
      throw Exception('Download failed (${res.statusCode})');
    }
    final bytes = res.bodyBytes;
    final ext = kind == 'video'
        ? 'mp4'
        : kind == 'audio'
            ? 'm4a'
            : kind == 'file'
                ? 'bin'
                : 'jpg';
    final name = 'lumi_${DateTime.now().millisecondsSinceEpoch}.$ext';
    var saved = false;
    try {
      final has = await Gal.hasAccess();
      if (!has) await Gal.requestAccess();
      if (kind == 'image') {
        await Gal.putImageBytes(bytes, name: name, album: 'Lumi Chat');
        saved = true;
      } else if (kind == 'video' || kind == 'audio') {
        final dir = await getTemporaryDirectory();
        final f = File('${dir.path}/$name');
        await f.writeAsBytes(bytes);
        await Gal.putVideo(f.path, album: 'Lumi Chat');
        saved = true;
      }
    } catch (_) {
      saved = false;
    }
    if (!saved) {
      // Fallback: app downloads/documents folder, then open it.
      Directory dir;
      try {
        dir = await getDownloadsDirectory() ??
            await getApplicationDocumentsDirectory();
      } catch (_) {
        dir = await getApplicationDocumentsDirectory();
      }
      final f = File('${dir.path}/$name');
      await f.writeAsBytes(bytes);
      if (context.mounted) {
        showToast(context, 'Saved to ${f.path}');
      }
      await OpenFilex.open(f.path);
      return;
    }
    if (context.mounted) {
      showToast(context, 'Saved to gallery (Lumi Chat album)');
      vibratePattern();
    }
  } catch (e) {
    if (context.mounted) {
      showToast(context, e.toString().replaceFirst('Exception: ', ''),
          error: true);
    }
  }
}

// ---------------------------------------------------------------------------
// Block invisibility: if A blocks B, A is invisible to B everywhere
// (profile = "Account not found", hidden from search/feed/stories).
// ---------------------------------------------------------------------------

final ValueNotifier<Set<String>> blockedMeUids =
    ValueNotifier<Set<String>>(<String>{});

/// Users I blocked.
final ValueNotifier<Set<String>> iBlockedUids =
    ValueNotifier<Set<String>>(<String>{});

/// Either-direction block set; presence (online/last seen/typing) is
/// hidden for anyone in here. Listen to this to rebuild presence UI.
final ValueNotifier<Set<String>> blockedEitherUids =
    ValueNotifier<Set<String>>(<String>{});
StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _blockedMeSub;
StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _iBlockedSub;

void _syncBlockedEither() {
  blockedEitherUids.value = {...blockedMeUids.value, ...iBlockedUids.value};
}

void watchBlockedMe(String uid) {
  _blockedMeSub?.cancel();
  _iBlockedSub?.cancel();
  blockedMeUids.value = <String>{};
  iBlockedUids.value = <String>{};
  _syncBlockedEither();
  _blockedMeSub = db
      .collection('blockedUsers')
      .where('blockedUid', isEqualTo: uid)
      .snapshots()
      .listen((snap) {
    blockedMeUids.value = {
      for (final d in snap.docs) (d.data()['blockerUid'] ?? '').toString()
    }..remove('');
    _syncBlockedEither();
  }, onError: (_) {});
  _iBlockedSub = db
      .collection('blockedUsers')
      .where('blockerUid', isEqualTo: uid)
      .snapshots()
      .listen((snap) {
    iBlockedUids.value = {
      for (final d in snap.docs) (d.data()['blockedUid'] ?? '').toString()
    }..remove('');
    _syncBlockedEither();
  }, onError: (_) {});
}

bool hiddenFromMe(String uid) => blockedMeUids.value.contains(uid);

/// True when a block exists in either direction: hide online status,
/// last seen and typing indicator for this user everywhere.
bool presenceHiddenFromMe(String uid) =>
    blockedEitherUids.value.contains(uid);

class AccountNotFoundPage extends StatelessWidget {
  const AccountNotFoundPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
      ),
      body: const EmptyState(
        icon: CupertinoIcons.person_crop_circle_badge_xmark,
        title: 'Account not found',
        subtitle: 'This account may have been removed or is unavailable.',
      ),
    );
  }
}

/// My activity summary (counts across the app).
class MyActivityPage extends StatefulWidget {
  final AppUser me;
  const MyActivityPage({super.key, required this.me});
  @override
  State<MyActivityPage> createState() => _MyActivityPageState();
}

class _MyActivityPageState extends State<MyActivityPage> {
  AppUser get me => widget.me;
  final Map<String, Future<int>> _counts = {};

  @override
  Widget build(BuildContext context) {
    Widget count(String label, IconData icon, Color color,
        Query<Map<String, dynamic>> q) {
      return FutureBuilder<int>(
        future: _counts.putIfAbsent(label, () => countOf(q)),
        builder: (_, snap) => StatCard(
          label: label,
          value: snap.hasData ? fmtCount(snap.data!) : '...',
          icon: icon,
          color: color,
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('My activity',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: GridView.count(
        crossAxisCount: 2,
        padding: const EdgeInsets.all(18),
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        childAspectRatio: 1.25,
        children: [
          count('Posts', CupertinoIcons.photo_fill, const Color(0xFFEC4899),
              db.collection('posts').where('uid', isEqualTo: me.uid)),
          count('Stories', CupertinoIcons.circle_grid_hex_fill,
              const Color(0xFFF5C542),
              db.collection('stories').where('uid', isEqualTo: me.uid)),
          count('Friends', CupertinoIcons.person_2_fill,
              const Color(0xFF2DD4BF),
              db.collection('friendships').where('users', arrayContains: me.uid)),
          count('Followers', CupertinoIcons.person_crop_circle,
              const Color(0xFF38BDF8),
              db.collection('follows').where('followingUid', isEqualTo: me.uid)),
          count('Mail received', CupertinoIcons.mail, const Color(0xFFA78BFA),
              db.collection('mails').where('toUid', isEqualTo: me.uid)),
          count('Calls made', CupertinoIcons.phone_fill,
              const Color(0xFF22C55E),
              db.collection('calls').where('callerId', isEqualTo: me.uid)),
          count('Groups', CupertinoIcons.person_3_fill, purple,
              db.collection('groups').where('members', arrayContains: me.uid)),
          count('Saved posts', CupertinoIcons.bookmark_fill,
              const Color(0xFFF59E0B),
              db.collection('saves').where('uid', isEqualTo: me.uid)),
        ],
      ),
    );
  }
}
