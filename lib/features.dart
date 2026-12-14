part of 'main.dart';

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
                  final sorted = [...docs]..sort((a, b) =>
                      ((b.data()['createdAt'] as Timestamp?)
                                  ?.millisecondsSinceEpoch ??
                              0)
                          .compareTo((a.data()['createdAt'] as Timestamp?)
                                  ?.millisecondsSinceEpoch ??
                              0));
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _section('Friend requests (${docs.length})'),
                      for (final d in sorted)
                        if (byId[d.data()['fromUid'].toString()] != null)
                          Builder(builder: (context) {
                            final u = byId[d.data()['fromUid'].toString()]!;
                            return Container(
                              margin:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 10),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                  color: card,
                                  borderRadius: BorderRadius.circular(20)),
                              child: Column(children: [
                                Row(children: [
                                  Avatar(user: u, size: 54),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          NameWithBadge(user: u, fontSize: 16),
                                          const SizedBox(height: 2),
                                          Text(
                                              '@${u.username} • ${relativeTime(d.data()['createdAt'] as Timestamp?)}',
                                              style: const TextStyle(
                                                  color: textDim,
                                                  fontSize: 12.5)),
                                          const Text(
                                              'sent you a friend request',
                                              style: TextStyle(
                                                  color: textDim,
                                                  fontSize: 12.5)),
                                        ]),
                                  ),
                                ]),
                                const SizedBox(height: 12),
                                Row(children: [
                                  Expanded(
                                    child: GradientButton(
                                      label: 'Accept',
                                      onTap: () async {
                                        await acceptFriendRequest(me, u);
                                        if (context.mounted) {
                                          showToast(context,
                                              'You are now friends 🎉');
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => declineFriendRequest(
                                          me.uid, u.uid),
                                      child: Container(
                                        height: 54,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                            color: card2,
                                            borderRadius:
                                                BorderRadius.circular(18)),
                                        child: const Text('Decline',
                                            style: TextStyle(
                                                color: textMain,
                                                fontWeight: FontWeight.w700)),
                                      ),
                                    ),
                                  ),
                                ]),
                              ]),
                            );
                          }),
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
                      _section('Sent requests'),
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
                          _section('All friends (${friendIds.length})'),
                          if (friendIds.isEmpty)
                            const Padding(
                              padding: EdgeInsets.fromLTRB(22, 6, 22, 24),
                              child: Text(
                                  'No friends yet. Send a friend request from Search.',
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
              placeholder: 'Announcement for all users...',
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
      if (context.mounted) showToast(context, 'Broadcast sent');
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
              const Text('Set badge',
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
                          showToast(context, '${u.name} badge set to $b');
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
                        child: Text(u.isAdmin ? 'Remove admin' : 'Make admin',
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
                        if (u.banned) {
                          await db.collection('users').doc(u.uid).update({
                            'banned': false,
                            'banReason': '',
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            showToast(context, 'User unbanned');
                          }
                          return;
                        }
                        final reasonC = TextEditingController();
                        final ok = await showCupertinoDialog<bool>(
                          context: context,
                          builder: (_) => CupertinoAlertDialog(
                            title: Text('Ban ${u.name}?'),
                            content: Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: CupertinoTextField(
                                  controller: reasonC,
                                  placeholder: 'Reason for ban...',
                                  maxLines: 3),
                            ),
                            actions: [
                              CupertinoDialogAction(
                                  onPressed: () =>
                                      Navigator.pop(context, false),
                                  child: const Text('Cancel')),
                              CupertinoDialogAction(
                                  isDestructiveAction: true,
                                  onPressed: () =>
                                      Navigator.pop(context, true),
                                  child: const Text('Ban user')),
                            ],
                          ),
                        );
                        if (ok == true) {
                          await db.collection('users').doc(u.uid).update({
                            'banned': true,
                            'banReason': reasonC.text.trim().isEmpty
                                ? 'Violation of community guidelines'
                                : reasonC.text.trim(),
                            'bannedAt': FieldValue.serverTimestamp(),
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            showToast(context, 'User banned');
                          }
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
                    showToast(context, 'User profile deleted');
                  }
                },
                child: Container(
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: const Color(0xFF3A1626),
                      borderRadius: BorderRadius.circular(15)),
                  child: const Text('Delete profile',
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
                    _appeals(context),
                    const Text('All users',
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

  Widget _appeals(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('appeals').snapshots(),
      builder: (context, snap) {
        final docs = snap.data?.docs ?? [];
        if (docs.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Ban appeals (${docs.length})',
                style: const TextStyle(
                    color: textMain,
                    fontSize: 18,
                    fontWeight: FontWeight.w800)),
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
                          '${(d.data()['name'] ?? '').toString()} (@${(d.data()['username'] ?? '').toString()})',
                          style: const TextStyle(
                              color: textMain, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text((d.data()['text'] ?? '').toString(),
                          style: const TextStyle(
                              color: textDim, height: 1.45)),
                      const SizedBox(height: 14),
                      Row(children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: () async {
                              await db
                                  .collection('users')
                                  .doc(d.id)
                                  .update({'banned': false, 'banReason': ''});
                              await d.reference.delete();
                              if (context.mounted) {
                                showToast(
                                    context, 'Appeal approved, user unbanned');
                              }
                            },
                            child: Container(
                              height: 44,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                      colors: [purple, purple2]),
                                  borderRadius: BorderRadius.circular(14)),
                              child: const Text('Approve',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: GestureDetector(
                            onTap: () async {
                              await d.reference.delete();
                              if (context.mounted) {
                                showToast(context, 'Appeal rejected');
                              }
                            },
                            child: Container(
                              height: 44,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                  color: const Color(0xFF3A1626),
                                  borderRadius: BorderRadius.circular(14)),
                              child: const Text('Reject',
                                  style: TextStyle(
                                      color: Color(0xFFFF6B6B),
                                      fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ),
                      ]),
                    ]),
              ),
            const SizedBox(height: 6),
          ],
        );
      },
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
        text: (cfg['updateMessage'] ?? 'A new version is available. Please update.')
            .toString());
    final maintC = TextEditingController(
        text: (cfg['maintenanceMessage'] ??
                'The app is under maintenance. Please check back soon.')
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
      if (context.mounted) showToast(context, 'Settings saved');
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

// ---------------------------------------------------------------------------
// Blocking / uploads / shared widgets
// ---------------------------------------------------------------------------

Future<void> blockUser(String me, String other) =>
    db.collection('blockedUsers').doc('${me}_$other').set({
      'blockerUid': me,
      'blockedUid': other,
      'createdAt': FieldValue.serverTimestamp(),
    });

Future<void> unblockUser(String me, String other) =>
    db.collection('blockedUsers').doc('${me}_$other').delete();

Stream<bool> blockedEitherStream(String me, String other) {
  // Emits true if either direction block doc exists. Uses two listeners
  // merged manually via async* is complex; instead listen to collection
  // query on blockerUid in [me, other] is not supported, so caller uses
  // BlockedGate widget below. This helper checks one direction.
  return db
      .collection('blockedUsers')
      .doc('${me}_$other')
      .snapshots()
      .map((d) => d.exists);
}

class BlockedGate extends StatelessWidget {
  final String me;
  final String other;
  final Widget Function(bool iBlocked, bool theyBlocked) builder;
  const BlockedGate(
      {super.key,
      required this.me,
      required this.other,
      required this.builder});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: blockedEitherStream(me, other),
      builder: (context, a) => StreamBuilder<bool>(
        stream: blockedEitherStream(other, me),
        builder: (context, b) => builder(a.data ?? false, b.data ?? false),
      ),
    );
  }
}

Future<String> uploadBytes(List<int> bytes, String mime) async {
  http.Response res;
  try {
    res = await http
        .post(Uri.parse(r2UploadEndpoint),
            headers: {'content-type': mime}, body: bytes)
        .timeout(const Duration(seconds: 90));
  } catch (_) {
    throw Exception('Upload failed. Check your connection and try again.');
  }
  if (res.statusCode != 200) {
    throw Exception('Upload failed (${res.statusCode})');
  }
  final data = jsonDecode(res.body) as Map<String, dynamic>;
  final url = (data['url'] ?? '').toString();
  if (url.isEmpty) throw Exception('Upload failed');
  return url;
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  const EmptyState(
      {super.key,
      required this.icon,
      required this.title,
      this.subtitle = ''});
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
                color: card, borderRadius: BorderRadius.circular(24)),
            child: Icon(icon, color: purple, size: 34),
          ),
          const SizedBox(height: 16),
          Text(title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: textMain,
                  fontSize: 17,
                  fontWeight: FontWeight.w700)),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(color: textDim, height: 1.5)),
          ],
        ]),
      ),
    );
  }
}

