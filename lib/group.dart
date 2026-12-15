part of 'main.dart';

// ---------------------------------------------------------------------------

class CreateGroupPage extends StatefulWidget {
  final AppUser me;
  final String? initialSelectedUid;
  const CreateGroupPage(
      {super.key, required this.me, this.initialSelectedUid});
  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  final nameC = TextEditingController();
  final selected = <String>{};
  bool busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialSelectedUid != null) {
      selected.add(widget.initialSelectedUid!);
    }
  }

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
       'members': [widget.me.uid,...selected],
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
            stream: usersStream(),
            builder: (context, usersSnap) {
              final byId = <String, AppUser>{
                for (final d in usersSnap.data?.docs ?? [])
                  d.id: AppUser.fromDoc(d)
              };
              return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: db
                   .collection('friendships')
                   .where('users', arrayContains: widget.me.uid)
                   .limit(100)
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
  final Set<String> _ackMarked = {};

  DocumentReference<Map<String, dynamic>> get groupRef =>
      db.collection('groups').doc(widget.groupId);

  @override
  void dispose() {
    textC.dispose();
    super.dispose();
  }

  Future<void> _send({String? imageUrl, String? audioUrl, int durationSec = 0, String? sticker}) async {
    final text = sticker ?? textC.text.trim();
    if (text.isEmpty && imageUrl == null && audioUrl == null) return;
    // Banned words + slow mode (anti-spam).
    try {
      final g0 = await groupRef.get();
      final slow = (g0.data()?['slowModeSec'] as num?)?.toInt() ?? 0;
      final admins = List<String>.from(g0.data()?['admins'] ?? const []);
      if (slow > 0 && !admins.contains(widget.me.uid) && !widget.me.isAdmin) {
        final last = ((g0.data()?['lastSentAt'] as Map?)?[widget.me.uid]
            as Timestamp?);
        if (last != null) {
          final wait = slow -
              DateTime.now().difference(last.toDate()).inSeconds;
          if (wait > 0) {
            if (mounted) {
              showToast(context, 'Slow mode: wait ${wait}s', error: true);
            }
            return;
          }
        }
      }
    } catch (_) {}
    if (sticker == null && imageUrl == null && audioUrl == null) {
      final bad = await bannedWords();
      final hit =
          bad.where((w) => text.toLowerCase().contains(w)).toList();
      if (hit.isNotEmpty) {
        if (mounted) {
          showToast(context,
             'Message blocked: contains a banned word (${hit.first})',
              error: true);
        }
        return;
      }
    }
    textC.clear();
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
    final msgRef = await groupRef.collection('groupMessages').add({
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
                  ? ' Photo'
                  : ' Voice message',
         'senderName': (reply['senderName'] ?? '').toString(),
        },
     'seenBy': [widget.me.uid],
     'deliveredTo': [widget.me.uid],
     'createdAt': FieldValue.serverTimestamp(),
    });
    final preview = type == 'image'
        ? ' Photo'
        : type == 'voice'
            ? ' Voice message'
            : type == 'sticker'
                ? 'Sticker $text'
                : text;
    final g = await groupRef.get();
    final members = List<String>.from(g.data()?['members'] ?? const []);
    final gname = (g.data()?['name'] ?? 'Group').toString();
    await groupRef.update({
     'lastSentAt.${widget.me.uid}': FieldValue.serverTimestamp(),
     'lastSenderId': widget.me.uid,
     'lastMessageId': msgRef.id,
     'lastDeliveredTo': [widget.me.uid],
     'lastSeenBy': [widget.me.uid],
     'lastMessage': '${widget.me.name}: $preview',
     'lastTime': FieldValue.serverTimestamp(),
      for (final m in members)
        if (m != widget.me.uid) 'unread.$m': FieldValue.increment(1),
     'unread.${widget.me.uid}': 0,
    });
    for (final m in members) {
      if (m != widget.me.uid) {
        pushNotify(m, '$gname • ${widget.me.name}', preview,
            data: {'type': 'group', 'groupId': widget.groupId},
            avatarUrl: widget.me.photoUrl,
            senderUid: widget.me.uid,
            senderName: widget.me.name,
            messageId: msgRef.id);
      }
    }
  }

  Future<void> _createPoll() async {
    final q = await lumiTextDialog(context,
        title: 'Create poll',
        hint: 'Question',
        action: 'Next');
    if (q == null || q.trim().isEmpty || !mounted) return;
    final opts = await lumiTextDialog(context,
        title: 'Poll options',
        hint: 'Option 1, Option 2, Option 3',
        action: 'Create poll');
    if (opts == null || !mounted) return;
    final options = opts
       .split(',')
       .map((e) => e.trim())
       .where((e) => e.isNotEmpty)
       .take(6)
       .toList();
    if (options.length < 2) {
      showToast(context, 'Add at least 2 options separated by commas',
          error: true);
      return;
    }
    await groupRef.collection('groupMessages').add({
     'senderId': widget.me.uid,
     'senderName': widget.me.name,
     'senderPhoto': widget.me.photoUrl,
     'senderBadge': widget.me.badge,
     'text': q.trim(),
     'type': 'poll',
     'pollOptions': options,
     'pollVotes': <String, dynamic>{},
     'imageUrl': '',
     'audioUrl': '',
     'durationSec': 0,
     'seenBy': [widget.me.uid],
     'deliveredTo': [widget.me.uid],
     'createdAt': FieldValue.serverTimestamp(),
    });
    await groupRef.update({
     'lastMessage': '${widget.me.name}:  Poll',
     'lastTime': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _imageTap() async {
    if (uploadingImage) return;
    setState(() => uploadingImage = true);
    try {
      final url = await runWithUploadProgress(
          context,
         'Sending photo',
          (report) => pickAndUploadImage(
              kind: ImageCropKind.chat, onProgress: report));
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
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, color: textMain),
                color: card2,
                onSelected: (v) async {
                  final admins =
                      List<String>.from(g['admins'] ?? const []);
                  final isGroupAdmin =
                      admins.contains(widget.me.uid) || widget.me.isAdmin;
                  if (v == 'poll') {
                    await _createPoll();
                  } else if (v == 'announce') {
                    if (!isGroupAdmin) {
                      showToast(context, 'Only group admins can pin an announcement',
                          error: true);
                      return;
                    }
                    final t = await lumiTextDialog(context,
                        title: 'Group announcement',
                        initial: (g['announcement'] ?? '').toString(),
                        hint: 'Announcement (empty to remove)',
                        action: 'Pin');
                    if (t != null) {
                      await groupRef.set({'announcement': t.trim()},
                          SetOptions(merge: true));
                    }
                  } else if (v == 'slow') {
                    if (!isGroupAdmin) {
                      showToast(context, 'Only group admins can set slow mode',
                          error: true);
                      return;
                    }
                    final picked = await lumiSheet<int>(context,
                        title: 'Slow mode (anti-spam)',
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                          for (final sec in [0, 5, 10, 30, 60])
                            ListTile(
                              leading: Icon(CupertinoIcons.timer,
                                  color: accentColors.$1),
                              title: Text(
                                  sec == 0 ? 'Off' : '1 message / ${sec}s',
                                  style:
                                      const TextStyle(color: textMain)),
                              onTap: () => Navigator.pop(context, sec),
                            ),
                            ]));
                    if (picked != null) {
                      await groupRef.set({'slowModeSec': picked},
                          SetOptions(merge: true));
                      if (context.mounted) {
                        showToast(context,
                            picked == 0 ? 'Slow mode off' : 'Slow mode on ');
                      }
                    }
                  } else if (v == 'delete') {
                    final canDelete = widget.me.isAdmin ||
                        g['createdBy'] == widget.me.uid;
                    if (!canDelete) {
                      showToast(context,
                         'Only the group creator or admin can delete this group',
                          error: true);
                      return;
                    }
                    final ok = await lumiConfirm(
                        context,
                       'Delete group?',
                       'This group and all its messages will be permanently deleted.',
                        action: 'Delete group',
                        destructive: true);
                    if (!ok) return;
                    await deleteGroupWithMessages(widget.groupId);
                    await adminLog(widget.me, 'delete_group',
                        (g['name'] ?? widget.groupId).toString());
                    if (context.mounted) {
                      Navigator.pop(context);
                      showToast(context, 'Group deleted');
                    }
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                      value: 'poll',
                      child: Text('Create poll ',
                          style: TextStyle(color: textMain))),
                  PopupMenuItem(
                      value: 'announce',
                      child: Text('Pin announcement',
                          style: TextStyle(color: textMain))),
                  PopupMenuItem(
                      value: 'slow',
                      child: Text('Slow mode',
                          style: TextStyle(color: textMain))),
                  PopupMenuItem(
                      value: 'delete',
                      child: Text('Delete group',
                          style: TextStyle(color: Color(0xFFFF6B6B)))),
                ],
              ),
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
            if ((g['announcement'] ?? '').toString().isNotEmpty)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: const Color(0xFF2A1B08),
                child: Row(children: [
                  const Icon(CupertinoIcons.speaker_2_fill,
                      color: Color(0xFFFFD166), size: 17),
                  const SizedBox(width: 9),
                  Expanded(
                      child: Text(g['announcement'].toString(),
                          style: const TextStyle(
                              color: textMain,
                              fontSize: 13,
                              fontWeight: FontWeight.w600))),
                ]),
              ),
            if ((g['pinnedText'] ?? '').toString().isNotEmpty)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: const Color(0xFF1C2340),
                child: Row(children: [
                  Icon(CupertinoIcons.pin_fill,
                      color: accentColors.$1, size: 17),
                  const SizedBox(width: 9),
                  Expanded(
                      child: Text('Pinned: ${g['pinnedText']}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: textMain,
                              fontSize: 13,
                              fontWeight: FontWeight.w600))),
                ]),
              ),
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: groupRef
                   .collection('groupMessages')
                   .orderBy('createdAt', descending: true)
                   .limit(50)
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
                    stream: usersStream(),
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
                          final seenByIds =
                              List<String>.from(d['seenBy'] ?? const []);
                          final deliveredIds = List<String>.from(
                              d['deliveredTo'] ?? const []);
                          if (!mine && !_ackMarked.contains(docs[i].id)) {
                            final needSeen = prefBool('readReceipts') &&
                                !seenByIds.contains(widget.me.uid);
                            final needDelivered =
                                !deliveredIds.contains(widget.me.uid);
                            if (needSeen || needDelivered) {
                              _ackMarked.add(docs[i].id);
                              final b = db.batch();
                              b.update(docs[i].reference, {
                                if (needSeen)
                                  'seenBy': FieldValue.arrayUnion(
                                      [widget.me.uid]),
                                if (needDelivered) ...{
                                  'deliveredTo': FieldValue.arrayUnion(
                                      [widget.me.uid]),
                                  'deliveredAt':
                                      FieldValue.serverTimestamp(),
                                },
                              });
                              b.update(groupRef, {
                                'lastSeenBy': FieldValue.arrayUnion(
                                    [widget.me.uid]),
                                'lastDeliveredTo': FieldValue.arrayUnion(
                                    [widget.me.uid]),
                              });
                              b.commit().catchError((_) {});
                            }
                          }
                          final recipients =
                              (List<String>.from(g['members'] ?? const [])
                                      .length -
                                  1)
                                  .clamp(0, 9999);
                          final seenOthers = seenByIds
                              .where((id) => id != widget.me.uid)
                              .length;
                          final deliveredOthers = deliveredIds
                              .where((id) => id != widget.me.uid)
                              .length;
                          final lastOwn = docs.indexWhere(
                              (x) => x.data()['senderId'] == widget.me.uid);
                          final bubble = MessageBubble(
                            me: widget.me,
                            data: d,
                            docRef: docs[i].reference,
                            isLastOwn: i == lastOwn,
                            showSeen: true,
                            seen: recipients > 0 &&
                                seenOthers >= recipients,
                            delivered: recipients > 0 &&
                                (deliveredOthers >= recipients ||
                                    seenOthers >= recipients),
                            seenByUsers: [
                              for (final id in seenByIds)
                                if (id != widget.me.uid && byId[id] != null)
                                  byId[id]!
                            ],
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
                  IconButton(
                    icon: const Icon(CupertinoIcons.smiley_fill,
                        color: purple, size: 26),
                    onPressed: () async {
                      final sticker = await showStickerPicker(context);
                      if (sticker != null) await _send(sticker: sticker);
                    },
                  ),
                  VoiceRecordButton(
                      onSend: (url, secs) =>
                          _send(audioUrl: url, durationSec: secs)),
                  Expanded(
                    child: TextField(
                      controller: textC,
                      textInputAction: prefBool('enterToSend', def: false)
                          ? TextInputAction.send
                          : TextInputAction.newline,
                      onSubmitted: prefBool('enterToSend', def: false)
                          ? (_) => _send()
                          : null,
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
    final t = await lumiTextDialog(context,
        title: 'Rename group',
        initial: current,
        hint: 'Group name',
        action: 'Save');
    if (t != null && t.trim().isNotEmpty) {
      await groupRef.update({'name': t.trim()});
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
    final friendsSnap = await db
       .collection('friendships')
       .where('users', arrayContains: me.uid)
       .limit(100)
       .get();
    final friendIds = <String>{
      for (final d in friendsSnap.docs)
       ...(List<String>.from(d.data()['users'] ?? const [])
           .where((x) => x != me.uid)),
    }.difference(members.toSet());
    final candidates = (await Future.wait(friendIds.map(cachedUser)))
       .whereType<AppUser>()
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
            stream: usersStream(),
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
                  if (iAmAdmin)...[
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
