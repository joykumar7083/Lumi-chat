part of 'main.dart';

// ---------------------------------------------------------------------------
// Instagram-parity extras: hashtags/mentions, filters, reports, private
// account follow requests, broadcast channels, QR profile, account
// switcher, verified requests, story stickers, scheduled posts.
// ---------------------------------------------------------------------------

List<String> parseHashtags(String text) {
  final tags = <String>{};
  for (final m in RegExp(r'#([A-Za-z0-9_]+)').allMatches(text)) {
    tags.add(m.group(1)!.toLowerCase());
  }
  return tags.toList();
}

/// Caption with tappable #hashtags and @mentions.
Widget captionRich(BuildContext context, AppUser me, String username,
    String caption) {
  final spans = <TextSpan>[
    TextSpan(
        text: '$username ',
        style: const TextStyle(
            color: textMain, fontWeight: FontWeight.w800, fontSize: 14)),
  ];
  final re = RegExp(r'([#@][A-Za-z0-9_]+)');
  var last = 0;
  for (final m in re.allMatches(caption)) {
    if (m.start > last) {
      spans.add(TextSpan(
          text: caption.substring(last, m.start),
          style: const TextStyle(color: textMain, fontSize: 14, height: 1.35)));
    }
    final token = m.group(0)!;
    spans.add(TextSpan(
      text: token,
      style: const TextStyle(
          color: Color(0xFFA78BFA),
          fontSize: 14,
          height: 1.35,
          fontWeight: FontWeight.w600),
      recognizer: TapGestureRecognizer()
       ..onTap = () async {
          if (token.startsWith('#')) {
            Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) =>
                        HashtagPage(me: me, tag: token.substring(1).toLowerCase())));
          } else {
            final snap = await db
               .collection('users')
               .where('username', isEqualTo: token.substring(1).toLowerCase())
               .limit(1)
               .get();
            if (snap.docs.isNotEmpty && context.mounted) {
              final u = AppUser.fromDoc(snap.docs.first);
              if (u.uid != me.uid) {
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => UserProfilePage(me: me, other: u)));
              }
            }
          }
        },
    ));
    last = m.end;
  }
  if (last < caption.length) {
    spans.add(TextSpan(
        text: caption.substring(last),
        style: const TextStyle(color: textMain, fontSize: 14, height: 1.35)));
  }
  return RichText(text: TextSpan(children: spans));
}

class HashtagPage extends StatelessWidget {
  final AppUser me;
  final String tag;
  const HashtagPage({super.key, required this.me, required this.tag});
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
        title: Text('#$tag',
            style: const TextStyle(
                color: textMain, fontWeight: FontWeight.w800)),
      ),
      body: PostGrid(me: me, hashtag: tag),
    );
  }
}

// --- Photo filter presets (stored by name, rendered with ColorFiltered) ---
const List<String> filterNames = [
 'Normal', 'Vivid', 'Warm', 'Cool', 'Mono', 'Fade', 'Golden', 'Noir'
];

List<double>? filterMatrix(String name) {
  switch (name) {
    case 'Vivid':
      return const [
        1.25, 0, 0, 0, -18, 0, 1.25, 0, 0, -18, 0, 0, 1.25, 0, -18,
        0, 0, 0, 1, 0
      ];
    case 'Warm':
      return const [
        1.12, 0.08, 0, 0, 12, 0.04, 1.02, 0, 0, 4, 0, 0, 0.86, 0, -14,
        0, 0, 0, 1, 0
      ];
    case 'Cool':
      return const [
        0.88, 0, 0.06, 0, -10, 0, 1.0, 0.04, 0, 0, 0.08, 0, 1.18, 0, 14,
        0, 0, 0, 1, 0
      ];
    case 'Mono':
      return const [
        0.33, 0.33, 0.33, 0, 0, 0.33, 0.33, 0.33, 0, 0,
        0.33, 0.33, 0.33, 0, 0, 0, 0, 0, 1, 0
      ];
    case 'Fade':
      return const [
        0.82, 0, 0, 0, 34, 0, 0.82, 0, 0, 34, 0, 0, 0.82, 0, 34,
        0, 0, 0, 1, 0
      ];
    case 'Golden':
      return const [
        1.18, 0.1, 0, 0, 22, 0.06, 1.04, 0, 0, 8, 0, 0, 0.72, 0, -22,
        0, 0, 0, 1, 0
      ];
    case 'Noir':
      return const [
        0.5, 0.5, 0.5, 0, -42, 0.5, 0.5, 0.5, 0, -42,
        0.5, 0.5, 0.5, 0, -42, 0, 0, 0, 1, 0
      ];
    default:
      return null;
  }
}

Widget filteredImage(String url, String filter,
    {BoxFit fit = BoxFit.cover}) {
  final img = Image.network(url,
      fit: fit,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (_, __, ___) => const Center(
          child: Icon(CupertinoIcons.photo, color: textDim, size: 56)));
  final m = filterMatrix(filter);
  if (m == null) return img;
  return ColorFiltered(colorFilter: ColorFilter.matrix(m), child: img);
}

// --- Reports ---
Future<void> reportContent(BuildContext context, AppUser me,
    {required String type,
    required String targetId,
    required String targetUid,
    String targetPath = '',
    String preview = ''}) async {
  const reasons = [
   'Spam', 'Harassment or bullying', 'Hate speech', 'Nudity or sexual content',
   'Violence', 'Scam or fraud', 'Other'
  ];
  final reason = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: card,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text('Report',
              style: TextStyle(
                  color: textMain, fontSize: 19, fontWeight: FontWeight.w800)),
        ),
        for (final r in reasons)
          ListTile(
            leading: const Icon(CupertinoIcons.flag_fill, color: purple),
            title: Text(r, style: const TextStyle(color: textMain)),
            onTap: () => Navigator.pop(ctx, r),
          ),
        const SizedBox(height: 12),
      ]),
    ),
  );
  if (reason == null) return;
  try {
    await db.collection('reports').add({
     'reporterUid': me.uid,
     'reporterName': me.name,
     'type': type,
     'targetId': targetId,
     'targetUid': targetUid,
     'targetPath': targetPath,
     'preview': preview.length > 200 ? preview.substring(0, 200) : preview,
     'reason': reason,
     'reason': reason,
     'reason': reason,
     'status': 'pending',
     'createdAt': FieldValue.serverTimestamp(),
    });
    await notifyAdmins(me, 'verified_request',
        'Verified badge application from ${me.name} (@${me.username}). Reason: ${reason.isEmpty ? 'Not given' : reason}',
        targetId: me.uid);
    if (context.mounted) {
      showToast(context, 'Thanks — our team will review this report.');
    }
  } catch (e) {
    if (context.mounted) showToast(context, friendlyError(e), error: true);
  }
}