String durationLabel(int seconds) {
  final m = seconds ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

class VoiceBubble extends StatefulWidget {
  final String url;
  final int durationSec;
  final bool mine;
  const VoiceBubble(
      {super.key,
      required this.url,
      required this.durationSec,
      required this.mine});
  @override
  State<VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<VoiceBubble> {
  final AudioPlayer player = AudioPlayer();
  bool playing = false;
  Duration pos = Duration.zero;
  Duration total = Duration.zero;
  StreamSubscription<Duration>? posSub;
  StreamSubscription<Duration>? durSub;
  StreamSubscription<PlayerState>? stateSub;

  @override
  void initState() {
    super.initState();
    total = Duration(seconds: widget.durationSec);
    posSub = player.onPositionChanged.listen((d) {
      if (mounted) setState(() => pos = d);
    });
    durSub = player.onDurationChanged.listen((d) {
      if (mounted) setState(() => total = d);
    });
    stateSub = player.onPlayerStateChanged.listen((st) {
      if (mounted) {
        setState(() {
          playing = st == PlayerState.playing;
          if (st == PlayerState.completed) pos = Duration.zero;
        });
      }
    });
  }

  @override
  void dispose() {
    posSub?.cancel();
    durSub?.cancel();
    stateSub?.cancel();
    player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      if (playing) {
        await player.pause();
      } else if (pos > Duration.zero && pos < total) {
        await player.resume();
      } else {
        await player.play(UrlSource(widget.url));
      }
    } catch (_) {
      if (mounted) showToast(context, 'Could not play voice message', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final frac = total.inMilliseconds > 0
        ? (pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      GestureDetector(
        onTap: _toggle,
        child: Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(
              color: Colors.white24, shape: BoxShape.circle),
          child: Icon(playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
              color: Colors.white, size: 19),
        ),
      ),
      const SizedBox(width: 10),
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 130,
          child: LinearProgressIndicator(
            value: frac,
            minHeight: 4,
            backgroundColor: Colors.white24,
            valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 5),
        Text(
            '${durationLabel(pos.inSeconds)} / ${durationLabel(total.inSeconds)}',
            style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
      ]),
    ]);
  }
}

/// Mic button: tap to start recording, tap again to stop and send.
class VoiceRecordButton extends StatefulWidget {
  final Future<void> Function(String url, int durationSec) onSend;
  const VoiceRecordButton({super.key, required this.onSend});
  @override
  State<VoiceRecordButton> createState() => _VoiceRecordButtonState();
}

class _VoiceRecordButtonState extends State<VoiceRecordButton> {
  final AudioRecorder recorder = AudioRecorder();
  bool recording = false;
  bool uploading = false;
  DateTime? startedAt;
  Timer? ticker;
  int elapsed = 0;

