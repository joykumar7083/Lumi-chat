part of 'main.dart';

class HomePage extends StatefulWidget {
  final AppUser me;
  const HomePage({super.key, required this.me});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;
  int _adminBadgeTick = 0;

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
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: lumiBorder),
            boxShadow: [
              BoxShadow(
                  color: purple.withValues(alpha: lumiDark ? 0.25 : 0.16),
                  blurRadius: 24,
                  offset: const Offset(0, 10)),
            ],
          ),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() {
                      tab = i;
                      _adminBadgeTick++;
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                        color: tab == i ? card2 : Colors.transparent,
                        borderRadius: BorderRadius.circular(99),
                      ),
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
                                  stream: conversationsStream(me.uid),
                                  builder: (context, cs) {
                                    var total = 0;
                                    for (final d in cs.data?.docs ?? []) {
                                      final st = (d.data()['requestStatus'] ??
                                              'accepted')
                                          .toString();
                                      if (st == 'declined') continue;
                                      if (st == 'pending' &&
                                          d.data()['requestedBy'] != me.uid) {
                                        total += 1;
                                      }
                                      total += (((d.data()['unread']
                                                  as Map?)?[me.uid] ??
                                              0) as num)
                                          .toInt();
                                    }
                                    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                                      stream: groupsStream(me.uid),
                                      builder: (context, gs) {
                                        var gt = total;
                                        for (final d in gs.data?.docs ?? []) {
                                          gt += (((d.data()['unread']
                                                      as Map?)?[me.uid] ??
                                                  0) as num)
                                              .toInt();
                                        }
                                        return ValueListenableBuilder<
                                            Map<String, dynamic>>(
                                          valueListenable: appPrefs,
                                          builder: (context, _, __) =>
                                              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                                            stream: channelsStream(),
                                            builder: (context, chs) {
                                              var ct = gt;
                                              for (final d
                                                  in chs.data?.docs ?? []) {
                                                if (channelHasUnread(
                                                    d.id, d.data(), me.uid)) {
                                                  ct += 1;
                                                }
                                              }
                                              return CountDot(count: ct);
                                            },
                                          ),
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
                                  stream: friendRequestsStream(me.uid),
                                  builder: (context, rs) =>
                                      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                                    stream: followRequestsStream(me.uid),
                                    builder: (context, fs) => CountDot(
                                        count: (rs.data?.docs.length ?? 0) +
                                            (fs.data?.docs.length ?? 0)),
                                  ),
                                ),
                              ),
                            if (i == 4)
                              Positioned(
                                right: -14,
                                top: -7,
                                child: SettingsCountDot(uid: me.uid),
                              ),
                            if (i == 5 && me.isAdmin)
                              Positioned(
                                right: -14,
                                top: -7,
                                child: _AdminCountDot(tick: _adminBadgeTick),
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
              shaderCallback: (r) =>
                  LinearGradient(colors: [textMain, purple]).createShader(r),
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
  final Set<String> _deliveredAcked = {};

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
            stream: groupsStream(me.uid),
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
                      tileColor: card,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide(color: lumiBorder)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      leading: GroupAvatar(
                        name: (d['name'] ?? 'Group').toString(),
                        photoUrl: (d['photoUrl'] ?? '').toString(),
                        size: 54,
                      ),
                      title: Text((d['name'] ?? 'Group').toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: textMain,
                              fontSize: 17,
                              fontWeight: FontWeight.w700)),
                      subtitle: Row(children: [
                        if (d['lastSenderId'] == me.uid) ...[
                          TickIcon(
                            delivered: List<String>.from(
                                        d['lastDeliveredTo'] ?? const [])
                                    .where((id) => id != me.uid)
                                    .length >=
                                ((List<String>.from(
                                                d['members'] ?? const [])
                                            .length -
                                        1)
                                    .clamp(1, 9999)),
                            blue: List<String>.from(
                                        d['lastSeenBy'] ?? const [])
                                    .where((id) => id != me.uid)
                                    .length >=
                                ((List<String>.from(
                                                d['members'] ?? const [])
                                            .length -
                                        1)
                                    .clamp(1, 9999)),
                            size: 14,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text((d['lastMessage'] ?? '').toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: textDim,
                                  fontWeight: unread > 0
                                      ? FontWeight.w700
                                      : FontWeight.w400)),
                        ),
                      ]),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(timeLabel(d['lastTime'] as Timestamp?),
                              style: TextStyle(
                                  color: textDim, fontSize: 12)),
                          const SizedBox(height: 5),
                          CountDot(count: unread.toInt()),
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
              stream: conversationsStream(me.uid),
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
                // App open = phone received last message: delivered ack
                // (covers muted chats with no push). Batched, guarded.
                final ackBatch = db.batch();
                var ackN = 0;
                for (final doc in docs) {
                  final dd = doc.data();
                  final mid = (dd['lastMessageId'] ?? '').toString();
                  if (mid.isEmpty ||
                      dd['lastSenderId'] == me.uid ||
                      _deliveredAcked.contains(mid) ||
                      List<String>.from(dd['lastDeliveredTo'] ?? const [])
                          .contains(me.uid)) {
                    continue;
                  }
                  _deliveredAcked.add(mid);
                  ackBatch.update(
                      doc.reference.collection('messages').doc(mid), {
                    'deliveredTo': FieldValue.arrayUnion([me.uid]),
                    'deliveredAt': FieldValue.serverTimestamp(),
                  });
                  ackBatch.update(doc.reference, {
                    'lastDeliveredTo': FieldValue.arrayUnion([me.uid]),
                  });
                  ackN++;
                }
                if (ackN > 0) ackBatch.commit().catchError((_) {});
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
                    return FutureBuilder<AppUser?>(
                      future: cachedUser(otherUid),
                      builder: (context, usnap) {
                        final other = usnap.data;
                        if (other == null) {
                          return const SizedBox(height: 72);
                        }
                        return ListTile(
                          tileColor: card,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                              side: BorderSide(color: lumiBorder)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          leading: Avatar(user: other, size: 54),
                          title: Row(children: [
                            Flexible(
                              child: NameWithBadge(
                                  user: other, fontSize: 16.5, compact: true),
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
                              Icon(CupertinoIcons.bell_slash_fill,
                                  color: textDim, size: 14),
                            ],
                            if (isLocked)...[
                              const SizedBox(width: 5),
                              const Icon(CupertinoIcons.lock_fill,
                                  color: Color(0xFFF5C542), size: 14),
                            ],
                          ]),
                          subtitle:
                              ValueListenableBuilder<Set<String>>(
                            valueListenable: blockedEitherUids,
                            builder: (context, blocked, _) {
                              final showTyping = theyTyping &&
                                  !blocked.contains(otherUid);
                              return Row(children: [
                                if (d['lastSenderId'] == me.uid) ...[
                                  TickIcon(
                                    delivered: List<String>.from(
                                            d['lastDeliveredTo'] ??
                                                const [])
                                        .contains(otherUid),
                                    blue: List<String>.from(
                                            d['lastSeenBy'] ?? const [])
                                        .contains(otherUid),
                                    size: 14,
                                  ),
                                  const SizedBox(width: 5),
                                ],
                                Expanded(
                                  child: Text(
                                  isLocked &&
                                          !unlockedChats
                                              .contains(docs[i].id)
                                      ? 'Locked chat'
                                      : !prefBool('messagePreview')
                                          ? 'Tap to open chat'
                                          : showTyping
                                              ? 'Typing...'
                                              : (d['lastMessage'] ?? '')
                                                  .toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color:
                                          showTyping ? purple : textDim,
                                      fontWeight:
                                          unread > 0 || showTyping
                                              ? FontWeight.w700
                                              : FontWeight.w400)),
                                ),
                              ]);
                            },
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(timeLabel(d['lastTime'] as Timestamp?),
                                  style: TextStyle(
                                      color: textDim, fontSize: 12)),
                              const SizedBox(height: 5),
                              CountDot(count: unread.toInt()),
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
                                            style: TextStyle(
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
                                            style: TextStyle(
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
                                            style: TextStyle(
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


/// Admin tab badge: pending reports + verified requests + appeals via
/// server-side count() -- no listeners, no full-collection reads.
/// Refreshed whenever the user taps a tab (tick changes).
class _AdminCountDot extends StatefulWidget {
  final int tick;
  const _AdminCountDot({required this.tick});
  @override
  State<_AdminCountDot> createState() => _AdminCountDotState();
}

class _AdminCountDotState extends State<_AdminCountDot> {
  late Future<int> _future;

  Future<int> _load() async {
    final counts = await Future.wait([
      countOf(db.collection('reports').where('status', isEqualTo: 'pending')),
      countOf(db
          .collection('verifiedRequests')
          .where('status', isEqualTo: 'pending')),
      countOf(db.collection('appeals').where('status', isEqualTo: 'pending')),
    ]);
    return counts.fold<int>(0, (a, b) => a + b);
  }

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(_AdminCountDot old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick) _future = _load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<int>(
        future: _future,
        builder: (context, snap) => CountDot(count: snap.data ?? 0),
      );
}