class AdminReportsSection extends StatelessWidget {
  final AppUser me;
  const AdminReportsSection({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db
          .collection('reports')
          .where('status', isEqualTo: 'pending')
          .limit(50)
          .snapshots(),
      builder: (context, snap) {
        final docs = (snap.data?.docs ?? [])
           .where((d) => d.data()['status'] == 'pending')
           .toList()
         ..sort((a, b) =>
              ((b.data()['createdAt'] as Timestamp?)?.millisecondsSinceEpoch ??
                      0)
                 .compareTo(
                      (a.data()['createdAt'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0));
        if (docs.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Reports (${docs.length})',
              style: const TextStyle(
                  color: textMain, fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          for (final d in docs)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF232B4D))),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                       '${d.data()['type']} • ${d.data()['reason']}',
                        style: const TextStyle(
                            color: textMain, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(
                       'Reported by ${d.data()['reporterName']} • ${relativeTime(d.data()['createdAt'] as Timestamp?)}',
                        style: const TextStyle(color: textDim, fontSize: 12)),
                    if ((d.data()['preview'] ?? '').toString().isNotEmpty)...[
                      const SizedBox(height: 6),
                      Text(d.data()['preview'].toString(),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: textDim, height: 1.4)),
                    ],
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      _smallBtn('Delete content', const Color(0xFFFF6B6B),
                          () async {
                        final path =
                            (d.data()['targetPath'] ?? '').toString();
                        try {
                          if (path.isNotEmpty) await db.doc(path).delete();
                          await d.reference.update({'status': 'resolved'});
                          if (context.mounted) {
                            showToast(context, 'Content deleted');
                          }
                        } catch (e) {
                          if (context.mounted) {
                            showToast(context, friendlyError(e), error: true);
                          }
                        }
                      }),
                      _smallBtn('Ban user', const Color(0xFFFF6B6B), () async {
                        final uid = (d.data()['targetUid'] ?? '').toString();
                        if (uid.isEmpty) return;
                        final ok = await confirmDialog(context, 'Ban user?',
                           'They will lose access to Lumi Chat.',
                            action: 'Ban', destructive: true);
                        if (!ok) return;
                        await db.collection('users').doc(uid).update({
                         'banned': true,
                         'banReason': 'Reported: ${d.data()['reason']}',
                         'bannedAt': FieldValue.serverTimestamp(),
                        });
                        await d.reference.update({'status': 'resolved'});
                        if (context.mounted) showToast(context, 'User banned');
                      }),
                      _smallBtn('Dismiss', textDim, () async {
                        await d.reference.update({'status': 'dismissed'});
                      }),
                    ]),
                  ]),
            ),
          const SizedBox(height: 6),
        ]);
      },
    );
  }
}

Widget _smallBtn(String label, Color color, VoidCallback fn) =>
    GestureDetector(
      onTap: fn,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration:
            BoxDecoration(color: card2, borderRadius: BorderRadius.circular(14)),
        child: Text(label,
            style: TextStyle(color: color, fontWeight: FontWeight.w700)),
      ),
    );

// --- Verified badge requests ---
Future<void> requestVerified(BuildContext context, AppUser me) async {
  if (me.badge == 'verified' || me.badge == 'developer') {
    showToast(context, 'You already have a badge ');
    return;
  }
  final reason = await lumiTextDialog(context,
      title: 'Get verified',
      hint: 'Why should you get the verified badge?',
      action: 'Apply',
      maxLines: 3);
  if (reason == null || !context.mounted) return;
  try {
    await db.collection('verifiedRequests').doc(me.uid).set({
     'uid': me.uid,
     'name': me.name,
     'username': me.username,
     'photoUrl': me.photoUrl,
     'status': 'pending',
     'createdAt': FieldValue.serverTimestamp(),
    });
    await notifyAdmins(me, 'verified_request',
        'Verified badge application from ${me.name} (@${me.username}). Reason: ${reason.isEmpty ? 'Not given' : reason}',
        targetId: me.uid);
    if (context.mounted) {
      showToast(context, 'Verified request sent  Admin will review it.');
    }
  } catch (e) {
    if (context.mounted) showToast(context, friendlyError(e), error: true);
  }
}

class AdminVerifiedSection extends StatelessWidget {
  final AppUser me;
  const AdminVerifiedSection({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('verifiedRequests').limit(50).snapshots(),
      builder: (context, snap) {
        final docs = snap.data?.docs ?? [];
        if (docs.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Verified requests (${docs.length})',
              style: const TextStyle(
                  color: textMain, fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          for (final d in docs)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: card, borderRadius: BorderRadius.circular(20)),
              child: Row(children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: card2,
                  backgroundImage:
                      (d.data()['photoUrl'] ?? '').toString().isNotEmpty
                          ? NetworkImage(d.data()['photoUrl'].toString())
                          : null,
                  child: (d.data()['photoUrl'] ?? '').toString().isEmpty
                      ? const Icon(CupertinoIcons.person, color: Colors.white)
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((d.data()['name'] ?? '').toString(),
                            style: const TextStyle(
                                color: textMain, fontWeight: FontWeight.w700)),
                        Text('@${d.data()['username']}',
                            style: const TextStyle(color: textDim)),
                      ]),
                ),
                _smallBtn('Approve ', const Color(0xFF38BDF8), () async {
                  await db
                     .collection('users')
                     .doc(d.id)
                     .update({'badge': 'verified'});
                  await d.reference.delete();
                  final uDoc = await cachedUser(d.id);
                  if (uDoc != null) {
                    await createNotification(
                        from: me,
                        toUid: d.id,
                        type: 'verified',
                        text: 'You are now verified ');
                  }
                  if (context.mounted) showToast(context, 'Verified ');
                }),
                const SizedBox(width: 8),
                _smallBtn('Reject', const Color(0xFFFF6B6B),
                    () => d.reference.delete()),
              ]),
            ),
          const SizedBox(height: 6),
        ]);
      },
    );
  }
}

// --- Private account follow requests ---
Future<void> acceptFollowRequest(AppUser me, AppUser from) async {
  final batch = db.batch();
  batch.set(db.collection('follows').doc('${from.uid}_${me.uid}'), {
   'followerUid': from.uid,
   'followingUid': me.uid,
   'createdAt': FieldValue.serverTimestamp(),
  });
  batch.delete(db.collection('followRequests').doc('${from.uid}_${me.uid}'));
  await batch.commit();
  await createNotification(
      from: me,
      toUid: from.uid,
      type: 'follow_accept',
      text: '${me.name} accepted your follow request');
}