  @override
  void dispose() {
    ticker?.cancel();
    recorder.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (uploading) return;
    if (!recording) {
      try {
        if (!await recorder.hasPermission()) {
          if (mounted) {
            showToast(context, 'Microphone permission denied', error: true);
          }
          return;
        }
        final dir = await getTemporaryDirectory();
        final path =
            '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
        await recorder.start(
            const RecordConfig(encoder: AudioEncoder.aacLc), path: path);
        if (!mounted) return;
        setState(() {
          recording = true;
          startedAt = DateTime.now();
          elapsed = 0;
        });
        ticker = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() => elapsed++);
        });
      } catch (_) {
        if (mounted) {
          showToast(context, 'Could not start recording', error: true);
        }
      }
    } else {
      ticker?.cancel();
      setState(() {
        recording = false;
        uploading = true;
      });
      try {
        final path = await recorder.stop();
        final secs = startedAt == null
            ? elapsed
            : DateTime.now().difference(startedAt!).inSeconds;
        if (path == null) throw Exception('Recording failed');
        final bytes = await File(path).readAsBytes();
        final url = await uploadBytes(bytes, 'audio/mp4');
        await widget.onSend(url, secs < 1 ? 1 : secs);
      } catch (e) {
        if (mounted) {
          showToast(context,
              e.toString().replaceFirst('Exception: ', ''),
              error: true);
        }
      } finally {
        if (mounted) setState(() => uploading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _toggle,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: recording ? const Color(0xFF3A1626) : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (uploading)
            const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    color: purple, strokeWidth: 2.5))
          else
            Icon(recording ? CupertinoIcons.stop_circle_fill : CupertinoIcons.mic_fill,
                color: recording ? const Color(0xFFFF6B6B) : purple,
                size: 26),
          if (recording) ...[
            const SizedBox(width: 6),
            Text(durationLabel(elapsed),
                style: const TextStyle(
                    color: Color(0xFFFF6B6B), fontWeight: FontWeight.w700)),
          ],
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared message bubble + actions (1-1 and group)
// ---------------------------------------------------------------------------

class MessageBubble extends StatelessWidget {
  final AppUser me;
  final Map<String, dynamic> data;
  final DocumentReference<Map<String, dynamic>> docRef;
  final String? senderName;
  final String senderBadge;
  final bool seen;
  final bool showSeen;
  final void Function(Map<String, dynamic> data, String id)? onReply;
  const MessageBubble({
    super.key,
    required this.me,
    required this.data,
    required this.docRef,
    this.senderName,
    this.senderBadge = 'none',
    this.seen = false,
    this.showSeen = false,
    this.onReply,
  });

  Future<void> _actions(BuildContext context) async {
    final mine = data['senderId'] == me.uid;
    final deleted = data['deleted'] == true;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) {
        Widget item(IconData icon, String label, VoidCallback fn,
            {bool danger = false}) {
          return ListTile(
            leading: Icon(icon,
                color: danger ? const Color(0xFFFF6B6B) : purple),
            title: Text(label,
                style: TextStyle(
                    color: danger ? const Color(0xFFFF6B6B) : textMain,
                    fontWeight: FontWeight.w600)),
            onTap: () {
              Navigator.pop(ctx);
              fn();
            },
          );
        }

        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 14),
            if (!deleted)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final e in ['❤️', '😂', '😮', '😢', '👍', '🔥'])
                    GestureDetector(
                      onTap: () async {
                        Navigator.pop(ctx);
                        final reactions =
                            (data['reactions'] as Map?) ?? const {};
                        if (reactions[me.uid] == e) {
                          await docRef.update(
                              {'reactions.${me.uid}': FieldValue.delete()});
                        } else {
                          await docRef.update({'reactions.${me.uid}': e});
                        }
                      },
                      child: Text(e, style: const TextStyle(fontSize: 28)),
                    ),
                ],
              ),
            const SizedBox(height: 8),
            if (!deleted && onReply != null)
              item(CupertinoIcons.reply, 'Reply',
                  () => onReply!(data, docRef.id)),
            if (!deleted)
              item(CupertinoIcons.arrowshape_turn_up_right, 'Forward', () {
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) =>
                            ForwardPage(me: me, data: data)));
              }),
            if (!deleted && (data['text'] ?? '').toString().isNotEmpty)
              item(CupertinoIcons.doc_on_doc, 'Copy text', () async {
                await Clipboard.setData(
                    ClipboardData(text: data['text'].toString()));
                if (context.mounted) showToast(context, 'Copied');
              }),
            if (!deleted &&
                (data['imageUrl'] ?? '').toString().isNotEmpty)
              item(CupertinoIcons.arrow_down_circle,
                  'Open / Download image', () async {
                await launchUrl(Uri.parse(data['imageUrl'].toString()),
                    mode: LaunchMode.externalApplication);
              }),
            item(CupertinoIcons.trash, 'Delete for me', () async {
              await docRef.update({
                'deletedFor': FieldValue.arrayUnion([me.uid])
              });
            }, danger: true),
            if (mine && !deleted)
              item(CupertinoIcons.trash_fill, 'Delete for everyone',
                  () async {
                await docRef.update({'deleted': true, 'text': ''});
              }, danger: true),
            const SizedBox(height: 10),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final mine = data['senderId'] == me.uid;
    final deleted = data['deleted'] == true;
    final replyTo = data['replyTo'] as Map?;
    final reactions = (data['reactions'] as Map?) ?? const {};
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: () => _actions(context),
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.74),
          decoration: BoxDecoration(
            gradient: mine
                ? const LinearGradient(colors: [purple, purple2])
                : null,
            color: mine ? null : card2,
            border: mine
                ? null
                : Border.all(color: const Color(0xFF2A3358)),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(20),
              topRight: const Radius.circular(20),
              bottomLeft: Radius.circular(mine ? 20 : 6),
              bottomRight: Radius.circular(mine ? 6 : 20),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (senderName != null && !mine)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(senderName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Color(0xFFA78BFA),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700)),
                    ),
                    if (senderBadge != 'none') ...[
                      const SizedBox(width: 6),
                      BadgePill(badge: senderBadge),
                    ],
                  ]),
                ),
              if (deleted)
                const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(CupertinoIcons.nosign,
                      color: Colors.white54, size: 15),
                  SizedBox(width: 6),
                  Text('This message was deleted',
                      style: TextStyle(
                          color: Colors.white54,
                          fontStyle: FontStyle.italic,
                          fontSize: 14)),
                ])
              else ...[
                if (replyTo != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 7),
                    padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                    decoration: BoxDecoration(
                      color: Colors.black26,
                      borderRadius: BorderRadius.circular(12),
                      border: const Border(
                          left: BorderSide(color: Colors.white70, width: 3)),
                    ),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((replyTo['senderName'] ?? '').toString(),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700)),
                          Text((replyTo['text'] ?? '').toString(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 12.5)),
                        ]),
                  ),
                if (data['type'] == 'image' &&
                    (data['imageUrl'] ?? '').toString().isNotEmpty)
                  GestureDetector(
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => ImageViewerPage(
                              url: data['imageUrl'].toString())),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.network(data['imageUrl'].toString(),
                          width: 220,
                          fit: BoxFit.cover,
                          loadingBuilder: (_, child, progress) =>
                              progress == null
                                  ? child
                                  : const SizedBox(
                                      width: 220,
                                      height: 160,
                                      child: Center(
                                          child: CircularProgressIndicator(
                                              color: purple))),
                          errorBuilder: (_, __, ___) => const SizedBox(
                              width: 220,
                              height: 120,
                              child: Icon(CupertinoIcons.photo,
                                  color: textDim, size: 48))),
                    ),
                  ),
                if (data['type'] == 'voice' &&
                    (data['audioUrl'] ?? '').toString().isNotEmpty)
                  VoiceBubble(
                    url: data['audioUrl'].toString(),
                    durationSec:
                        (data['durationSec'] as num?)?.toInt() ?? 0,
                    mine: mine,
                  ),
                if ((data['text'] ?? '').toString().isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(
                        top: data['type'] == 'image' ? 7 : 0),
                    child: Text(data['text'].toString(),
                        style: const TextStyle(
                            color: Colors.white, fontSize: 15.5, height: 1.35)),
                  ),
              ],
              const SizedBox(height: 3),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (reactions.isNotEmpty) ...[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                        color: Colors.black26,
                        borderRadius: BorderRadius.circular(12)),
                    child: Text(
                        reactions.values.toSet().join(' ') +
                            (reactions.length > 1
                                ? ' ${reactions.length}'
                                : ''),
                        style: const TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(timeLabel(data['createdAt'] as Timestamp?),
                    style: const TextStyle(
                        color: Colors.white60, fontSize: 10.5)),
                if (mine && showSeen) ...[
                  const SizedBox(width: 4),
                  Icon(
                    seen
                        ? CupertinoIcons.checkmark_alt_circle_fill
                        : CupertinoIcons.checkmark_alt,
                    size: 14,
                    color: seen ? const Color(0xFF7DD3FC) : Colors.white60,
                  ),
                ],
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class ForwardPage extends StatelessWidget {
  final AppUser me;
  final Map<String, dynamic> data;
  const ForwardPage({super.key, required this.me, required this.data});

  Map<String, dynamic> _payload() => {
        'senderId': me.uid,
        'senderName': me.name,
        'text': (data['text'] ?? '').toString(),
        'type': (data['type'] ?? 'text').toString(),
        'imageUrl': (data['imageUrl'] ?? '').toString(),
        'audioUrl': (data['audioUrl'] ?? '').toString(),
        'durationSec': (data['durationSec'] as num?)?.toInt() ?? 0,
        'forwarded': true,
        'seenBy': [me.uid],
        'createdAt': FieldValue.serverTimestamp(),
      };

  String _preview() {
    if (data['type'] == 'image') return '📷 Photo';
    if (data['type'] == 'voice') return '🎤 Voice message';
    return (data['text'] ?? '').toString();
  }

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
        title: const Text('Forward to',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('users').snapshots(),
        builder: (context, usersSnap) {
          final byId = <String, AppUser>{
            for (final d in usersSnap.data?.docs ?? [])
              d.id: AppUser.fromDoc(d)
          };
          return ListView(children: [
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: db
                  .collection('friendships')
                  .where('users', arrayContains: me.uid)
                  .snapshots(),
              builder: (context, snap) {
                final ids = <String>[
                  for (final d in snap.data?.docs ?? [])
                    ...(List<String>.from(d.data()['users'] ?? const [])
                        .where((x) => x != me.uid)),
                ];
                return Column(children: [
                  for (final id in ids)
                    if (byId[id] != null)
                      ListTile(
                        leading: Avatar(user: byId[id]!, size: 48),
                        title: NameWithBadge(user: byId[id]!, fontSize: 16),
                        subtitle: Text('@${byId[id]!.username}',
                            style: const TextStyle(color: textDim)),
                        onTap: () async {
                          final cid = convIdFor(me.uid, id);
                          final ref =
                              db.collection('conversations').doc(cid);
                          await ref.set({
                            'participants': [me.uid, id],
                            'lastMessage': _preview(),
                            'lastTime': FieldValue.serverTimestamp(),
                            'unread.$id': FieldValue.increment(1),
                          }, SetOptions(merge: true));
                          await ref.collection('messages').add(_payload());
                          pushNotify(id, me.name, _preview(),
                              data: {'type': 'chat', 'chatUid': me.uid});
                          if (context.mounted) {
                            Navigator.pop(context);
                            showToast(context, 'Message forwarded');
                          }
                        },
                      ),
                ]);
              },
            ),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: db
                  .collection('groups')
                  .where('members', arrayContains: me.uid)
                  .snapshots(),
              builder: (context, snap) {
                final docs = snap.data?.docs ?? [];
                return Column(children: [
                  for (final d in docs)
                    ListTile(
                      leading: GroupAvatar(
                        name: (d.data()['name'] ?? 'Group').toString(),
                        photoUrl: (d.data()['photoUrl'] ?? '').toString(),
                        size: 48,
                      ),
                      title: Text((d.data()['name'] ?? 'Group').toString(),
                          style: const TextStyle(
                              color: textMain, fontWeight: FontWeight.w700)),
                      subtitle: const Text('Group',
                          style: TextStyle(color: textDim)),
                      onTap: () async {
                        await d.reference
                            .collection('groupMessages')
                            .add(_payload());
                        await d.reference.update({
                          'lastMessage': '${me.name}: ${_preview()}',
                          'lastTime': FieldValue.serverTimestamp(),
                        });
                        if (context.mounted) {
                          Navigator.pop(context);
                          showToast(context, 'Message forwarded');
                        }
                      },
                    ),
                ]);
              },
            ),
          ]);
        },
      ),
    );
  }
}

