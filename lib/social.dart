part of 'main.dart';

// ---------------------------------------------------------------------------
// Instagram-style social layer: notifications, group avatar, story video.
// Notifications live in `notifications/{id}`:
//   {toUid, fromUid, fromName, fromPhoto, type, text, targetId, read,
//    createdAt}
// type: friend_request / friend_accept / follow / story_like / chat / group
// ---------------------------------------------------------------------------

String relativeTime(Timestamp? ts) {
  if (ts == null) return '';
  final diff = DateTime.now().difference(ts.toDate());
  if (diff.inMinutes < 1) return 'now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m';
  if (diff.inHours < 24) return '${diff.inHours}h';
  if (diff.inDays < 7) return '${diff.inDays}d';
  return timeLabel(ts);
}

/// Write an in-app notification doc and send a push for it.
Future<void> createNotification({
  required AppUser from,
  required String toUid,
  required String type,
  required String text,
  String targetId = '',
  String postId = '',
  String commentId = '',
}) async {
  if (toUid.isEmpty || toUid == from.uid) return;
  // Respect receiver notification settings + muted/restricted lists.
  try {
    final ru = await db.collection('users').doc(toUid).get();
    final settings =
        (ru.data()?['settings'] as Map?) ?? const <String, dynamic>{};
    final cat = type.contains('friend') || type.contains('follow')
        ? 'notify_friend'
        : type.contains('story')
            ? 'notify_story'
            : type.contains('call')
                ? 'notify_call'
                : type.contains('chat') || type.contains('message')
                    ? 'notify_chat'
                    : 'notify_social';
    if (settings[cat] == false) return;
    final muted = List<String>.from(settings['mutedUsers'] ?? const []);
    final restricted =
        List<String>.from(settings['restrictedUsers'] ?? const []);
    if (muted.contains(from.uid) || restricted.contains(from.uid)) return;
  } catch (_) {}
  try {
    await db.collection('notifications').add({
     'toUid': toUid,
     'fromUid': from.uid,
     'fromName': from.name,
     'fromPhoto': from.photoUrl,
     'type': type,
     'text': text,
     'targetId': targetId,
     'postId': postId,
     'commentId': commentId,
     'read': false,
     'createdAt': FieldValue.serverTimestamp(),
    });
  } catch (_) {}
  pushNotify(toUid, 'Lumi Chat', text, data: {
   'type': type,
   'fromUid': from.uid,
   'targetId': targetId,
   'postId': postId,
   'commentId': commentId,
  });
}