class FollowRequestsSection extends StatelessWidget {
  final AppUser me;
  const FollowRequestsSection({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: followRequestsStream(me.uid),
      builder: (context, snap) {
        final docs = snap.data?.docs ?? [];
        if (docs.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
            child: Row(children: [
              Text('Follow requests (${docs.length})',
                  style: const TextStyle(
                      color: textMain,
                      fontSize: 18,
                      fontWeight: FontWeight.w800)),
              const SizedBox(width: 8),
              CountDot(count: docs.length),
            ]),
          ),
          for (final d in docs)
            StreamBuilder<AppUser?>(
              stream: userStream(d.data()['fromUid'].toString()),
              builder: (context, us) {
                final u = us.data;
                if (u == null) return const SizedBox.shrink();
                return ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 5),
                  leading: Avatar(user: u, size: 50),
                  title: NameWithBadge(user: u, fontSize: 16),
                  subtitle: Text('@${u.username} wants to follow you',
                      style: const TextStyle(color: textDim)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    _smallBtn('Confirm', purple, () async {
                      await acceptFollowRequest(me, u);
                      if (context.mounted) {
                        showToast(context, '${u.name} now follows you');
                      }
                    }),
                    const SizedBox(width: 8),
                    _smallBtn('Delete', const Color(0xFFFF6B6B),
                        () => d.reference.delete()),
                  ]),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              UserProfilePage(me: me, other: u))),
                );
              },
            ),
        ]);
      },
    );
  }
}

// --- QR profile ---
void showQrProfile(BuildContext context, AppUser user) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: card,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Avatar(user: user, size: 64),
          const SizedBox(height: 12),
          NameWithBadge(user: user, fontSize: 19),
          Text('@${user.username}',
              style: const TextStyle(color: textDim)),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(22)),
            child: QrImageView(
              data: 'lumichat://user/${user.username}',
              size: 210,
              backgroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 16),
          const Text('Scan to find this profile on Lumi Chat',
              style: TextStyle(color: textDim)),
          const SizedBox(height: 16),
          GradientButton(
              label: 'Copy username',
              onTap: () async {
                await Clipboard.setData(
                    ClipboardData(text: '@${user.username} on Lumi Chat'));
                if (ctx.mounted) showToast(ctx, 'Copied');
              }),
        ]),
      ),
    ),
  );
}

// --- Multiple accounts (emails remembered locally, never passwords) ---
String? pendingLoginEmail;

Future<File> _accountsFile() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/lumi_accounts.json');
}

Future<List<String>> savedAccountEmails() async {
  try {
    final f = await _accountsFile();
    if (!await f.exists()) return [];
    final list = jsonDecode(await f.readAsString()) as List;
    return list.map((e) => e.toString()).toList();
  } catch (_) {
    return [];
  }
}

Future<void> rememberAccountEmail(String email) async {
  try {
    final emails = await savedAccountEmails();
    if (!emails.contains(email)) emails.add(email);
    final f = await _accountsFile();
    await f.writeAsString(jsonEncode(emails));
  } catch (_) {}
}

class SwitchAccountPage extends StatefulWidget {
  final AppUser me;
  const SwitchAccountPage({super.key, required this.me});
  @override
  State<SwitchAccountPage> createState() => _SwitchAccountPageState();
}

class _SwitchAccountPageState extends State<SwitchAccountPage> {
  bool busy = false;