class UserListPage extends StatelessWidget {
  final String title;
  final AppUser me;
  final Stream<List<String>> idsStream;
  const UserListPage(
      {super.key,
      required this.title,
      required this.me,
      required this.idsStream});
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
        title: Text(title,
            style: const TextStyle(
                color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('users').snapshots(),
        builder: (context, usersSnap) {
          final byId = <String, AppUser>{
            for (final d in usersSnap.data?.docs ?? [])
              d.id: AppUser.fromDoc(d)
          };
          return StreamBuilder<List<String>>(
            stream: idsStream,
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Center(
                    child: CircularProgressIndicator(color: purple));
              }
              final ids = snap.data!;
              if (ids.isEmpty) {
                return EmptyState(
                    icon: CupertinoIcons.person_2,
                    title: 'No one here yet',
                    subtitle: 'This list is empty right now.');
              }
              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                itemCount: ids.length,
                itemBuilder: (context, i) {
                  final u = byId[ids[i]];
                  if (u == null) return const SizedBox.shrink();
                  return ListTile(
                    leading: Avatar(user: u, size: 50),
                    title: NameWithBadge(user: u, fontSize: 16),
                    subtitle: Text('@${u.username} • ${lastSeenLabel(u)}',
                        style: const TextStyle(color: textDim)),
                    onTap: u.uid == me.uid
                        ? null
                        : () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      UserProfilePage(me: me, other: u)),
                            ),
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

class BlockedUsersPage extends StatelessWidget {
  final AppUser me;
  const BlockedUsersPage({super.key, required this.me});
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
        title: const Text('Blocked users',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db.collection('users').snapshots(),
        builder: (context, usersSnap) {
          final byId = <String, AppUser>{
            for (final d in usersSnap.data?.docs ?? [])
              d.id: AppUser.fromDoc(d)
          };
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db
                .collection('blockedUsers')
                .where('blockerUid', isEqualTo: me.uid)
                .snapshots(),
            builder: (context, snap) {
              final docs = snap.data?.docs ?? [];
              if (docs.isEmpty) {
                return const EmptyState(
                    icon: CupertinoIcons.nosign,
                    title: 'No blocked users',
                    subtitle: 'People you block will appear here.');
              }
              return ListView.builder(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                itemCount: docs.length,
                itemBuilder: (context, i) {
                  final uid = docs[i].data()['blockedUid'].toString();
                  final u = byId[uid];
                  if (u == null) return const SizedBox.shrink();
                  return ListTile(
                    leading: Avatar(user: u, size: 50),
                    title: NameWithBadge(user: u, fontSize: 16),
                    subtitle: Text('@${u.username}',
                        style: const TextStyle(color: textDim)),
                    trailing: TextButton(
                      onPressed: () async {
                        await unblockUser(me.uid, uid);
                        if (context.mounted) {
                          showToast(context, '${u.name} unblocked');
                        }
                      },
                      child: const Text('Unblock',
                          style: TextStyle(
                              color: purple, fontWeight: FontWeight.w700)),
                    ),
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

// ---------------------------------------------------------------------------
// Stories
// ---------------------------------------------------------------------------

class StoryRow extends StatelessWidget {
  final AppUser me;
  const StoryRow({super.key, required this.me});

  Future<void> _addStory(BuildContext context) async {
    final captionC = TextEditingController();
    var closeOnly = false;
    final choice = await showModalBottomSheet<String>(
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
                const Text('Add to story',
                    style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: textMain)),
                const SizedBox(height: 6),
                const Text('Visible for 24 hours',
                    style: TextStyle(color: textDim)),
                const SizedBox(height: 18),
                TextField(
                    controller: captionC,
                    style: const TextStyle(color: textMain),
                    decoration: inputDeco(
                        'Caption (optional)', CupertinoIcons.text_quote)),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                        child: Text('Close friends only 💚',
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w600))),
                    CupertinoSwitch(
                        value: closeOnly,
                        activeTrackColor: const Color(0xFF22C55E),
                        onChanged: (v) => setSheet(() => closeOnly = v)),
                  ],
                ),
                const SizedBox(height: 20),
                Row(children: [
                  Expanded(
                    child: GradientButton(
                        label: '📷 Photo',
                        onTap: () => Navigator.pop(ctx, 'photo')),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GradientButton(
                        label: '🎬 Video',
                        onTap: () => Navigator.pop(ctx, 'video')),
                  ),
                ]),
              ]),
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    try {
      final isVideo = choice == 'video';
      final url =
          isVideo
          ? await pickAndUploadVideo()
          : await pickAndUploadImage(kind: ImageCropKind.story);
      if (url == null) return;
      final now = DateTime.now();
      await db.collection('stories').add({
        'uid': me.uid,
        'name': me.name,
        'username': me.username,
        'photoUrl': me.photoUrl,
        'type': isVideo ? 'video' : 'image',
        'mediaUrl': url,
        'imageUrl': isVideo ? '' : url,
        'caption': captionC.text.trim(),
        'likes': <String>[],
        'closeFriendsOnly': closeOnly,
        'viewers': <String>[],
        'createdAt': Timestamp.fromDate(now),
        'expiresAt': Timestamp.fromDate(now.add(const Duration(hours: 24))),
      });
      if (context.mounted) showToast(context, 'Story posted');
    } catch (e) {
      if (context.mounted) {
        showToast(context, e.toString().replaceFirst('Exception: ', ''),
            error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('stories').snapshots(),
      builder: (context, snap) {
        final now = DateTime.now();
        final active = (snap.data?.docs ?? []).where((d) {
          final exp = d.data()['expiresAt'] as Timestamp?;
          return exp != null && exp.toDate().isAfter(now);
        }).toList();
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db
              .collection('closeFriends')
              .where('friendUid', isEqualTo: me.uid)
              .snapshots(),
          builder: (context, cfSnap) {
            final closePosters = <String>{
              for (final d in cfSnap.data?.docs ?? [])
                d.data()['ownerUid'].toString()
            };
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: db
                  .collection('blockedUsers')
                  .where('blockerUid', isEqualTo: me.uid)
                  .snapshots(),
              builder: (context, bSnap) {
                final blocked = <String>{
                  for (final d in bSnap.data?.docs ?? [])
                    d.data()['blockedUid'].toString()
                };
                final visible = active.where((d) {
                  final data = d.data();
                  final uid = data['uid'].toString();
                  if (blocked.contains(uid)) return false;
                  if (data['closeFriendsOnly'] == true &&
                      uid != me.uid &&
                      !me.isAdmin &&
                      !closePosters.contains(uid)) {
                    return false;
                  }
                  return true;
                }).toList();
                final byUser = <String, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
                for (final d in visible) {
                  byUser.putIfAbsent(d.data()['uid'].toString(), () => []).add(d);
                }
                for (final list in byUser.values) {
                  list.sort((a, b) =>
                      ((a.data()['createdAt'] as Timestamp?)
                                  ?.millisecondsSinceEpoch ??
                              0)
                          .compareTo((b.data()['createdAt'] as Timestamp?)
                                  ?.millisecondsSinceEpoch ??
                              0));
                }
                final uids = byUser.keys.toList()
                  ..sort((a, b) {
                    if (a == me.uid) return -1;
                    if (b == me.uid) return 1;
                    return 0;
                  });
                return SizedBox(
                  height: 104,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    children: [
                      GestureDetector(
                        onTap: () => _addStory(context),
                        child: Column(children: [
                          Stack(children: [
                            Avatar(user: me, size: 62),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                    color: purple,
                                    shape: BoxShape.circle,
                                    border:
                                        Border.all(color: bg, width: 2.5)),
                                child: const Icon(CupertinoIcons.plus,
                                    color: Colors.white, size: 14),
                              ),
                            ),
                          ]),
                          const SizedBox(height: 6),
                          const Text('Your story',
                              style: TextStyle(
                                  color: textDim, fontSize: 11.5)),
                        ]),
                      ),
                      for (final uid in uids)
                        if (uid != me.uid || byUser[uid]!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 16),
                            child: GestureDetector(
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => StoryViewerPage(
                                        me: me, stories: byUser[uid]!)),
                              ),
                              child: Column(children: [
                                Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: LinearGradient(colors: [
                                      byUser[uid]!.any((d) =>
                                              d.data()['closeFriendsOnly'] ==
                                              true)
                                          ? const Color(0xFF22C55E)
                                          : purple,
                                      const Color(0xFFEC4899),
                                    ]),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.all(2.5),
                                    decoration: const BoxDecoration(
                                        color: bg, shape: BoxShape.circle),
                                    child: CircleAvatar(
                                      radius: 29,
                                      backgroundColor: card2,
                                      backgroundImage: (byUser[uid]!
                                                  .first
                                                  .data()['photoUrl'] ??
                                              '')
                                              .toString()
                                              .isNotEmpty
                                          ? NetworkImage(byUser[uid]!
                                              .first
                                              .data()['photoUrl']
                                              .toString())
                                          : null,
                                      child: (byUser[uid]!
                                                  .first
                                                  .data()['photoUrl'] ??
                                              '')
                                              .toString()
                                              .isEmpty
                                          ? Text(
                                              (byUser[uid]!
                                                          .first
                                                          .data()['name'] ??
                                                      '?')
                                                  .toString()
                                                  .substring(0, 1)
                                                  .toUpperCase(),
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 20))
                                          : null,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                SizedBox(
                                  width: 68,
                                  child: Text(
                                    uid == me.uid
                                        ? 'Your story'
                                        : (byUser[uid]!.first.data()['name'] ??
                                                '')
                                            .toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        color: textMain, fontSize: 11.5),
                                  ),
                                ),
                              ]),
                            ),
                          ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Group chat
// ---------------------------------------------------------------------------

class CreateGroupPage extends StatefulWidget {
  final AppUser me;
  const CreateGroupPage({super.key, required this.me});
  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  final nameC = TextEditingController();
  final selected = <String>{};
  bool busy = false;

  Future<void> _create() async {
    if (nameC.text.trim().isEmpty) {
      showToast(context, 'Enter a group name', error: true);
      return;
    }
    if (selected.isEmpty) {
      showToast(context, 'Select at least one friend', error: true);
      return;
    }
    setState(() => busy = true);
    try {
      final ref = await db.collection('groups').add({
        'name': nameC.text.trim(),
        'photoUrl': '',
        'members': [widget.me.uid, ...selected],
        'admins': [widget.me.uid],
        'createdBy': widget.me.uid,
        'lastMessage': 'Group created',
        'lastTime': FieldValue.serverTimestamp(),
        'unread': <String, int>{},
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
            builder: (_) => GroupChatPage(me: widget.me, groupId: ref.id)),
      );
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
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('New group',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
          child: TextField(
            controller: nameC,
            style: const TextStyle(color: textMain),
            decoration: inputDeco('Group name', CupertinoIcons.person_3_fill),
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db.collection('users').snapshots(),
            builder: (context, usersSnap) {
              final byId = <String, AppUser>{
                for (final d in usersSnap.data?.docs ?? [])
                  d.id: AppUser.fromDoc(d)
              };
              return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: db
                    .collection('friendships')
                    .where('users', arrayContains: widget.me.uid)
                    .snapshots(),
                builder: (context, snap) {
                  final ids = <String>[
                    for (final d in snap.data?.docs ?? [])
                      ...(List<String>.from(d.data()['users'] ?? const [])
                          .where((x) => x != widget.me.uid)),
                  ];
                  if (ids.isEmpty) {
                    return const EmptyState(
                        icon: CupertinoIcons.person_2,
                        title: 'No friends yet',
                        subtitle:
                            'Add friends first, then create a group with them.');
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: ids.length,
                    itemBuilder: (context, i) {
                      final u = byId[ids[i]];
                      if (u == null) return const SizedBox.shrink();
                      final sel = selected.contains(u.uid);
                      return ListTile(
                        leading: Avatar(user: u, size: 50),
                        title: NameWithBadge(user: u, fontSize: 16),
                        subtitle: Text('@${u.username}',
                            style: const TextStyle(color: textDim)),
                        trailing: Icon(
                            sel
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.circle,
                            color: sel ? purple : textDim),
                        onTap: () => setState(() =>
                            sel ? selected.remove(u.uid) : selected.add(u.uid)),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
            child: GradientButton(
                label: busy
                    ? 'Creating...'
                    : 'Create group (${selected.length} selected)',
                loading: busy,
                onTap: _create),
          ),
        ),
      ]),
    );
  }
}

class GroupChatPage extends StatefulWidget {
  final AppUser me;
  final String groupId;
  const GroupChatPage({super.key, required this.me, required this.groupId});
  @override
  State<GroupChatPage> createState() => _GroupChatPageState();
}

class _GroupChatPageState extends State<GroupChatPage> {
  final textC = TextEditingController();
  bool uploadingImage = false;
  Map<String, dynamic>? replyData;
  String? replyId;

  DocumentReference<Map<String, dynamic>> get groupRef =>
      db.collection('groups').doc(widget.groupId);

  @override
  void dispose() {
    textC.dispose();
    super.dispose();
  }

  Future<void> _send({String? imageUrl, String? audioUrl, int durationSec = 0}) async {
    final text = textC.text.trim();
    if (text.isEmpty && imageUrl == null && audioUrl == null) return;
    textC.clear();
    final reply = replyData;
    final rid = replyId;
    setState(() {
      replyData = null;
      replyId = null;
    });
    final type = audioUrl != null
        ? 'voice'
        : imageUrl != null
            ? 'image'
            : 'text';
    await groupRef.collection('groupMessages').add({
      'senderId': widget.me.uid,
      'senderName': widget.me.name,
      'senderPhoto': widget.me.photoUrl,
      'senderBadge': widget.me.badge,
      'senderUsername': widget.me.username,
      'text': text,
      'type': type,
      'imageUrl': imageUrl ?? '',
      'audioUrl': audioUrl ?? '',
      'durationSec': durationSec,
      if (reply != null)
        'replyTo': {
          'id': rid ?? '',
          'text': (reply['text'] ?? '').toString().isNotEmpty
              ? reply['text'].toString()
              : reply['type'] == 'image'
                  ? '📷 Photo'
                  : '🎤 Voice message',
          'senderName': (reply['senderName'] ?? '').toString(),
        },
      'seenBy': [widget.me.uid],
      'createdAt': FieldValue.serverTimestamp(),
    });
    final preview = type == 'image'
        ? '📷 Photo'
        : type == 'voice'
            ? '🎤 Voice message'
            : text;
    final g = await groupRef.get();
    final members = List<String>.from(g.data()?['members'] ?? const []);
    final gname = (g.data()?['name'] ?? 'Group').toString();
    await groupRef.update({
      'lastMessage': '${widget.me.name}: $preview',
      'lastTime': FieldValue.serverTimestamp(),
      for (final m in members)
        if (m != widget.me.uid) 'unread.$m': FieldValue.increment(1),
      'unread.${widget.me.uid}': 0,
    });
    for (final m in members) {
      if (m != widget.me.uid) {
        pushNotify(m, '$gname • ${widget.me.name}', preview,
            data: {'type': 'group', 'groupId': widget.groupId});
      }
    }
  }

  Future<void> _imageTap() async {
    if (uploadingImage) return;
    setState(() => uploadingImage = true);
    try {
      final url = await pickAndUploadImage(kind: ImageCropKind.chat);
      if (url != null && mounted) await _send(imageUrl: url);
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString().replaceFirst('Exception: ', ''),
            error: true);
      }
    } finally {
      if (mounted) setState(() => uploadingImage = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: groupRef.snapshots(),
      builder: (context, gsnap) {
        final g = gsnap.data?.data() ?? <String, dynamic>{};
        final members = List<String>.from(g['members'] ?? const []);
        return Scaffold(
          appBar: AppBar(
            backgroundColor: card,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(CupertinoIcons.back, color: textMain),
              onPressed: () => Navigator.pop(context),
            ),
            titleSpacing: 0,
            title: GestureDetector(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => GroupInfoPage(
                        me: widget.me, groupId: widget.groupId)),
              ),
              child: Row(children: [
                GroupAvatar(
                  name: (g['name'] ?? 'Group').toString(),
                  photoUrl: (g['photoUrl'] ?? '').toString(),
                  size: 40,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((g['name'] ?? 'Group').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: textMain,
                                fontSize: 16,
                                fontWeight: FontWeight.w700)),
                        Text('${members.length} members',
                            style: const TextStyle(
                                color: textDim, fontSize: 12)),
                      ]),
                ),
              ]),
            ),
            actions: [
              IconButton(
                icon: const Icon(CupertinoIcons.info_circle, color: textMain),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => GroupInfoPage(
                          me: widget.me, groupId: widget.groupId)),
                ),
              ),
            ],
          ),
          body: Column(children: [
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: groupRef
                    .collection('groupMessages')
                    .orderBy('createdAt', descending: true)
                    .limit(200)
                    .snapshots(),
                builder: (context, snap) {
                  if (!snap.hasData) {
                    return const Center(
                        child: CircularProgressIndicator(color: purple));
                  }
                  final docs = snap.data!.docs.where((d) {
                    final del =
                        List<String>.from(d.data()['deletedFor'] ?? const []);
                    return !del.contains(widget.me.uid);
                  }).toList();
                  if (docs.isEmpty) {
                    return const EmptyState(
                        icon: CupertinoIcons.chat_bubble_2,
                        title: 'No messages yet',
                        subtitle: 'Send the first message to the group.');
                  }
                  return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: db.collection('users').snapshots(),
                    builder: (context, usersSnap) {
                      final byId = <String, AppUser>{
                        for (final u in usersSnap.data?.docs ?? [])
                          u.id: AppUser.fromDoc(u)
                      };
                      return ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                        itemCount: docs.length,
                        itemBuilder: (context, i) {
                          final d = docs[i].data();
                          final senderId = (d['senderId'] ?? '').toString();
                          final mine = senderId == widget.me.uid;
                          final sender = byId[senderId];
                          final bubble = MessageBubble(
                            me: widget.me,
                            data: d,
                            docRef: docs[i].reference,
                            senderName: mine
                                ? null
                                : (sender?.name ??
                                    (d['senderName'] ?? '').toString()),
                            senderBadge: sender?.badge ??
                                (d['senderBadge'] ?? 'none').toString(),
                            onReply: (data, id) => setState(() {
                              replyData = data;
                              replyId = id;
                            }),
                          );
                          if (mine) return bubble;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              GestureDetector(
                                onTap: sender == null
                                    ? null
                                    : () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (_) => UserProfilePage(
                                                  me: widget.me,
                                                  other: sender)),
                                        ),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.only(right: 8, bottom: 8),
                                  child: sender != null
                                      ? Avatar(user: sender, size: 34)
                                      : CircleAvatar(
                                          radius: 17,
                                          backgroundColor: card2,
                                          backgroundImage:
                                              (d['senderPhoto'] ?? '')
                                                      .toString()
                                                      .isNotEmpty
                                                  ? NetworkImage(
                                                      d['senderPhoto']
                                                          .toString())
                                                  : null,
                                          child: (d['senderPhoto'] ?? '')
                                                  .toString()
                                                  .isEmpty
                                              ? const Icon(
                                                  CupertinoIcons.person,
                                                  color: Colors.white,
                                                  size: 16)
                                              : null,
                                        ),
                                ),
                              ),
                              Expanded(child: bubble),
                            ],
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ),
            if (replyData != null)
              Container(
                margin: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                decoration: BoxDecoration(
                    color: card, borderRadius: BorderRadius.circular(16)),
                child: Row(children: [
                  const Icon(CupertinoIcons.reply, color: purple, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              'Replying to ${(replyData!['senderName'] ?? '').toString()}',
                              style: const TextStyle(
                                  color: purple,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700)),
                          Text(
                              (replyData!['text'] ?? '').toString().isNotEmpty
                                  ? replyData!['text'].toString()
                                  : 'Attachment',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: textDim)),
                        ]),
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.xmark,
                        color: textDim, size: 18),
                    onPressed: () => setState(() {
                      replyData = null;
                      replyId = null;
                    }),
                  ),
                ]),
              ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 12, 10),
                child: Row(children: [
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
                  VoiceRecordButton(
                      onSend: (url, secs) =>
                          _send(audioUrl: url, durationSec: secs)),
                  Expanded(
                    child: TextField(
                      controller: textC,
                      style: const TextStyle(color: textMain),
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: 'Type a message...',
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
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}

class GroupInfoPage extends StatelessWidget {
  final AppUser me;
  final String groupId;
  const GroupInfoPage({super.key, required this.me, required this.groupId});

  DocumentReference<Map<String, dynamic>> get groupRef =>
      db.collection('groups').doc(groupId);

  Future<void> _rename(BuildContext context, String current) async {
    final c = TextEditingController(text: current);
    final ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (_) => CupertinoAlertDialog(
        title: const Text('Rename group'),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(controller: c, placeholder: 'Group name'),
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
    if (ok == true && c.text.trim().isNotEmpty) {
      await groupRef.update({'name': c.text.trim()});
    }
  }

  Future<void> _changePhoto(BuildContext context) async {
    try {
      final url = await pickAndUploadImage(kind: ImageCropKind.group);
      if (url == null) return;
      await groupRef.update({'photoUrl': url});
      if (context.mounted) showToast(context, 'Group photo updated');
    } catch (e) {
      if (context.mounted) {
        showToast(context, e.toString().replaceFirst('Exception: ', ''),
            error: true);
      }
    }
  }

  Future<void> _addMember(
      BuildContext context, List<String> members) async {
    final usersSnap = await db.collection('users').get();
    final friendsSnap = await db
        .collection('friendships')
        .where('users', arrayContains: me.uid)
        .get();
    final friendIds = <String>{
      for (final d in friendsSnap.docs)
        ...(List<String>.from(d.data()['users'] ?? const [])
            .where((x) => x != me.uid)),
    }.difference(members.toSet());
    final candidates = usersSnap.docs
        .map(AppUser.fromDoc)
        .where((u) => friendIds.contains(u.uid))
        .toList();
    if (!context.mounted) return;
    if (candidates.isEmpty) {
      showToast(context, 'No friends left to add');
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text('Add member',
                style: TextStyle(
                    color: textMain,
                    fontSize: 19,
                    fontWeight: FontWeight.w800)),
          ),
          for (final u in candidates)
            ListTile(
              leading: Avatar(user: u, size: 48),
              title: NameWithBadge(user: u, fontSize: 16),
              subtitle: Text('@${u.username}',
                  style: const TextStyle(color: textDim)),
              trailing: const Icon(CupertinoIcons.plus_circle_fill,
                  color: purple),
              onTap: () async {
                await groupRef.update({
                  'members': FieldValue.arrayUnion([u.uid])
                });
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) {
                  showToast(context, '${u.name} added to the group');
                }
              },
            ),
          const SizedBox(height: 14),
        ]),
      ),
    );
  }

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
        title: const Text('Group info',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: groupRef.snapshots(),
        builder: (context, gsnap) {
          final g = gsnap.data?.data() ?? <String, dynamic>{};
          final members = List<String>.from(g['members'] ?? const []);
          final admins = List<String>.from(g['admins'] ?? const []);
          final iAmAdmin = admins.contains(me.uid) || me.isAdmin;
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db.collection('users').snapshots(),
            builder: (context, usersSnap) {
              final byId = <String, AppUser>{
                for (final d in usersSnap.data?.docs ?? [])
                  d.id: AppUser.fromDoc(d)
              };
              return ListView(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 28),
                children: [
                  Center(
                    child: GestureDetector(
                      onTap: iAmAdmin ? () => _changePhoto(context) : null,
                      child: Stack(children: [
                        GroupAvatar(
                          name: (g['name'] ?? 'Group').toString(),
                          photoUrl: (g['photoUrl'] ?? '').toString(),
                          size: 92,
                        ),
                        if (iAmAdmin)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                  color: purple,
                                  shape: BoxShape.circle,
                                  border:
                                      Border.all(color: bg, width: 2.5)),
                              child: const Icon(CupertinoIcons.camera_fill,
                                  color: Colors.white, size: 15),
                            ),
                          ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Center(
                    child: Text((g['name'] ?? 'Group').toString(),
                        style: const TextStyle(
                            color: textMain,
                            fontSize: 23,
                            fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 4),
                  Center(
                      child: Text('${members.length} members',
                          style: const TextStyle(color: textDim))),
                  const SizedBox(height: 22),
                  if (iAmAdmin) ...[
                    GradientButton(
                        label: 'Add member',
                        onTap: () => _addMember(context, members)),
                    const SizedBox(height: 10),
                    GestureDetector(
                      onTap: () => _changePhoto(context),
                      child: Container(
                        height: 52,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: card,
                            borderRadius: BorderRadius.circular(18)),
                        child: const Text('Change group photo',
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    GestureDetector(
                      onTap: () =>
                          _rename(context, (g['name'] ?? '').toString()),
                      child: Container(
                        height: 52,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: card,
                            borderRadius: BorderRadius.circular(18)),
                        child: const Text('Rename group',
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  const Text('Members',
                      style: TextStyle(
                          color: textMain,
                          fontSize: 18,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  for (final id in members)
                    if (byId[id] != null)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Avatar(user: byId[id]!, size: 48),
                        title: NameWithBadge(user: byId[id]!, fontSize: 16),
                        subtitle: Text(
                            '@${byId[id]!.username}${admins.contains(id) ? ' • Admin' : ''}',
                            style: const TextStyle(color: textDim)),
                        trailing: iAmAdmin && id != me.uid
                            ? IconButton(
                                icon: const Icon(
                                    CupertinoIcons.minus_circle_fill,
                                    color: Color(0xFFFF6B6B)),
                                onPressed: () async {
                                  final ok = await confirmDialog(
                                      context,
                                      'Remove member?',
                                      'Remove ${byId[id]!.name} from this group?',
                                      action: 'Remove',
                                      destructive: true);
                                  if (ok) {
                                    await groupRef.update({
                                      'members': FieldValue.arrayRemove([id]),
                                      'admins': FieldValue.arrayRemove([id]),
                                    });
                                  }
                                },
                              )
                            : null,
                        onTap: id == me.uid
                            ? null
                            : () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => UserProfilePage(
                                          me: me, other: byId[id]!)),
                                ),
                      ),
                  const SizedBox(height: 22),
                  GestureDetector(
                    onTap: () async {
                      final ok = await confirmDialog(context, 'Leave group?',
                          'You will no longer receive messages from this group.',
                          action: 'Leave', destructive: true);
                      if (ok) {
                        await groupRef.update({
                          'members': FieldValue.arrayRemove([me.uid]),
                          'admins': FieldValue.arrayRemove([me.uid]),
                        });
                        if (context.mounted) {
                          Navigator.popUntil(context, (r) => r.isFirst);
                        }
                      }
                    },
                    child: Container(
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                          color: card,
                          borderRadius: BorderRadius.circular(18)),
                      child: const Text('Leave group',
                          style: TextStyle(
                              color: Color(0xFFFF6B6B),
                              fontWeight: FontWeight.w700,
                              fontSize: 16)),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
