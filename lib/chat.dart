part of 'main.dart';

// ---------------------------------------------------------------------------
// Search
// ---------------------------------------------------------------------------

class SearchPage extends StatefulWidget {
  final AppUser me;
  const SearchPage({super.key, required this.me});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  String query = '';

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
              onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
              style: const TextStyle(color: textMain),
              decoration: inputDeco('Search by name or username',
                  CupertinoIcons.search),
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: usersStream(),
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(color: purple));
                }
                var users = snap.data!.docs
                   .map(AppUser.fromDoc)
                   .where((u) => u.uid != me.uid && !u.banned && !hiddenFromMe(u.uid))
                   .toList();
                if (query.isNotEmpty) {
                  users = users
                     .where((u) =>
                          u.name.toLowerCase().contains(query) ||
                          u.username.toLowerCase().contains(query))
                     .toList();
                }
                users.sort((a, b) => a.name.compareTo(b.name));
                if (users.length > 30) users = users.sublist(0, 30);
                if (users.isEmpty) {
                  return const EmptyState(
                    icon: CupertinoIcons.search,
                    title: 'No users found',
                    subtitle: 'Try a different name or username.',
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: users.length,
                  itemBuilder: (context, i) {
                    final u = users[i];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      leading: Avatar(user: u, size: 52),
                      title: NameWithBadge(user: u, fontSize: 16.5),
                      subtitle: Text('@${u.username}',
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
  bool uploadingImage = false;
  Map<String, dynamic>? replyData;
  String? replyId;
  Timer? _typingTimer;
  bool _typing = false;
  bool _convReady = false;
  bool _vanish = false;
  bool _hasText = false;
  final Set<String> _seenMarked = {};

  DocumentReference<Map<String, dynamic>> get convRef => db
     .collection('conversations')
     .doc(convIdFor(widget.me.uid, widget.other.uid));

  @override
  void initState() {
    super.initState();
    textC.text = prefString(
       'draft_${convIdFor(widget.me.uid, widget.other.uid)}');
    _hasText = textC.text.trim().isNotEmpty;
    _ensureConversation();
  }

  // The Firestore rules read participants from the conversation document,
  // so it must exist before listening to or adding messages. Without this,
  // a brand-new chat is permission-denied and the spinner never stops.
  Future<void> _ensureConversation() async {
    try {
      final existing = await convRef.get();
      // Admin chats and friend chats are always accepted (legacy docs
      // stuck on pending blocked messaging the admin / old accounts).
      var friendOk = widget.me.isAdmin || widget.other.isAdmin;
      try {
        final friend = await db
           .collection('friendships')
           .doc(convIdFor(widget.me.uid, widget.other.uid))
           .get();
        if (friend.exists) friendOk = true;
      } catch (_) {}
      if (!existing.exists) {
        var status = friendOk ? 'accepted' : 'pending';
        await convRef.set({
         'participants': sortedPair(widget.me.uid, widget.other.uid),
         'requestStatus': status,
          if (status == 'pending') 'requestedBy': widget.me.uid,
        }, SetOptions(merge: true));
      } else {
        await convRef.set({
         'participants': sortedPair(widget.me.uid, widget.other.uid),
          if (friendOk) 'requestStatus': 'accepted',
        }, SetOptions(merge: true));
      }
    } catch (_) {}
    if (mounted) setState(() => _convReady = true);
    _markRead();
  }

  Future<void> _cleanupVanish() async {
    try {
      final snap = await convRef
          .collection('messages')
          .where('vanish', isEqualTo: true)
          .limit(50)
          .get();
      for (final d in snap.docs) {
        final data = d.data();
        if (data['vanish'] != true) continue;
        final seenBy = List<String>.from(data['seenBy'] ?? const []);
        // Delete vanish messages the other side has seen (mine) or
        // that I have seen (theirs) once this chat is left.
        if (seenBy.contains(widget.other.uid) ||
            seenBy.contains(widget.me.uid)) {
          await d.reference.delete();
        }
      }
    } catch (_) {}
  }

  void dispose() {
    _cleanupVanish();
    _typingTimer?.cancel();
    if (_typing) _setTyping(false);
    textC.dispose();
    super.dispose();
  }

  Future<void> _markRead() async {
    try {
      await convRef.update({'unread.${widget.me.uid}': 0});
    } catch (_) {}
  }

  void _setTyping(bool v) {
    if (v == _typing) return; // throttle: no write without a change
    if (v &&
        (!prefBool('typingPrivacy') ||
            presenceHiddenFromMe(widget.other.uid))) {
      return;
    }
    _typing = v;
    convRef.update({'typing.${widget.me.uid}': v}).catchError((_) {});
  }

  void _onTextChanged(String v) {
    final has = v.trim().isNotEmpty;
    if (has != _hasText && mounted) setState(() => _hasText = has);
    setPref('draft_${convIdFor(widget.me.uid, widget.other.uid)}', v);
    if (v.trim().isNotEmpty && !_typing) _setTyping(true);
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 2), () {
      if (_typing) _setTyping(false);
    });
    if (v.trim().isEmpty && _typing) _setTyping(false);
  }

  Future<void> _send(
      {String? imageUrl,
      String? audioUrl,
      int durationSec = 0,
      String? sticker,
      bool viewOnce = false}) async {
    final text = sticker ?? textC.text.trim();
    if (text.isEmpty && imageUrl == null && audioUrl == null) return;
    if (type0IsText(sticker, imageUrl, audioUrl)) {
      final bad = await bannedWords();
      final lower = text.toLowerCase();
      final hit = bad.where((w) => lower.contains(w)).toList();
      if (hit.isNotEmpty) {
        if (mounted) {
          showToast(context,
             'Message blocked: contains a banned word (${hit.first})',
              error: true);
        }
        return;
      }
    }
    try {
    textC.clear();
    if (mounted) setState(() => _hasText = false);
    setPref('draft_${convIdFor(widget.me.uid, widget.other.uid)}', '');
    _typingTimer?.cancel();
    if (_typing) _setTyping(false);
    final reply = replyData;
    final rid = replyId;
    setState(() {
      replyData = null;
      replyId = null;
    });
    final type = sticker != null
        ? 'sticker'
        : audioUrl != null
            ? 'voice'
            : imageUrl != null
                ? 'image'
                : 'text';
    // Conversation document first: the rules check its participants
    // before allowing a message to be created.
    await convRef.set({
     'participants': sortedPair(widget.me.uid, widget.other.uid),
    }, SetOptions(merge: true));
    final msgRef = await convRef.collection('messages').add({
     'senderId': widget.me.uid,
     'senderName': widget.me.name,
     'text': text,
     'type': type,
     'imageUrl': imageUrl ?? '',
     'audioUrl': audioUrl ?? '',
     'durationSec': durationSec,
     'vanish': _vanish,
     'viewOnce': viewOnce,
     'viewOnceOpenedBy': <String>[],
      if (reply != null)
       'replyTo': {
         'id': rid ?? '',
         'text': (reply['text'] ?? '').toString().isNotEmpty
              ? reply['text'].toString()
              : reply['type'] == 'image'
                  ? 'Photo'
                  : 'Voice message',
         'senderName': (reply['senderName'] ??
                  (reply['senderId'] == widget.me.uid
                      ? widget.me.name
                      : widget.other.name))
             .toString(),
        },
     'seenBy': [widget.me.uid],
     'deliveredTo': [widget.me.uid],
      if (prefDouble('disappearHours') > 0)
       'expireAt': Timestamp.fromDate(DateTime.now()
           .add(Duration(hours: prefDouble('disappearHours').round()))),
     'createdAt': FieldValue.serverTimestamp(),
    });
    final preview = viewOnce
        ? 'View once photo'
        : type == 'image'
            ? 'Photo'
            : type == 'voice'
                ? 'Voice message'
                : type == 'sticker'
                    ? 'Sticker $text'
                    : text;
    await convRef.set({
     'participants': sortedPair(widget.me.uid, widget.other.uid),
     'lastMessage': preview,
     'lastSenderId': widget.me.uid,
     'lastMessageId': msgRef.id,
     'lastDeliveredTo': [widget.me.uid],
     'lastSeenBy': [widget.me.uid],
     'lastTime': FieldValue.serverTimestamp(),
     'unread': {
        widget.other.uid: FieldValue.increment(1),
        widget.me.uid: 0,
      },
    }, SetOptions(merge: true));
    await _updateStreak();
    // Respect per-chat mute: no push if the other user muted this chat.
    var muted = false;
    try {
      final c = await convRef.get();
      muted = List<String>.from(c.data()?['mutedBy'] ?? const [])
         .contains(widget.other.uid);
    } catch (_) {}
    playSentSound();
    if (prefBool('haptics')) HapticFeedback.lightImpact();
    if (!muted) {
      pushNotify(widget.other.uid, widget.me.name, preview,
          data: {'type': 'chat', 'chatUid': widget.me.uid},
          avatarUrl: widget.me.photoUrl,
          senderUid: widget.me.uid,
          senderName: widget.me.name,
          convId: convRef.id,
          messageId: msgRef.id);
    }
    } catch (e) {
      // Never fail silently: restore the typed text and show the reason.
      if (sticker == null && imageUrl == null && audioUrl == null) {
        textC.text = text;
        if (mounted) setState(() => _hasText = text.isNotEmpty);
      }
      if (mounted) {
        showToast(context, 'Message not sent: ${friendlyError(e)}',
            error: true);
      }
    }
  }

  Future<void> _updateStreak() async {
    final today = dateKey(DateTime.now());
    final yesterday =
        dateKey(DateTime.now().subtract(const Duration(days: 1)));
    try {
      await db.runTransaction((tx) async {
        final snap = await tx.get(convRef);
        final d = snap.data() ?? <String, dynamic>{};
        if ((d['streakDate'] ?? '') == today) return;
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

  Future<void> _imageTap({bool viewOnce = false, bool camera = false}) async {
    if (uploadingImage) return;
    setState(() => uploadingImage = true);
    try {
      final url = await runWithUploadProgress(
          context,
         'Sending photo',
          (report) => pickAndUploadImage(
              kind: ImageCropKind.chat,
              source: camera ? ImageSource.camera : ImageSource.gallery,
              onProgress: report));
      if (url != null && mounted) {
        await _send(imageUrl: url, viewOnce: viewOnce);
      }
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString().replaceFirst('Exception: ', ''),
            error: true);
      }
    } finally {
      if (mounted) setState(() => uploadingImage = false);
    }
  }

  Future<void> _setNickname(String current) async {
    final t = await lumiTextDialog(context,
        title: 'Set nickname',
        initial: current,
        hint: 'Nickname (empty to clear)',
        action: 'Save');
    if (t != null) {
      await convRef.set({
       'participants': sortedPair(widget.me.uid, widget.other.uid),
       'nicknames': {widget.me.uid: t.trim()},
      }, SetOptions(merge: true));
      if (mounted) showToast(context, 'Nickname saved');
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    return StreamBuilder<AppUser?>(
      stream: userStream(widget.other.uid),
      builder: (context, usnap) {
        final other = usnap.data ?? widget.other;
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          // Restart once the conversation document exists, in case the
          // first listen was denied because it did not exist yet.
          key: ValueKey(_convReady),
          stream: convRef.snapshots(),
          builder: (context, csnap) {
            final conv = csnap.data?.data() ?? <String, dynamic>{};
            final nickname =
                ((conv['nicknames'] as Map?)?[me.uid] ?? '').toString();
            final theyTyping =
                ((conv['typing'] as Map?)?[other.uid]) == true;
            final themeColor =
                Color((conv['themeColor'] as num?)?.toInt() ?? 0xFF151A2E);
            final pinned = List<String>.from(conv['pinnedBy'] ?? const [])
               .contains(me.uid);
            final mutedChat = List<String>.from(conv['mutedBy'] ?? const [])
               .contains(me.uid);
            final streak = effectiveStreak(conv);
            final vanishOn = conv['vanishMode'] == true;
            if (_vanish != vanishOn) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) setState(() => _vanish = vanishOn);
              });
            }
            final chatLocked =
                List<String>.from(conv['lockedBy'] ?? const [])
                   .contains(me.uid);
            return Scaffold(
              appBar: AppBar(
                backgroundColor: themeColor,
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
                        builder: (_) =>
                            ChatInfoPage(me: me, other: other)),
                  ),
                  child: Row(children: [
                    Avatar(user: other, size: 40),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              // Always the real display name first, with
                              // a small icon-only badge chip beside it;
                              // nickname/badge text never replaces it.
                              Flexible(
                                child: NameWithBadge(
                                    user: other, fontSize: 16, compact: true),
                              ),
                              if (streak > 0)...[
                                const SizedBox(width: 6),
                                const Icon(Icons.local_fire_department,
                                    color: Color(0xFFF97316), size: 14),
                                Text('$streak',
                                    style: const TextStyle(
                                        color: Color(0xFFF97316),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800)),
                              ],
                            ]),
                            ValueListenableBuilder<Set<String>>(
                              valueListenable: blockedEitherUids,
                              builder: (context, blocked, _) {
                                final hidePresence =
                                    blocked.contains(other.uid);
                                final showTyping =
                                    theyTyping && !hidePresence;
                                return Text(
                                    showTyping
                                        ? 'Typing...'
                                        : hidePresence
                                            ? '@${other.username}'
                                            : lastSeenLabel(other),
                                    style: TextStyle(
                                        color:
                                            showTyping ? purple : textDim,
                                        fontSize: 12,
                                        fontWeight: showTyping
                                            ? FontWeight.w700
                                            : FontWeight.w400));
                              },
                            ),
                          ]),
                    ),
                  ]),
                ),
                actions: [
                  IconButton(
                    icon: const Icon(CupertinoIcons.phone_fill,
                        color: purple),
                    tooltip: 'Audio call',
                    onPressed: () => startAudioCall(context, me, other),
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.info_circle,
                        color: textMain),
                    tooltip: 'Chat info',
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              ChatInfoPage(me: me, other: other)),
                    ),
                  ),
                  StreamBuilder<bool>(
                    stream: blockedEitherStream(me.uid, other.uid),
                    builder: (context, bs) {
                      final iBlocked = bs.data ?? false;
                      return PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, color: textMain),
                        color: card2,
                        onSelected: (v) async {
                          if (v == 'info') {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => ChatInfoPage(
                                      me: me, other: other)),
                            );
                          } else if (v == 'profile') {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => UserProfilePage(
                                      me: me, other: other)),
                            );
                          } else if (v == 'nickname') {
                            _setNickname(nickname);
                          } else if (v == 'pin') {
                            await convRef.set({
                             'participants': sortedPair(me.uid, other.uid),
                             'pinnedBy': pinned
                                  ? FieldValue.arrayRemove([me.uid])
                                  : FieldValue.arrayUnion([me.uid]),
                            }, SetOptions(merge: true));
                            if (context.mounted) {
                              showToast(context,
                                  pinned ? 'Chat unpinned' : 'Chat pinned');
                            }
                          } else if (v == 'mute') {
                            await convRef.set({
                             'participants': sortedPair(me.uid, other.uid),
                             'mutedBy': mutedChat
                                  ? FieldValue.arrayRemove([me.uid])
                                  : FieldValue.arrayUnion([me.uid]),
                            }, SetOptions(merge: true));
                            if (context.mounted) {
                              showToast(
                                  context,
                                  mutedChat
                                      ? 'Notifications on'
                                      : 'Notifications muted');
                            }
                          } else if (v == 'theme') {
                            final colors = <int>[
                              0xFF151A2E, 0xFF3B0764, 0xFF500724,
                              0xFF052E16, 0xFF082F49, 0xFF451A03,
                              0xFF111827, 0xFF4A044E,
                            ];
                            final picked = await showModalBottomSheet<int>(
                              context: context,
                              backgroundColor: card,
                              shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.vertical(
                                      top: Radius.circular(28))),
                              builder: (ctx) => Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text('Chat theme',
                                          style: TextStyle(
                                              color: textMain,
                                              fontSize: 19,
                                              fontWeight: FontWeight.w800)),
                                      const SizedBox(height: 18),
                                      Wrap(
                                        spacing: 14,
                                        runSpacing: 14,
                                        children: [
                                          for (final c in colors)
                                            GestureDetector(
                                              onTap: () =>
                                                  Navigator.pop(ctx, c),
                                              child: Container(
                                                width: 52,
                                                height: 52,
                                                decoration: BoxDecoration(
                                                  color: Color(c),
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                      color: purple,
                                                      width: 2),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ]),
                              ),
                            );
                            if (picked != null) {
                              await convRef.set({
                               'participants': sortedPair(me.uid, other.uid),
                               'themeColor': picked,
                              }, SetOptions(merge: true));
                            }
                          } else if (v == 'wallpaper') {
                            await chatWallpaperFlow(context, me,
                                convId: convRef.id);
                          } else if (v == 'mail') {
                            Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => ComposeMailPage(
                                        me: me, toUser: other)));
                          } else if (v == 'vanish') {
                            await convRef.set({
                             'participants': sortedPair(me.uid, other.uid),
                             'vanishMode': !vanishOn,
                            }, SetOptions(merge: true));
                            if (context.mounted) {
                              showToast(
                                  context,
                                  vanishOn
                                      ? 'Vanish mode off'
                                      : 'Vanish mode on');
                            }
                          } else if (v == 'lock') {
                            if (!chatLocked && !await hasChatPin()) {
                              if (!context.mounted) return;
                              final set = await promptSetPin(context, me);
                              if (!set) return;
                            }
                            if (chatLocked) {
                              final ok = await ensureChatUnlocked(
                                  context, me, convRef.id, true);
                              if (!ok) return;
                              unlockedChats.remove(convRef.id);
                            }
                            await convRef.set({
                             'participants': sortedPair(me.uid, other.uid),
                             'lockedBy': chatLocked
                                  ? FieldValue.arrayRemove([me.uid])
                                  : FieldValue.arrayUnion([me.uid]),
                            }, SetOptions(merge: true));
                            if (context.mounted) {
                              showToast(
                                  context,
                                  chatLocked
                                      ? 'Chat lock removed'
                                      : 'Chat locked');
                            }
                          } else if (v == 'search') {
                            Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => GlobalMessageSearchPage(
                                        me: me, convId: convRef.id)));
                          } else if (v == 'export') {
                            final snap = await convRef
                               .collection('messages')
                               .orderBy('createdAt')
                               .limit(500)
                               .get();
                            final buf = StringBuffer(
                               'Lumi Chat export — ${other.name}\n\n');
                            for (final d in snap.docs) {
                              final m = d.data();
                              buf.writeln(
                                 '${m['senderName'] ?? ''}: ${(m['text'] ?? '').toString().isEmpty ? '[${m['type']}]' : m['text']}');
                            }
                            await Clipboard.setData(
                                ClipboardData(text: buf.toString()));
                            if (context.mounted) {
                              showToast(context, 'Chat copied to clipboard');
                            }
                          } else if (v == 'schedule') {
                            await scheduleMessageFlow(context, me,
                                toUid: other.uid, toName: other.name);
                          } else if (v == 'disappear') {
                            final cur = prefDouble('disappearHours');
                            final picked = await lumiSheet<int>(context,
                                title: 'Disappearing messages',
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                  for (final h in [0, 1, 24, 168])
                                    ListTile(
                                      leading: Icon(
                                          cur == h
                                              ? CupertinoIcons
                                                 .checkmark_circle_fill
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
                                          style: const TextStyle(
                                              color: textMain)),
                                      onTap: () =>
                                          Navigator.pop(context, h),
                                    ),
                                    ]));
                            if (picked != null) {
                              await setPref('disappearHours', picked);
                              if (context.mounted) {
                                showToast(
                                    context,
                                    picked == 0
                                        ? 'Disappearing messages off'
                                        : 'New messages will disappear');
                              }
                            }
                          } else if (v == 'report') {
                            await reportContent(context, me,
                                type: 'user',
                                targetId: other.uid,
                                targetUid: other.uid,
                                preview: '@${other.username}');
                          } else if (v == 'block') {
                            if (iBlocked) {
                              await unblockUser(me.uid, other.uid);
                              if (context.mounted) {
                                showToast(context, '${other.name} unblocked');
                              }
                            } else {
                              final ok = await confirmDialog(
                                  context,
                                 'Block ${other.name}?',
                                 'They will not be able to message you.',
                                  action: 'Block',
                                  destructive: true);
                              if (ok) {
                                await blockUser(me.uid, other.uid);
                                if (context.mounted) {
                                  showToast(context, '${other.name} blocked');
                                }
                              }
                            }
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                              value: 'info',
                              child: Text('Chat info',
                                  style: TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'profile',
                              child: Text('View profile',
                                  style: TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'nickname',
                              child: Text('Set nickname',
                                  style: TextStyle(color: textMain))),
                          PopupMenuItem(
                              value: 'pin',
                              child: Text(pinned ? 'Unpin chat' : 'Pin chat',
                                  style:
                                      const TextStyle(color: textMain))),
                          PopupMenuItem(
                              value: 'mute',
                              child: Text(
                                  mutedChat
                                      ? 'Unmute notifications'
                                      : 'Mute notifications',
                                  style:
                                      const TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'theme',
                              child: Text('Chat theme',
                                  style: TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'wallpaper',
                              child: Text('Chat wallpaper (photo)',
                                  style: TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'mail',
                              child: Text('Send mail',
                                  style: TextStyle(color: textMain))),
                          PopupMenuItem(
                              value: 'vanish',
                              child: Text(
                                  vanishOn
                                      ? 'Turn off vanish mode'
                                      : 'Vanish mode',
                                  style:
                                      const TextStyle(color: textMain))),
                          PopupMenuItem(
                              value: 'lock',
                              child: Text(
                                  chatLocked
                                      ? 'Remove chat lock'
                                      : 'Lock chat',
                                  style:
                                      const TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'search',
                              child: Text('Search in chat',
                                  style: TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'export',
                              child: Text('Export chat (copy)',
                                  style: TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'schedule',
                              child: Text('Schedule message',
                                  style: TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'disappear',
                              child: Text('Disappearing messages',
                                  style: TextStyle(color: textMain))),
                          const PopupMenuItem(
                              value: 'report',
                              child: Text('Report user',
                                  style: TextStyle(color: textMain))),
                          PopupMenuItem(
                              value: 'block',
                              child: Text(iBlocked ? 'Unblock' : 'Block',
                                  style: const TextStyle(
                                      color: Color(0xFFFF6B6B)))),
                        ],
                      );
                    },
                  ),
                ],
              ),
              body: Container(
                decoration: chatWallpaperDecoration(conv, me.uid),
                child: Column(children: [
                if ((conv['pinnedText'] ?? '').toString().isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    color: const Color(0xFF1C2340),
                    child: Row(children: [
                      Icon(CupertinoIcons.pin_fill,
                          color: accentColors.$1, size: 17),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                           'Pinned: ${conv['pinnedText']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: textMain,
                                fontSize: 13,
                                fontWeight: FontWeight.w600)),
                      ),
                      GestureDetector(
                        onTap: () => convRef.set(
                            {'pinnedText': ''}, SetOptions(merge: true)),
                        child: const Icon(CupertinoIcons.xmark,
                            color: textDim, size: 17),
                      ),
                    ]),
                  ),
                if (vanishOn)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 9),
                    color: const Color(0xFF2A1030),
                    child: const Row(children: [
                      Icon(CupertinoIcons.timer_fill,
                          color: Color(0xFFEC4899), size: 17),
                      SizedBox(width: 9),
                      Expanded(
                        child: Text(
                           'Vanish mode on — messages disappear after being seen and leaving the chat',
                            style: TextStyle(
                                color: Colors.white70, fontSize: 12.5)),
                      ),
                    ]),
                  ),
                if ((conv['requestStatus'] ?? 'accepted') == 'pending')
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                        color: card,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xFF2A3358))),
                    child: conv['requestedBy'] == me.uid
                        ? Row(children: [
                            const Icon(CupertinoIcons.tray_fill,
                                color: purple, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                  'Request sent. ${other.name} can accept to chat and call with you.',
                                  style: const TextStyle(color: textDim)),
                            ),
                          ])
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                const Icon(CupertinoIcons.tray_fill,
                                    color: purple, size: 20),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                      '${other.name} wants to message you. Accept to chat, voice and call.',
                                      style: const TextStyle(
                                          color: textMain,
                                          fontWeight: FontWeight.w600)),
                                ),
                              ]),
                              const SizedBox(height: 12),
                              Row(children: [
                                Expanded(
                                  child: GradientButton(
                                    label: 'Accept',
                                    onTap: () => convRef.update(
                                        {'requestStatus': 'accepted'}),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: GestureDetector(
                                    onTap: () => convRef.update(
                                        {'requestStatus': 'declined'}),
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
                                const SizedBox(width: 10),
                                GestureDetector(
                                  onTap: () async {
                                    await blockUser(me.uid, other.uid);
                                    await convRef.update(
                                        {'requestStatus': 'declined'});
                                  },
                                  child: Container(
                                    width: 54,
                                    height: 54,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                        color: const Color(0xFF3A1626),
                                        borderRadius:
                                            BorderRadius.circular(18)),
                                    child: const Icon(CupertinoIcons.nosign,
                                        color: Color(0xFFFF6B6B)),
                                  ),
                                ),
                              ]),
                            ],
                          ),
                  ),
                Expanded(
                  child: !_convReady
                      ? const Center(
                          child: CircularProgressIndicator(color: purple))
                      : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: convRef
                       .collection('messages')
                       .orderBy('createdAt', descending: true)
                       .limit(50)
                       .snapshots(),
                    builder: (context, snap) {
                      if (snap.hasError) {
                        return const EmptyState(
                          icon: CupertinoIcons.exclamationmark_triangle,
                          title: 'Could not load messages',
                          subtitle:
                             'Close this chat and open it again. If it keeps happening, check the Firestore rules.',
                        );
                      }
                      if (!snap.hasData) {
                        return const Center(
                            child: CircularProgressIndicator(color: purple));
                      }
                      final docs = snap.data!.docs.where((d) {
                        final del = List<String>.from(
                            d.data()['deletedFor'] ?? const []);
                        return !del.contains(me.uid);
                      }).toList();
                      // Mark incoming delivered+seen in ONE batch
                      // (only messages not yet acked; guarded by id).
                      final ackBatch = db.batch();
                      var ackCount = 0;
                      for (final d in docs) {
                        final data = d.data();
                        if (data['senderId'] != other.uid ||
                            _seenMarked.contains(d.id)) {
                          continue;
                        }
                        final seenBy =
                            List<String>.from(data['seenBy'] ?? const []);
                        final deliveredTo = List<String>.from(
                            data['deliveredTo'] ?? const []);
                        final needSeen = prefBool('readReceipts') &&
                            !seenBy.contains(me.uid);
                        final needDelivered =
                            !deliveredTo.contains(me.uid);
                        if (!needSeen && !needDelivered) continue;
                        _seenMarked.add(d.id);
                        ackBatch.update(d.reference, {
                          if (needSeen)
                            'seenBy': FieldValue.arrayUnion([me.uid]),
                          if (needDelivered) ...{
                            'deliveredTo':
                                FieldValue.arrayUnion([me.uid]),
                            'deliveredAt': FieldValue.serverTimestamp(),
                          },
                        });
                        ackCount++;
                      }
                      if (ackCount > 0) {
                        ackBatch.update(convRef, {
                          'lastSeenBy': FieldValue.arrayUnion([me.uid]),
                          'lastDeliveredTo':
                              FieldValue.arrayUnion([me.uid]),
                        });
                        ackBatch.commit().catchError((_) {});
                      }
                      if (docs.isEmpty) {
                        return const EmptyState(
                          icon: CupertinoIcons.chat_bubble_2,
                          title: 'No messages yet',
                          subtitle: 'Say hello to start the conversation.',
                        );
                      }
                      return ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                        itemCount: docs.length,
                        itemBuilder: (context, i) {
                          final d = docs[i].data();
                          final seen =
                              List<String>.from(d['seenBy'] ?? const [])
                                 .contains(other.uid);
                          final lastOwn = docs.indexWhere(
                              (x) => x.data()['senderId'] == me.uid);
                          return MessageBubble(
                            me: me,
                            data: d,
                            docRef: docs[i].reference,
                            seen: seen,
                            delivered: seen ||
                                List<String>.from(
                                        d['deliveredTo'] ?? const [])
                                    .contains(other.uid),
                            showSeen: true,
                            isLastOwn: i == lastOwn,
                            otherUser: other,
                            onReply: (data, id) => setState(() {
                              replyData = data;
                              replyId = id;
                            }),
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
                      const Icon(CupertinoIcons.reply,
                          color: purple, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                 'Replying to ${(replyData!['senderName'] ?? (replyData!['senderId'] == me.uid ? me.name : other.name)).toString()}',
                                  style: const TextStyle(
                                      color: purple,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700)),
                              Text(
                                  (replyData!['text'] ?? '')
                                         .toString()
                                         .isNotEmpty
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
                BlockedGate(
                  me: me.uid,
                  other: other.uid,
                  builder: (iBlocked, theyBlocked) {
                    if (iBlocked || theyBlocked) {
                      return SafeArea(
                        top: false,
                        child: Container(
                          margin: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                              color: card,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                  color: const Color(0xFF2A3358))),
                          child: Row(children: [
                            const Icon(CupertinoIcons.nosign,
                                color: Color(0xFFFF6B6B), size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                  iBlocked
                                      ? 'You blocked ${other.name}. Unblock to message.'
                                      : 'This account is unavailable.',
                                  style: const TextStyle(color: textDim)),
                            ),
                            if (iBlocked)
                              TextButton(
                                onPressed: () =>
                                    unblockUser(me.uid, other.uid),
                                child: const Text('Unblock',
                                    style: TextStyle(
                                        color: purple,
                                        fontWeight: FontWeight.w700)),
                              ),
                          ]),
                        ),
                      );
                    }
                    return SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                        child: Container(
                          decoration: BoxDecoration(
                            color: card,
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(
                                color: const Color(0xFF2A3358)),
                          ),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              IconButton(
                                icon: const Icon(CupertinoIcons.camera_fill,
                                    color: purple, size: 25),
                                tooltip: 'Camera',
                                onPressed: uploadingImage
                                    ? null
                                    : () => _imageTap(camera: true),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: textC,
                                  onChanged: _onTextChanged,
                                  textInputAction:
                                      prefBool('enterToSend', def: false)
                                          ? TextInputAction.send
                                          : TextInputAction.newline,
                                  onSubmitted:
                                      prefBool('enterToSend', def: false)
                                          ? (_) => _send()
                                          : null,
                                  style: const TextStyle(color: textMain),
                                  minLines: 1,
                                  maxLines: 4,
                                  decoration: const InputDecoration(
                                    hintText: 'Message...',
                                    hintStyle: TextStyle(color: textDim),
                                    border: InputBorder.none,
                                    contentPadding: EdgeInsets.symmetric(
                                        vertical: 12),
                                  ),
                                ),
                              ),
                              if (_hasText)
                                TextButton(
                                  onPressed: () => _send(),
                                  child: const Text('Send',
                                      style: TextStyle(
                                          color: purple,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 15)),
                                )
                              else ...[
                                VoiceRecordButton(
                                    onSend: (url, secs) => _send(
                                        audioUrl: url, durationSec: secs)),
                                GestureDetector(
                                  onTap: uploadingImage
                                      ? null
                                      : () => _imageTap(),
                                  onLongPress: uploadingImage
                                      ? null
                                      : () async {
                                          final ok = await confirmDialog(
                                              context,
                                              'View once photo',
                                              'The photo can be opened only once, then it disappears.',
                                              action: 'Choose photo');
                                          if (ok) _imageTap(viewOnce: true);
                                        },
                                  child: Padding(
                                    padding: const EdgeInsets.all(9),
                                    child: uploadingImage
                                        ? const SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                                color: purple,
                                                strokeWidth: 2.5))
                                        : const Icon(CupertinoIcons.photo,
                                            color: textMain, size: 25),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(CupertinoIcons.smiley,
                                      color: textMain, size: 25),
                                  tooltip: 'Stickers',
                                  onPressed: () async {
                                    final sticker =
                                        await showStickerPicker(context);
                                    if (sticker != null) {
                                      await _send(sticker: sticker);
                                    }
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(CupertinoIcons.heart,
                                      color: textMain, size: 24),
                                  tooltip: 'Like',
                                  onPressed: () => _send(sticker: '\u2764\uFE0F'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                ]),
              ),
            );
          },
        );
      },
    );
  }
}

bool type0IsText(String? sticker, String? imageUrl, String? audioUrl) =>
    sticker == null && imageUrl == null && audioUrl == null;