  Future<void> _switchTo(SavedAccount a) async {
    if (busy) return;
    setState(() => busy = true);
    justSignedInFresh = true;
    try {
      try {
        await db.collection('users').doc(widget.me.uid).update({
          'online': false,
          'lastSeen': FieldValue.serverTimestamp(),
        });
      } catch (_) {}
      // Firebase replaces the current user; no password prompt needed
      // because the credential came from secure storage.
      await auth.signInWithEmailAndPassword(
          email: a.email, password: a.password);
      if (mounted) Navigator.popUntil(context, (r) => r.isFirst);
    } catch (_) {
      justSignedInFresh = false;
      if (mounted) {
        showToast(context,
            'Saved login failed - password may have changed. '
            'Log in manually to save it again.',
            error: true);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _addAccount() async {
    pendingLoginEmail = null;
    try {
      await db.collection('users').doc(widget.me.uid).update({
        'online': false,
        'lastSeen': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
    await lumiSignOut();
    if (mounted) Navigator.popUntil(context, (r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    return Scaffold(
      appBar: lumiAppBar(context, 'Switch account'),
      body: FutureBuilder<List<SavedAccount>>(
        future: savedAccounts(),
        builder: (context, snap) {
          final accounts = snap.data ?? [];
          return ListView(padding: const EdgeInsets.all(20), children: [
            const Text(
                'Accounts saved on this device switch instantly, '
                'without a password. Save an account by ticking '
                '"Save this device" when you log in.',
                style: TextStyle(color: textDim, height: 1.5)),
            const SizedBox(height: 18),
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: purple.withValues(alpha: 0.5))),
              child: ListTile(
                leading: Avatar(user: me, size: 46),
                title: NameWithBadge(user: me, fontSize: 16),
                subtitle: Text('@${me.username} - current account',
                    style: const TextStyle(color: textDim)),
                trailing: const Icon(CupertinoIcons.checkmark_circle_fill,
                    color: Color(0xFF22C55E)),
              ),
            ),
            for (final a in accounts)
              if (a.username != me.username)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(18),
                      border:
                          Border.all(color: const Color(0xFF232B4D))),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: card2,
                      backgroundImage: a.photoUrl.isNotEmpty
                          ? NetworkImage(a.photoUrl)
                          : null,
                      child: a.photoUrl.isEmpty
                          ? const Icon(CupertinoIcons.person_fill,
                              color: purple)
                          : null,
                    ),
                    title: Text(a.name.isNotEmpty ? a.name : a.email,
                        style: const TextStyle(color: textMain)),
                    subtitle: Text(
                        a.username.isNotEmpty ? '@${a.username}' : a.email,
                        style: const TextStyle(color: textDim)),
                    trailing: IconButton(
                      icon: const Icon(CupertinoIcons.trash_fill,
                          color: textDim, size: 19),
                      tooltip: 'Remove saved account',
                      onPressed: () async {
                        final ok = await lumiConfirm(
                            context,
                            'Remove saved account?',
                            '${a.email} will need its password next time.',
                            action: 'Remove',
                            destructive: true);
                        if (ok) {
                          await removeSavedAccount(a.email);
                          if (mounted) setState(() {});
                        }
                      },
                    ),
                    onTap: busy ? null : () => _switchTo(a),
                  ),
                ),
            if (accounts.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text(
                    'No saved accounts yet. Log in to another account '
                    'with "Save this device" ticked.',
                    style: TextStyle(color: textDim, height: 1.5)),
              ),
            const SizedBox(height: 8),
            GradientButton(
                label: 'Add account', loading: busy, onTap: _addAccount),
          ]);
        },
      ),
    );
  }
}

// --- Broadcast channels ---
class ChannelsSection extends StatelessWidget {
  final AppUser me;
  const ChannelsSection({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
        valueListenable: appPrefs,
        builder: (context, _, __) =>
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: channelsStream(),
      builder: (context, snap) {
        final docs = [...(snap.data?.docs ?? [])]..sort((a, b) =>
            ((b.data()['lastTime'] as Timestamp?)?.millisecondsSinceEpoch ?? 0)
               .compareTo((a.data()['lastTime'] as Timestamp?)
                        ?.millisecondsSinceEpoch ??
                    0));
        if (docs.isEmpty && !me.isAdmin) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 14, 16, 6),
            child: Row(children: [
              Expanded(
                child: Row(children: [
                  const Text('Channels ',
                      style: TextStyle(
                          color: textMain,
                          fontSize: 17,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(width: 8),
                  CountDot(
                      count: docs
                          .where((d) =>
                              channelHasUnread(d.id, d.data(), me.uid))
                          .length),
                ]),
              ),
              if (me.isAdmin)
                TextButton.icon(
                  onPressed: () => _createChannel(context),
                  icon: const Icon(CupertinoIcons.plus_circle_fill,
                      color: purple, size: 19),
                  label: const Text('New channel',
                      style: TextStyle(
                          color: purple, fontWeight: FontWeight.w700)),
                ),
            ]),
          ),
          for (final d in docs.take(5))
            ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 22, vertical: 4),
              leading: GroupAvatar(
                  name: (d.data()['name'] ?? 'Channel').toString(),
                  photoUrl: (d.data()['photoUrl'] ?? '').toString(),
                  size: 50),
              title: Text((d.data()['name'] ?? 'Channel').toString(),
                  style: const TextStyle(
                      color: textMain, fontWeight: FontWeight.w700)),
              subtitle: Text(
                  (d.data()['lastMessage'] ?? 'Broadcast channel').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: textDim,
                      fontWeight:
                          channelHasUnread(d.id, d.data(), me.uid)
                              ? FontWeight.w800
                              : FontWeight.w400)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                    '${List<String>.from(d.data()['followers'] ?? const []).length} followers',
                    style: const TextStyle(color: textDim, fontSize: 11.5)),
                if (channelHasUnread(d.id, d.data(), me.uid)) ...[
                  const SizedBox(width: 8),
                  const CountDot(count: 1),
                ],
              ]),
              onTap: () {
                markChannelSeen(d.id);
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) =>
                            ChannelPage(me: me, channelId: d.id)));
              },
              onLongPress: (me.isAdmin || d.data()['ownerUid'] == me.uid)
                  ? () async {
                      final ok = await lumiConfirm(
                          context,
                         'Delete channel?',
                         '"${d.data()['name']}" and all its updates will be permanently deleted.',
                          action: 'Delete channel',
                          destructive: true);
                      if (!ok) return;
                      await deleteWithMessages(d.reference);
                      await adminLog(me, 'delete_channel',
                          (d.data()['name'] ?? d.id).toString());
                      if (context.mounted) {
                        showToast(context, 'Channel deleted');
                      }
                    }
                  : null,
            ),
        ]);
      },
            ));
  }

  Future<void> _createChannel(BuildContext context) async {
    final name = await lumiTextDialog(context,
        title: 'New broadcast channel',
        hint: 'Channel name',
        action: 'Next');
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    final desc = await lumiTextDialog(context,
        title: 'Channel description',
        hint: 'Description (optional)',
        action: 'Create channel');
    if (desc == null) return;
    await db.collection('channels').add({
     'name': name.trim(),
     'description': desc.trim(),
     'photoUrl': '',
     'ownerUid': me.uid,
     'ownerName': me.name,
     'followers': [me.uid],
     'lastMessage': '',
     'lastTime': FieldValue.serverTimestamp(),
     'createdAt': FieldValue.serverTimestamp(),
    });
    if (context.mounted) showToast(context, 'Channel created ');
  }
}

class ChannelPage extends StatefulWidget {
  final AppUser me;
  final String channelId;
  const ChannelPage({super.key, required this.me, required this.channelId});
  @override
  State<ChannelPage> createState() => _ChannelPageState();
}