/// Open the right screen when a push / local notification is tapped.
/// [data] comes from FCM data payload or the local notification payload.
Future<void> handleNotificationData(Map<String, dynamic> data) async {
  final nav = navigatorKey.currentState;
  final uid = auth.currentUser?.uid;
  if (nav == null || uid == null) return;
  try {
    final meDoc = await db.collection('users').doc(uid).get();
    if (!meDoc.exists) return;
    final me = AppUser.fromDoc(meDoc);
    final type = (data['type'] ?? '').toString();
    final postId = (data['postId'] ?? '').toString();
    if (type == 'collab_invite' && postId.isNotEmpty) {
      final ctx = nav.context;
      await handleCollabInvite(ctx, me, postId);
      return;
    }
    if (postId.isNotEmpty &&
        const {'comment', 'comment_reply', 'comment_like', 'post_like', 'collab_accept'}
           .contains(type)) {
      await openPostById(nav.context, me, postId,
          commentId: (data['commentId'] ?? '').toString(),
          openComments: type != 'post_like');
      return;
    }
    if (type == 'call') {
      final callId = (data['callId'] ?? '').toString();
      if (callId.isEmpty) return;
      final callDoc = await db.collection('calls').doc(callId).get();
      if (!callDoc.exists ||
          callDoc.data()?['status'] != 'ringing') {
        return;
      }
      final callerId =
          (callDoc.data()?['callerId'] ?? data['callerId'] ?? '')
             .toString();
      if (callerId.isEmpty) return;
      final callerDoc = await db.collection('users').doc(callerId).get();
      if (!callerDoc.exists) return;
      nav.push(MaterialPageRoute(
          builder: (_) => IncomingCallPage(
              me: me,
              caller: AppUser.fromDoc(callerDoc),
              callId: callId)));
      return;
    }
    if ((type == 'appeal' || type == 'verified_request' || type == 'mail') &&
        me.isAdmin) {
      nav.push(MaterialPageRoute(builder: (_) => AdminPage(me: me)));
      return;
    }
    if (type == 'mail') {
      nav.push(MaterialPageRoute(builder: (_) => MailPage(me: me)));
      return;
    }
    if (type == 'login_alert') {
      nav.push(MaterialPageRoute(builder: (_) => DevicesPage(me: me)));
      return;
    }
    if (type == 'follow_request') {
      nav.push(MaterialPageRoute(builder: (_) => FriendsPage(me: me)));
      return;
    }
    if (type == 'group') {
      final gid = (data['groupId'] ?? data['targetId'] ?? '').toString();
      if (gid.isNotEmpty) {
        nav.push(MaterialPageRoute(
            builder: (_) => GroupChatPage(me: me, groupId: gid)));
      }
      return;
    }
    if (type == 'friend_request') {
      nav.push(
          MaterialPageRoute(builder: (_) => FriendsPage(me: me)));
      return;
    }
    final otherUid =
        (data['chatUid'] ?? data['fromUid'] ?? '').toString();
    if (otherUid.isEmpty || otherUid == uid) return;
    final otherDoc = await db.collection('users').doc(otherUid).get();
    if (!otherDoc.exists) return;
    final other = AppUser.fromDoc(otherDoc);
    if (type == 'chat') {
      nav.push(MaterialPageRoute(
          builder: (_) => ChatPage(me: me, other: other)));
    } else {
      nav.push(MaterialPageRoute(
          builder: (_) => UserProfilePage(me: me, other: other)));
    }
  } catch (_) {}
}

/// Group photo with initial/icon fallback.
class GroupAvatar extends StatelessWidget {
  final String name;
  final String photoUrl;
  final double size;
  const GroupAvatar(
      {super.key, required this.name, this.photoUrl = '', this.size = 54});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(colors: [purple, Color(0xFFEC4899)]),
        image: photoUrl.isNotEmpty
            ? DecorationImage(
                image: NetworkImage(photoUrl), fit: BoxFit.cover)
            : null,
      ),
      alignment: Alignment.center,
      child: photoUrl.isEmpty
          ? Icon(CupertinoIcons.person_3_fill,
              color: Colors.white, size: size * 0.48)
          : null,
    );
  }
}