class _ChannelPageState extends State<ChannelPage> {
  final textC = TextEditingController();
  @override
  void initState() {
    super.initState();
    markChannelSeen(widget.channelId);
  }
  DocumentReference<Map<String, dynamic>> get ref =>
      db.collection('channels').doc(widget.channelId);

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: ref.snapshots(),
      builder: (context, snap) {
        final d = snap.data?.data() ?? <String, dynamic>{};
        final followers = List<String>.from(d['followers'] ?? const []);
        final following = followers.contains(me.uid);
        final isOwner = d['ownerUid'] == me.uid || me.isAdmin;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: bg,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(CupertinoIcons.back, color: textMain),
              onPressed: () => Navigator.pop(context),
            ),
            titleSpacing: 0,
            title: Row(children: [
              GroupAvatar(
                  name: (d['name'] ?? 'Channel').toString(),
                  photoUrl: (d['photoUrl'] ?? '').toString(),
                  size: 40),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text((d['name'] ?? 'Channel').toString(),
                          style: const TextStyle(
                              color: textMain,
                              fontSize: 16,
                              fontWeight: FontWeight.w700)),
                      Text('${followers.length} followers • Channel',
                          style:
                              const TextStyle(color: textDim, fontSize: 12)),
                    ]),
              ),
            ]),
            actions: [
              if (isOwner)
                IconButton(
                  icon: const Icon(CupertinoIcons.trash_fill,
                      color: Color(0xFFFF6B6B)),
                  onPressed: () async {
                    final ok = await lumiConfirm(
                        context,
                       'Delete channel?',
                       'This channel and all its updates will be permanently deleted.',
                        action: 'Delete channel',
                        destructive: true);
                    if (!ok) return;
                    await deleteWithMessages(ref);
                    await adminLog(me, 'delete_channel',
                        (d['name'] ?? widget.channelId).toString());
                    if (context.mounted) {
                      Navigator.pop(context);
                      showToast(context, 'Channel deleted');
                    }
                  },
                ),
              if (!isOwner)
                TextButton(
                  onPressed: () => ref.update({
                   'followers': following
                        ? FieldValue.arrayRemove([me.uid])
                        : FieldValue.arrayUnion([me.uid])
                  }),
                  child: Text(following ? 'Following' : 'Follow',
                      style: const TextStyle(
                          color: purple, fontWeight: FontWeight.w800)),
                ),
            ],
          ),
          body: Column(children: [
            if ((d['description'] ?? '').toString().isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: card, borderRadius: BorderRadius.circular(16)),
                child: Text(d['description'].toString(),
                    style: const TextStyle(color: textDim, height: 1.45)),
              ),
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: ref
                   .collection('messages')
                   .orderBy('createdAt', descending: true)
                   .limit(50)
                   .snapshots(),
                builder: (context, ms) {
                  final docs = ms.data?.docs ?? [];
                  if (docs.isEmpty) {
                    return const EmptyState(
                        icon: CupertinoIcons.speaker_2,
                        title: 'No updates yet',
                        subtitle: 'Channel updates will appear here.');
                  }
                  return ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                    itemCount: docs.length,
                    itemBuilder: (context, i) {
                      final m = docs[i].data();
                      final reactions =
                          (m['reactions'] as Map?) ?? const {};
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.fromLTRB(15, 11, 15, 9),
                          constraints: BoxConstraints(
                              maxWidth:
                                  MediaQuery.of(context).size.width * 0.82),
                          decoration: BoxDecoration(
                              color: card2,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                  color: const Color(0xFF2A3358))),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((m['senderName'] ?? '').toString(),
                                    style: const TextStyle(
                                        color: Color(0xFFA78BFA),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800)),
                                const SizedBox(height: 3),
                                Text((m['text'] ?? '').toString(),
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 15.5,
                                        height: 1.4)),
                                const SizedBox(height: 7),
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  for (final e in ['❤️', '🔥', '👍', '😮'])
                                    GestureDetector(
                                      onTap: () async {
                                        if (reactions[me.uid] == e) {
                                          await docs[i].reference.update({
                                           'reactions.${me.uid}':
                                                FieldValue.delete()
                                          });
                                        } else {
                                          await docs[i].reference.update(
                                              {'reactions.${me.uid}': e});
                                        }
                                      },
                                      child: Padding(
                                        padding:
                                            const EdgeInsets.only(right: 9),
                                        child: Text(e,
                                            style: TextStyle(
                                                fontSize: 17,
                                                color: reactions[me.uid] == e
                                                    ? null
                                                    : Colors.white54)),
                                      ),
                                    ),
                                  if (reactions.isNotEmpty)
                                    Text('${reactions.length}',
                                        style: const TextStyle(
                                            color: Colors.white60,
                                            fontSize: 12)),
                                  const SizedBox(width: 8),
                                  Text(
                                      timeLabel(
                                          m['createdAt'] as Timestamp?),
                                      style: const TextStyle(
                                          color: Colors.white60,
                                          fontSize: 10.5)),
                                ]),
                              ]),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            if (isOwner)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        controller: textC,
                        style: const TextStyle(color: textMain),
                        minLines: 1,
                        maxLines: 4,
                        decoration: InputDecoration(
                          hintText: 'Post an update...',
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
                      onTap: () async {
                        final text = textC.text.trim();
                        if (text.isEmpty) return;
                        textC.clear();
                        await ref.collection('messages').add({
                         'senderId': me.uid,
                         'senderName': me.name,
                         'text': text,
                         'reactions': <String, String>{},
                         'createdAt': FieldValue.serverTimestamp(),
                        });
                        await ref.update({
                         'lastMessage': text,
                         'lastTime': FieldValue.serverTimestamp(),
                        });
                      },
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: const BoxDecoration(
                            gradient:
                                LinearGradient(colors: [purple, purple2]),
                            shape: BoxShape.circle),
                        child: const Icon(CupertinoIcons.paperplane_fill,
                            color: Colors.white, size: 21),
                      ),
                    ),
                  ]),
                ),
              )
            else
              const SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Only the channel admin can post here ',
                      style: TextStyle(color: textDim)),
                ),
              ),
          ]),
        );
      },
    );
  }
}

// --- Sticker picker (large emoji / text stickers; GIF search needs an
// API key, so it is intentionally not included) ---
Future<String?> showStickerPicker(BuildContext context) {
  const stickers = [
    '😂', '❤️', '🔥', '😍', '😭', '🥺', '😎', '🤣', '😘', '🥰',
    '😴', '🤔', '👍', '👏', '🙏', '💯', '🎉', '⭐', '🌙', '☀️',
    '🐱', '🐶', '🦋', '🌸', '🍓', '🍕', '⚽', '🎮', '🎵', '💜',
   'LOL', 'OMG', 'WOW', 'YES!', 'NO!', 'HI!', 'BYE', 'OK!', 'LOVE', 'COOL',
  ];
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: card,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Stickers',
              style: TextStyle(
                  color: textMain, fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5, mainAxisSpacing: 10, crossAxisSpacing: 10),
            itemCount: stickers.length,
            itemBuilder: (_, i) => GestureDetector(
              onTap: () => Navigator.pop(ctx, stickers[i]),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: card2, borderRadius: BorderRadius.circular(16)),
                child: Text(stickers[i],
                    style: TextStyle(
                        fontSize: stickers[i].length > 2 ? 15 : 30,
                        fontWeight: FontWeight.w900,
                        color: const Color(0xFFEC4899))),
              ),
            ),
          ),
        ]),
      ),
    ),
  );
}

// --- Story stickers overlay: poll / question / music / mention ---
class StoryStickersOverlay extends StatelessWidget {
  final AppUser me;
  final QueryDocumentSnapshot<Map<String, dynamic>> story;
  const StoryStickersOverlay(
      {super.key, required this.me, required this.story});

  @override
  Widget build(BuildContext context) {
    final d = story.data();
    final pollQ = (d['pollQuestion'] ?? '').toString();
    final question = (d['questionText'] ?? '').toString();
    final musicTitle = (d['musicTitle'] ?? '').toString();
    final musicUrl = (d['musicUrl'] ?? '').toString();
    final mention = (d['mentionUsername'] ?? '').toString();
    if (pollQ.isEmpty &&
        question.isEmpty &&
        musicTitle.isEmpty &&
        mention.isEmpty) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: story.reference.snapshots(),
      builder: (context, snap) {
        final live = snap.data?.data() ?? d;
        final votes = (live['pollVotes'] as Map?) ?? const {};
        final answers = (live['questionAnswers'] as Map?) ?? const {};
        final mine = d['uid'] == me.uid;
        Widget box(Widget child) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white24)),
              child: child,
            );
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (mention.isNotEmpty)
              box(GestureDetector(
                onTap: () async {
                  final s = await db
                     .collection('users')
                     .where('username', isEqualTo: mention.toLowerCase())
                     .limit(1)
                     .get();
                  if (s.docs.isNotEmpty && context.mounted) {
                    final u = AppUser.fromDoc(s.docs.first);
                    if (u.uid != me.uid) {
                      Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) =>
                                  UserProfilePage(me: me, other: u)));
                    }
                  }
                },
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(CupertinoIcons.at,
                      color: Colors.white, size: 18),
                  const SizedBox(width: 6),
                  Text(mention,
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 16)),
                ]),
              )),
            if (musicTitle.isNotEmpty)
              box(GestureDetector(
                onTap: () async {
                  if (musicUrl.isNotEmpty) {
                    await launchUrl(Uri.parse(musicUrl),
                        mode: LaunchMode.externalApplication);
                  }
                },
                child: Row(children: [
                  const Icon(CupertinoIcons.music_note_2,
                      color: Color(0xFFEC4899), size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(musicTitle,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700)),
                  ),
                  if (musicUrl.isNotEmpty)
                    const Icon(CupertinoIcons.play_circle_fill,
                        color: Colors.white, size: 24),
                ]),
              )),
            if (pollQ.isNotEmpty)
              box(Column(children: [
                Text(pollQ,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 16)),
                const SizedBox(height: 12),
                Row(children: [
                  for (final opt in [
                    (d['pollOptionA'] ?? 'Yes').toString(),
                    (d['pollOptionB'] ?? 'No').toString()
                  ])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: GestureDetector(
                          onTap: mine
                              ? null
                              : () => story.reference.update(
                                  {'pollVotes.${me.uid}': opt}),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              gradient: votes[me.uid] == opt
                                  ? const LinearGradient(
                                      colors: [purple, Color(0xFFEC4899)])
                                  : null,
                              color: votes[me.uid] == opt ? null : card2,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                                votes.isEmpty
                                    ? opt
                                    : '$opt • ${(votes.values.where((v) => v == opt).length * 100 / votes.length).round()}%',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800)),
                          ),
                        ),
                      ),
                    ),
                ]),
                if (votes.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('${votes.length} votes',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12)),
                  ),
              ])),
            if (question.isNotEmpty)
              box(Column(children: [
                Text(question,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 16)),
                const SizedBox(height: 10),
                if (mine)
                  Text(
                      answers.isEmpty
                          ? 'No answers yet'
                          : answers.values.map((e) => '• $e').join('\n'),
                      style: const TextStyle(color: Colors.white70))
                else if (answers.containsKey(me.uid))
                  Text('Your answer: ${answers[me.uid]}',
                      style: const TextStyle(color: Colors.white70))
                else
                  GestureDetector(
                    onTap: () async {
                      final answer = await lumiTextDialog(context,
                          title: question,
                          hint: 'Type your answer...',
                          action: 'Send');
                      if (answer != null && answer.trim().isNotEmpty) {
                        await story.reference.update(
                            {'questionAnswers.${me.uid}': answer.trim()});
                        await createNotification(
                            from: me,
                            toUid: d['uid'].toString(),
                            type: 'story_question',
                            text:
                               '${me.name} answered your story question');
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                          color: card2,
                          borderRadius: BorderRadius.circular(14)),
                      child: const Text('Type your answer...',
                          style: TextStyle(color: Colors.white70)),
                    ),
                  ),
              ])),
          ]),
        );
      },
    );
  }
}

// --- Scheduled posts (own profile) ---
class ScheduledPostsSection extends StatelessWidget {
  final AppUser me;
  const ScheduledPostsSection({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream:
          db.collection('posts').where('uid', isEqualTo: me.uid).limit(50).snapshots(),
      builder: (context, snap) {
        final now = DateTime.now();
        final docs = (snap.data?.docs ?? []).where((d) {
          final at = d.data()['scheduledAt'] as Timestamp?;
          return at != null && at.toDate().isAfter(now);
        }).toList()
         ..sort((a, b) => (a.data()['scheduledAt'] as Timestamp)
             .compareTo(b.data()['scheduledAt'] as Timestamp));
        if (docs.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 22),
          const Text('Scheduled posts ',
              style: TextStyle(
                  color: textMain, fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          for (final d in docs)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: card, borderRadius: BorderRadius.circular(18)),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: d.data()['type'] == 'video'
                      ? Container(
                          width: 52,
                          height: 52,
                          color: card2,
                          child: const Icon(CupertinoIcons.videocam_fill,
                              color: Colors.white70))
                      : Image.network(
                          (d.data()['mediaUrl'] ?? '').toString(),
                          width: 52,
                          height: 52,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(
                              width: 52, height: 52, color: card2)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            (d.data()['caption'] ?? 'Scheduled post')
                               .toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700)),
                        Text(
                           'Publishes ${timeLabel(d.data()['scheduledAt'] as Timestamp?)}',
                            style: const TextStyle(
                                color: textDim, fontSize: 12)),
                      ]),
                ),
                _smallBtn('Cancel', const Color(0xFFFF6B6B), () async {
                  final ok = await confirmDialog(context,
                     'Cancel scheduled post?', 'It will be deleted.',
                      action: 'Delete', destructive: true);
                  if (ok) await d.reference.delete();
                }),
              ]),
            ),
        ]);
      },
    );
  }
}

// --- Collab invite + deep-link open post ---
Future<void> handleCollabInvite(
    BuildContext context, AppUser me, String postId) async {
  final doc = await db.collection('posts').doc(postId).get();
  if (!doc.exists || !context.mounted) return;
  final d = doc.data()!;
  if (d['collabUid'] != me.uid || d['collabStatus'] != 'pending') {
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => PostDetailPage(me: me, doc: _LivePostDoc(doc))));
    return;
  }
  final ok = await confirmDialog(context, 'Collab invitation ',
     '${d['name']} invited you as co-author of their post. Accept?',
      action: 'Accept');
  await doc.reference
     .update({'collabStatus': ok ? 'accepted' : 'declined'});
  if (ok) {
    await createNotification(
        from: me,
        toUid: d['uid'].toString(),
        type: 'collab_accept',
        text: '${me.name} accepted your collab invitation',
        targetId: postId,
        postId: postId);
  }
  if (context.mounted) {
    showToast(context, ok ? 'Collab accepted ' : 'Collab declined');
  }
}