/// Bell icon with unread notification count; opens NotificationsPage.
class NotificationBell extends StatelessWidget {
  final AppUser me;
  const NotificationBell({super.key, required this.me});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => NotificationsPage(me: me)),
      ),
      child: Container(
        width: 42,
        height: 42,
        decoration:
            const BoxDecoration(color: card, shape: BoxShape.circle),
        child: Stack(alignment: Alignment.center, children: [
          const Icon(CupertinoIcons.bell_fill, color: textMain, size: 20),
          Positioned(
            right: 4,
            top: 4,
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: db
                 .collection('notifications')
                 .where('toUid', isEqualTo: me.uid)
                 .snapshots(),
              builder: (context, snap) {
                final unread = (snap.data?.docs ?? [])
                   .where((d) => d.data()['read'] != true)
                   .length;
                if (unread == 0) return const SizedBox.shrink();
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                      color: const Color(0xFFEC4899),
                      borderRadius: BorderRadius.circular(10)),
                  child: Text(unread > 99 ? '99+' : '$unread',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800)),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class NotificationsPage extends StatelessWidget {
  final AppUser me;
  const NotificationsPage({super.key, required this.me});

  IconData _icon(String type) => switch (type) {
       'friend_request' => CupertinoIcons.person_badge_plus_fill,
       'friend_accept' => CupertinoIcons.checkmark_circle_fill,
       'follow' => CupertinoIcons.person_add_solid,
       'story_like' => CupertinoIcons.heart_fill,
       'post_like' => CupertinoIcons.heart_fill,
       'comment' => CupertinoIcons.chat_bubble_fill,
       'comment_reply' => CupertinoIcons.reply,
       'comment_like' => CupertinoIcons.heart_fill,
       'follow_request' => CupertinoIcons.person_badge_plus_fill,
       'login_alert' => CupertinoIcons.lock_shield_fill,
       'follow_accept' => CupertinoIcons.checkmark_circle_fill,
       'collab_invite' => CupertinoIcons.person_2_fill,
       'collab_accept' => CupertinoIcons.person_2_fill,
       'verified' => CupertinoIcons.checkmark_seal_fill,
       'story_question' => CupertinoIcons.question_circle_fill,
       'chat' => CupertinoIcons.chat_bubble_2_fill,
       'group' => CupertinoIcons.person_3_fill,
        _ => CupertinoIcons.bell_fill,
      };

  Future<void> _open(BuildContext context,
      QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    final d = doc.data();
    try {
      await doc.reference.update({'read': true});
    } catch (_) {}
    if (!context.mounted) return;
    final type = (d['type'] ?? '').toString();
    final postId = (d['postId'] ?? '').toString();
    if (type == 'collab_invite' && postId.isNotEmpty) {
      await handleCollabInvite(context, me, postId);
      return;
    }
    if (postId.isNotEmpty &&
        const {'comment', 'comment_reply', 'comment_like', 'post_like', 'collab_accept'}
           .contains(type)) {
      await openPostById(context, me, postId,
          commentId: (d['commentId'] ?? '').toString(),
          openComments: type != 'post_like');
      return;
    }
    if (type == 'friend_request' || type == 'follow_request') {
      Navigator.push(
          context, MaterialPageRoute(builder: (_) => FriendsPage(me: me)));
      return;
    }
    if (type == 'group') {
      final gid = (d['targetId'] ?? '').toString();
      if (gid.isNotEmpty) {
        Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => GroupChatPage(me: me, groupId: gid)));
      }
      return;
    }
    final fromUid = (d['fromUid'] ?? '').toString();
    if (fromUid.isEmpty) return;
    final userDoc = await db.collection('users').doc(fromUid).get();
    if (!userDoc.exists || !context.mounted) return;
    final other = AppUser.fromDoc(userDoc);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => type == 'chat'
            ? ChatPage(me: me, other: other)
            : UserProfilePage(me: me, other: other),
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
        title: const Text('Notifications',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
        actions: [
          TextButton(
            onPressed: () async {
              final snap = await db
                 .collection('notifications')
                 .where('toUid', isEqualTo: me.uid)
                 .get();
              final batch = db.batch();
              for (final d in snap.docs) {
                if (d.data()['read'] != true) {
                  batch.update(d.reference, {'read': true});
                }
              }
              await batch.commit();
            },
            child: const Text('Mark all read',
                style: TextStyle(color: purple, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
           .collection('notifications')
           .where('toUid', isEqualTo: me.uid)
           .snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(
                child: CircularProgressIndicator(color: purple));
          }
          final docs = [...snap.data!.docs]..sort((a, b) {
              final ta = a.data()['createdAt'] as Timestamp?;
              final tb = b.data()['createdAt'] as Timestamp?;
              return (tb?.millisecondsSinceEpoch ?? 0)
                 .compareTo(ta?.millisecondsSinceEpoch ?? 0);
            });
          if (docs.isEmpty) {
            return const EmptyState(
              icon: CupertinoIcons.bell,
              title: 'No notifications yet',
              subtitle:
                 'Friend requests, follows and story likes will show up here.',
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            itemCount: docs.length,
            itemBuilder: (context, i) {
              final d = docs[i].data();
              final read = d['read'] == true;
              final photo = (d['fromPhoto'] ?? '').toString();
              final name = (d['fromName'] ?? 'Someone').toString();
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(
                  color: read ? Colors.transparent : card,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  leading: Stack(children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: card2,
                      backgroundImage:
                          photo.isNotEmpty ? NetworkImage(photo) : null,
                      child: photo.isEmpty
                          ? Text(
                              name.isNotEmpty
                                  ? name[0].toUpperCase()
                                  : '?',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 19))
                          : null,
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                            color: purple,
                            shape: BoxShape.circle,
                            border: Border.all(color: bg, width: 2)),
                        child: Icon(_icon((d['type'] ?? '').toString()),
                            color: Colors.white, size: 11),
                      ),
                    ),
                  ]),
                  title: Text((d['text'] ?? '').toString(),
                      style: TextStyle(
                          color: textMain,
                          fontSize: 14.5,
                          height: 1.35,
                          fontWeight:
                              read ? FontWeight.w500 : FontWeight.w700)),
                  subtitle: Text(relativeTime(d['createdAt'] as Timestamp?),
                      style: const TextStyle(color: textDim, fontSize: 12)),
                  trailing: read
                      ? null
                      : Container(
                          width: 9,
                          height: 9,
                          decoration: const BoxDecoration(
                              color: Color(0xFFEC4899),
                              shape: BoxShape.circle),
                        ),
                  onTap: () => _open(context, docs[i]),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Pick a video from the gallery and upload it to R2 via the Worker.
/// Returns the public URL, or null if cancelled.
Future<String?> pickAndUploadVideo(
    {void Function(double progress)? onProgress}) async {
  final picked = await ImagePicker().pickVideo(
    source: ImageSource.gallery,
    maxDuration: const Duration(seconds: 60),
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  if (bytes.length > 25 * 1024 * 1024) {
    throw Exception('Video is too large (max 25 MB). Pick a shorter one.');
  }
  final name = picked.name.toLowerCase();
  final mime = name.endsWith('.mov')
      ? 'video/quicktime'
      : name.endsWith('.webm')
          ? 'video/webm'
          : 'video/mp4';
  return uploadBytes(bytes, mime, onProgress: onProgress);
}

/// Full-screen story video with progress reporting for the story bars.
class StoryVideoPlayer extends StatefulWidget {
  final String url;
  final bool muted;
  final void Function(double progress) onProgress;
  final VoidCallback onEnded;
  const StoryVideoPlayer({
    super.key,
    required this.url,
    required this.muted,
    required this.onProgress,
    required this.onEnded,
  });

  @override
  State<StoryVideoPlayer> createState() => _StoryVideoPlayerState();
}

class _StoryVideoPlayerState extends State<StoryVideoPlayer> {
  VideoPlayerController? _controller;
  bool _ended = false;

  @override
  void initState() {
    super.initState();
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _controller = c;
    c.initialize().then((_) {
      if (!mounted) return;
      c.setVolume(widget.muted ? 0 : 1);
      c.play();
      setState(() {});
    }).catchError((_) {
      if (mounted) widget.onEnded();
    });
    c.addListener(_tick);
  }

  void _tick() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final dur = c.value.duration.inMilliseconds;
    if (dur > 0) {
      widget.onProgress(
          (c.value.position.inMilliseconds / dur).clamp(0.0, 1.0));
    }
    if (!_ended &&
        dur > 0 &&
        c.value.position.inMilliseconds >= dur - 150 &&
        !c.value.isPlaying) {
      _ended = true;
      widget.onEnded();
    }
  }

  @override
  void didUpdateWidget(StoryVideoPlayer old) {
    super.didUpdateWidget(old);
    if (old.muted != widget.muted) {
      _controller?.setVolume(widget.muted ? 0 : 1);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_tick);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return const Center(child: CircularProgressIndicator(color: purple));
    }
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: c.value.size.width,
        height: c.value.size.height,
        child: VideoPlayer(c),
      ),
    );
  }
}

class StoryViewerPage extends StatefulWidget {
  final AppUser me;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> stories;
  const StoryViewerPage({super.key, required this.me, required this.stories});
  @override
  State<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends State<StoryViewerPage> {
  int index = 0;
  Timer? timer;
  double progress = 0;
  bool muted = false;
  final Set<String> _likedLocal = {};

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  bool get _isVideo => widget.stories[index].data()['type'] == 'video';

  void _start() {
    timer?.cancel();
    progress = 0;
    _markViewed();
    if (_isVideo) return; // StoryVideoPlayer drives progress + end.
    timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      setState(() => progress += 0.02);
      if (progress >= 1) _next();
    });
  }

  Future<void> _toggleLike() async {
    final d = widget.stories[index];
    final data = d.data();
    final likes = List<String>.from(data['likes'] ?? const []);
    final liked = likes.contains(widget.me.uid) ||
        _likedLocal.contains(d.id);
    try {
      if (liked) {
        _likedLocal.remove(d.id);
        await d.reference.update({
         'likes': FieldValue.arrayRemove([widget.me.uid])
        });
      } else {
        _likedLocal.add(d.id);
        await d.reference.update({
         'likes': FieldValue.arrayUnion([widget.me.uid])
        });
        await createNotification(
          from: widget.me,
          toUid: data['uid'].toString(),
          type: 'story_like',
          text: '${widget.me.name} liked your story',
          targetId: d.id,
        );
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _showViewers(List<String> viewerIds) async {
    timer?.cancel();
    final users = <AppUser>[];
    for (final id in viewerIds) {
      final doc = await db.collection('users').doc(id).get();
      if (doc.exists) users.add(AppUser.fromDoc(doc));
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text('Story viewers',
                style: TextStyle(
                    color: textMain,
                    fontSize: 19,
                    fontWeight: FontWeight.w800)),
          ),
          if (users.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 24),
              child: Text('No views yet', style: TextStyle(color: textDim)),
            ),
          for (final u in users)
            ListTile(
              leading: Avatar(user: u, size: 46),
              title: NameWithBadge(user: u, fontSize: 15.5),
              subtitle:
                  Text('@${u.username}', style: const TextStyle(color: textDim)),
            ),
          const SizedBox(height: 14),
        ]),
      ),
    );
    if (mounted) _start();
  }

  Future<void> _markViewed() async {
    final d = widget.stories[index];
    if (d.data()['uid'] == widget.me.uid) return;
    try {
      await d.reference.update({
       'viewers': FieldValue.arrayUnion([widget.me.uid])
      });
    } catch (_) {}
  }

  void _next() {
    if (index < widget.stories.length - 1) {
      setState(() => index++);
      _start();
    } else {
      timer?.cancel();
      Navigator.pop(context);
    }
  }

  void _prev() {
    if (index > 0) {
      setState(() => index--);
      _start();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.stories[index];
    final data = d.data();
    final mine = data['uid'] == widget.me.uid;
    final viewers = List<String>.from(data['viewers'] ?? const []);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        Positioned.fill(
          child: data['type'] == 'video'
              ? StoryVideoPlayer(
                  key: ValueKey(d.id),
                  url: (data['mediaUrl'] ?? '').toString(),
                  muted: muted,
                  onProgress: (v) {
                    if (mounted && (v - progress).abs() > 0.01) {
                      setState(() => progress = v);
                    }
                  },
                  onEnded: () {
                    if (mounted) _next();
                  },
                )
              : Image.network(
                  (data['mediaUrl'] ?? data['imageUrl'] ?? '').toString(),
              fit: BoxFit.cover,
              loadingBuilder: (_, child, p) => p == null
                  ? child
                  : const Center(
                      child: CircularProgressIndicator(color: purple)),
              errorBuilder: (_, __, ___) => const Center(
                  child: Icon(CupertinoIcons.photo,
                      color: textDim, size: 64))),
        ),
        Positioned.fill(
          child: Row(children: [
            Expanded(
                child: GestureDetector(
                    behavior: HitTestBehavior.opaque, onTap: _prev)),
            Expanded(
                child: GestureDetector(
                    behavior: HitTestBehavior.opaque, onTap: _next)),
          ]),
        ),
        SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Row(children: [
                for (var i = 0; i < widget.stories.length; i++)
                  Expanded(
                    child: Container(
                      margin: EdgeInsets.only(
                          right: i == widget.stories.length - 1 ? 0 : 5),
                      height: 3.5,
                      decoration: BoxDecoration(
                          color: Colors.white30,
                          borderRadius: BorderRadius.circular(4)),
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor:
                            i < index ? 1 : (i == index ? progress : 0),
                        child: Container(
                          decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(4)),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
              child: Row(children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: card2,
                  backgroundImage:
                      (data['photoUrl'] ?? '').toString().isNotEmpty
                          ? NetworkImage(data['photoUrl'].toString())
                          : null,
                  child: (data['photoUrl'] ?? '').toString().isEmpty
                      ? const Icon(CupertinoIcons.person,
                          color: Colors.white, size: 18)
                      : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((data['name'] ?? '').toString(),
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700)),
                        Text(
                           '${timeLabel(data['createdAt'] as Timestamp?)}${data['closeFriendsOnly'] == true ? ' • Close friends ' : ''}',
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 12)),
                      ]),
                ),
                IconButton(
                  icon: const Icon(CupertinoIcons.arrow_down_circle_fill,
                      color: Colors.white),
                  tooltip: 'Download story',
                  onPressed: () => downloadMedia(
                      context,
                      (data['mediaUrl'] ?? data['imageUrl'] ?? '')
                          .toString(),
                      kind: data['type'] == 'video' ? 'video' : 'image'),
                ),
                if (data['type'] == 'video')
                  IconButton(
                    icon: Icon(
                        muted
                            ? CupertinoIcons.speaker_slash_fill
                            : CupertinoIcons.speaker_2_fill,
                        color: Colors.white),
                    onPressed: () => setState(() => muted = !muted),
                  ),
                if (mine)
                  IconButton(
                    icon: Icon(
                        data['highlight'] == true
                            ? CupertinoIcons.star_fill
                            : CupertinoIcons.star,
                        color: data['highlight'] == true
                            ? const Color(0xFFF5C542)
                            : Colors.white),
                    onPressed: () async {
                      final on = data['highlight'] != true;
                      await d.reference.update({'highlight': on});
                      if (context.mounted) {
                        showToast(context,
                            on ? 'Added to highlights ' : 'Removed from highlights');
                      }
                    },
                  ),
                if (mine)
                  IconButton(
                    icon: const Icon(CupertinoIcons.trash,
                        color: Colors.white),
                    onPressed: () async {
                      timer?.cancel();
                      final ok = await confirmDialog(context,
                         'Delete story?', 'This story will be removed.',
                          action: 'Delete', destructive: true);
                      if (ok) {
                        await d.reference.delete();
                        if (context.mounted) Navigator.pop(context);
                      } else {
                        _start();
                      }
                    },
                  ),
                if (!mine)
                  IconButton(
                    icon: const Icon(CupertinoIcons.flag,
                        color: Colors.white),
                    onPressed: () {
                      timer?.cancel();
                      reportContent(context, widget.me,
                          type: 'story',
                          targetId: d.id,
                          targetUid: data['uid'].toString(),
                          targetPath: 'stories/${d.id}',
                          preview: (data['caption'] ?? '').toString());
                    },
                  ),
                IconButton(
                  icon:
                      const Icon(CupertinoIcons.xmark, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
              ]),
            ),
            const Spacer(),
            StoryStickersOverlay(me: widget.me, story: d),
            if (((data['overlayText'] ?? data['caption']) ?? '')
               .toString()
               .isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(16)),
                child: Text((data['overlayText'] ?? data['caption']).toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        shadows: [
                          Shadow(color: Colors.black87, blurRadius: 8)
                        ])),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
              child: Row(children: [
                if (mine)
                  GestureDetector(
                    onTap: () => _showViewers(viewers),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(CupertinoIcons.eye_fill,
                          color: Colors.white70, size: 18),
                      const SizedBox(width: 7),
                      Text('${viewers.length} views',
                          style: const TextStyle(color: Colors.white70)),
                      const SizedBox(width: 14),
                      const Icon(CupertinoIcons.heart_fill,
                          color: Color(0xFFEC4899), size: 17),
                      const SizedBox(width: 6),
                      Text(
                         '${List<String>.from(data['likes'] ?? const []).length} likes',
                          style: const TextStyle(color: Colors.white70)),
                    ]),
                  )
                else
                  GestureDetector(
                    onTap: _toggleLike,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(
                          (List<String>.from(data['likes'] ?? const [])
                                     .contains(widget.me.uid) ||
                                  _likedLocal.contains(d.id))
                              ? CupertinoIcons.heart_fill
                              : CupertinoIcons.heart,
                          color: const Color(0xFFEC4899),
                          size: 28),
                      const SizedBox(width: 8),
                      const Text('Like',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700)),
                    ]),
                  ),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}