Future<void> openPostById(BuildContext context, AppUser me, String postId,
    {String commentId = '', bool openComments = false}) async {
  final doc = await db.collection('posts').doc(postId).get();
  if (!doc.exists || !context.mounted) {
    if (context.mounted) showToast(context, 'Post not available', error: true);
    return;
  }
  Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => PostDetailPage(
                me: me,
                doc: _LivePostDoc(doc),
                openComments: openComments,
                highlightCommentId: commentId,
              )));
}

/// True if [post] is scheduled for the future.
bool isScheduledFuture(Map<String, dynamic> post) {
  final at = post['scheduledAt'] as Timestamp?;
  return at != null && at.toDate().isAfter(DateTime.now());
}

// --- Upload confirmation preview (nothing uploads until Confirm) ---
class UploadPreviewPage extends StatefulWidget {
  final String title;
  final List<String> localPaths;
  final bool isVideo;
  final String initialCaption;
  final String captionHint;
  final List<String> summary;
  final String filter;
  const UploadPreviewPage({
    super.key,
    required this.title,
    required this.localPaths,
    this.isVideo = false,
    this.initialCaption = '',
    this.captionHint = 'Write a caption...',
    this.summary = const [],
    this.filter = 'Normal',
  });
  @override
  State<UploadPreviewPage> createState() => _UploadPreviewPageState();
}

class _UploadPreviewPageState extends State<UploadPreviewPage> {
  late final captionC = TextEditingController(text: widget.initialCaption);
  int page = 0;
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
        title: Text(widget.title,
            style: const TextStyle(
                color: textMain, fontWeight: FontWeight.w800)),
      ),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: AspectRatio(
            aspectRatio: widget.isVideo ? 4 / 5 : 1,
            child: widget.isVideo
                ? _LocalVideoPreview(path: widget.localPaths.first)
                : Stack(children: [
                    PageView.builder(
                      itemCount: widget.localPaths.length,
                      onPageChanged: (i) => setState(() => page = i),
                      itemBuilder: (_, i) {
                        final img = Image.file(File(widget.localPaths[i]),
                            fit: BoxFit.cover,
                            width: double.infinity,
                            height: double.infinity);
                        final m = filterMatrix(widget.filter);
                        return m == null
                            ? img
                            : ColorFiltered(
                                colorFilter: ColorFilter.matrix(m),
                                child: img);
                      },
                    ),
                    if (widget.localPaths.length > 1)
                      Positioned(
                        bottom: 12,
                        left: 0,
                        right: 0,
                        child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (var i = 0;
                                  i < widget.localPaths.length;
                                  i++)
                                Container(
                                  width: 7,
                                  height: 7,
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 3),
                                  decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: i == page
                                          ? Colors.white
                                          : Colors.white38),
                                ),
                            ]),
                      ),
                  ]),
          ),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: captionC,
          maxLines: 3,
          style: const TextStyle(color: textMain),
          decoration: inputDeco(widget.captionHint, CupertinoIcons.text_quote),
        ),
        if (widget.summary.isNotEmpty)...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                color: card, borderRadius: BorderRadius.circular(18)),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final line in widget.summary)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(children: [
                        const Icon(CupertinoIcons.checkmark_circle_fill,
                            color: purple, size: 16),
                        const SizedBox(width: 9),
                        Expanded(
                            child: Text(line,
                                style: const TextStyle(color: textMain))),
                      ]),
                    ),
                ]),
          ),
        ],
        const SizedBox(height: 22),
        GradientButton(
            label: 'Confirm upload ',
            onTap: () => Navigator.pop(context, captionC.text.trim())),
        const SizedBox(height: 10),
        GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Container(
            height: 54,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFF232B4D))),
            child: const Text('Back to edit',
                style: TextStyle(
                    color: textMain, fontWeight: FontWeight.w700)),
          ),
        ),
        const SizedBox(height: 12),
        const Center(
          child: Text('Nothing is uploaded until you tap Confirm.',
              style: TextStyle(color: textDim, fontSize: 12.5)),
        ),
      ]),
    );
  }
}

class _LocalVideoPreview extends StatefulWidget {
  final String path;
  const _LocalVideoPreview({required this.path});
  @override
  State<_LocalVideoPreview> createState() => _LocalVideoPreviewState();
}

class _LocalVideoPreviewState extends State<_LocalVideoPreview> {
  VideoPlayerController? _c;
  @override
  void initState() {
    super.initState();
    final c = VideoPlayerController.file(File(widget.path));
    _c = c;
    c.initialize().then((_) {
      if (!mounted) return;
      c.setLooping(true);
      c.play();
      setState(() {});
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null || !c.value.isInitialized) {
      return const Center(child: CircularProgressIndicator(color: purple));
    }
    return GestureDetector(
      onTap: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
            width: c.value.size.width,
            height: c.value.size.height,
            child: VideoPlayer(c)),
      ),
    );
  }
}

/// Upload a local file to R2 with progress (used after preview confirm).
Future<String> uploadLocalFile(String path, String mime,
    {void Function(double progress)? onProgress}) async {
  final bytes = await File(path).readAsBytes();
  if (bytes.length > 25 * 1024 * 1024) {
    throw Exception('File is too large (max 25 MB).');
  }
  return uploadBytes(bytes, mime, onProgress: onProgress);
}

// --- Chat lock PIN (hashed, stored only on this device) ---
String _pinHash(String uid, String pin) {
  var h = 0x811c9dc5;
  final s = 'lumi:$uid:$pin';
  for (var round = 0; round < 2000; round++) {
    for (final c in s.codeUnits) {
      h ^= c + round;
      h = (h * 0x01000193) & 0xffffffff;
    }
  }
  return h.toRadixString(16);
}

Future<File> _pinFile() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/lumi_chat_pin.json');
}

Future<bool> hasChatPin() async {
  try {
    final f = await _pinFile();
    if (!await f.exists()) return false;
    final m = jsonDecode(await f.readAsString()) as Map;
    return (m['hash'] ?? '').toString().isNotEmpty;
  } catch (_) {
    return false;
  }
}

Future<void> setChatPin(String uid, String pin) async {
  final f = await _pinFile();
  await f.writeAsString(jsonEncode({'uid': uid, 'hash': _pinHash(uid, pin)}));
}

Future<bool> verifyChatPin(String uid, String pin) async {
  try {
    final f = await _pinFile();
    if (!await f.exists()) return false;
    final m = jsonDecode(await f.readAsString()) as Map;
    return m['hash'] == _pinHash(uid, pin);
  } catch (_) {
    return false;
  }
}

/// Chats unlocked during this app session.
final Set<String> unlockedChats = {};

Future<bool> promptSetPin(BuildContext context, AppUser me) async {
  final c1 = TextEditingController();
  final c2 = TextEditingController();
  final ok = await lumiDialog<bool>(context,
      title: 'Set chat PIN ',
      subtitle: '4-6 digit PIN. Locked chats will ask for it.',
      child: Column(children: [
        TextField(
            controller: c1,
            obscureText: true,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: textMain),
            decoration: inputDeco('New PIN', CupertinoIcons.lock)),
        const SizedBox(height: 12),
        TextField(
            controller: c2,
            obscureText: true,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: textMain),
            decoration: inputDeco('Repeat PIN', CupertinoIcons.lock)),
      ]),
      actions: [
        lumiCancelBtn(context),
        lumiActionBtn('Save', () => Navigator.pop(context, true)),
      ]);
  if (ok != true) return false;
  final pin = c1.text.trim();
  if (pin.length < 4 || pin.length > 6 || int.tryParse(pin) == null) {
    if (context.mounted) showToast(context, 'PIN must be 4-6 digits', error: true);
    return false;
  }
  if (pin != c2.text.trim()) {
    if (context.mounted) showToast(context, 'PINs do not match', error: true);
    return false;
  }
  await setChatPin(me.uid, pin);
  if (context.mounted) showToast(context, 'Chat PIN saved ');
  return true;
}

/// Returns true when the chat may open (not locked, already unlocked,
/// or correct PIN entered).
Future<bool> ensureChatUnlocked(
    BuildContext context, AppUser me, String convId, bool locked) async {
  if (!locked || unlockedChats.contains(convId)) return true;
  final pin = await lumiTextDialog(context,
      title: 'Locked chat ',
      hint: 'Enter your chat PIN',
      action: 'Unlock');
  final ok = pin != null;
  final c = TextEditingController(text: pin ?? '');
  if (ok != true) return false;
  final good = await verifyChatPin(me.uid, c.text.trim());
  if (good) {
    unlockedChats.add(convId);
  } else if (context.mounted) {
    showToast(context, 'Wrong PIN', error: true);
  }
  return good;
}

// --- Message requests ---
class MessageRequestsEntry extends StatelessWidget {
  final AppUser me;
  const MessageRequestsEntry({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: conversationsStream(me.uid),
      builder: (context, snap) {
        final pending = (snap.data?.docs ?? []).where((d) {
          final data = d.data();
          return data['requestStatus'] == 'pending' &&
              data['requestedBy'] != me.uid;
        }).length;
        if (pending == 0) return const SizedBox.shrink();
        return ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 22, vertical: 4),
          leading: Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
                gradient: const LinearGradient(
                    colors: [purple, Color(0xFFEC4899)]),
                shape: BoxShape.circle),
            child: const Icon(CupertinoIcons.tray_fill,
                color: Colors.white, size: 22),
          ),
          title: Text('Message requests ($pending)',
              style: const TextStyle(
                  color: textMain, fontWeight: FontWeight.w800)),
          subtitle: const Text('People who are not your friends yet',
              style: TextStyle(color: textDim)),
          trailing: CountDot(count: pending),
          onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => MessageRequestsPage(me: me))),
        );
      },
    );
  }
}

class MessageRequestsPage extends StatelessWidget {
  final AppUser me;
  const MessageRequestsPage({super.key, required this.me});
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
        title: const Text('Message requests',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: conversationsStream(me.uid),
        builder: (context, snap) {
          final docs = (snap.data?.docs ?? []).where((d) {
            final data = d.data();
            return data['requestStatus'] == 'pending' &&
                data['requestedBy'] != me.uid;
          }).toList();
          if (docs.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.tray,
                title: 'No message requests',
                subtitle: 'Requests from non-friends will appear here.');
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 10),
            itemCount: docs.length,
            itemBuilder: (context, i) {
              final d = docs[i];
              final otherUid = List<String>.from(
                      d.data()['participants'] ?? const [])
                 .firstWhere((x) => x != me.uid, orElse: () => '');
              return StreamBuilder<AppUser?>(
                stream: userStream(otherUid),
                builder: (context, us) {
                  final u = us.data;
                  if (u == null) return const SizedBox.shrink();
                  return Container(
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                        color: card, borderRadius: BorderRadius.circular(20)),
                    child: Column(children: [
                      Row(children: [
                        Avatar(user: u, size: 54),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                NameWithBadge(user: u, fontSize: 16),
                                Text('@${u.username}',
                                    style: const TextStyle(color: textDim)),
                                const SizedBox(height: 3),
                                Text(
                                    (d.data()['lastMessage'] ?? '')
                                       .toString(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: textMain, height: 1.35)),
                              ]),
                        ),
                      ]),
                      const SizedBox(height: 14),
                      Row(children: [
                        Expanded(
                          child: GradientButton(
                            label: 'Accept',
                            onTap: () async {
                              await d.reference
                                 .update({'requestStatus': 'accepted'});
                              if (context.mounted) {
                                Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            ChatPage(me: me, other: u)));
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: GestureDetector(
                            onTap: () => d.reference
                               .update({'requestStatus': 'declined'}),
                            child: Container(
                              height: 54,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                  color: card2,
                                  borderRadius: BorderRadius.circular(18)),
                              child: const Text('Decline',
                                  style: TextStyle(
                                      color: textMain,
                                      fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: () async {
                            final ok = await confirmDialog(
                                context,
                               'Block ${u.name}?',
                               'They will not be able to message you.',
                                action: 'Block',
                                destructive: true);
                            if (ok) {
                              await blockUser(me.uid, u.uid);
                              await d.reference
                                 .update({'requestStatus': 'declined'});
                            }
                          },
                          child: Container(
                            width: 54,
                            height: 54,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                                color: const Color(0xFF3A1626),
                                borderRadius: BorderRadius.circular(18)),
                            child: const Icon(CupertinoIcons.nosign,
                                color: Color(0xFFFF6B6B)),
                          ),
                        ),
                      ]),
                    ]),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
