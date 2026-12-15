part of 'main.dart';

// ---------------------------------------------------------------------------
// Instagram-style posts: feed, explore grid, reels, comments, saves.
// posts/{id} {uid,name,username,photoUrl,badge,type,mediaUrl,caption,
//             likes[],commentsCount,createdAt}
// posts/{id}/comments/{cid} {uid,name,photoUrl,text,createdAt}
// saves/{uid}_{postId} {uid,postId,createdAt}
// ---------------------------------------------------------------------------


Future<void> createPostFlow(BuildContext context, AppUser me) async {
  if (me.postingLimited) {
    showToast(context, 'Posting is limited on your account', error: true);
    return;
  }
  if (!await featureEnabled('flagPosts')) {
    if (context.mounted) {
      showToast(context, 'Posts are turned off by admin', error: true);
    }
    return;
  }
  final captionC = TextEditingController();
  final collabC = TextEditingController();
  final musicTitleC = TextEditingController();
  final musicUrlC = TextEditingController();
  var filter = 'Normal';
  DateTime? scheduledAt;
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
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('New post',
                style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: textMain)),
            const SizedBox(height: 18),
            TextField(
                controller: captionC,
                maxLines: 3,
                style: const TextStyle(color: textMain),
                decoration: inputDeco(
                   'Write a caption... #hashtag @mention',
                    CupertinoIcons.text_quote)),
            const SizedBox(height: 12),
            TextField(
                controller: collabC,
                style: const TextStyle(color: textMain),
                decoration: inputDeco(
                   'Collab co-author username (optional)',
                    CupertinoIcons.person_2)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                    controller: musicTitleC,
                    style: const TextStyle(color: textMain),
                    decoration: inputDeco(
                       'Reel music title', CupertinoIcons.music_note_2)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                    controller: musicUrlC,
                    style: const TextStyle(color: textMain),
                    decoration:
                        inputDeco('Music link', CupertinoIcons.link)),
              ),
            ]),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final f in filterNames)
                  GestureDetector(
                    onTap: () => setSheet(() => filter = f),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        gradient: filter == f
                            ? const LinearGradient(
                                colors: [purple, Color(0xFFEC4899)])
                            : null,
                        color: filter == f ? null : card2,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(f,
                          style: TextStyle(
                              color: filter == f ? Colors.white : textDim,
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5)),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final date = await showDatePicker(
                      context: ctx,
                      initialDate: DateTime.now().add(const Duration(hours: 1)),
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (date == null || !ctx.mounted) return;
                    final time = await showTimePicker(
                        context: ctx, initialTime: TimeOfDay.now());
                    if (time == null) return;
                    setSheet(() => scheduledAt = DateTime(date.year,
                        date.month, date.day, time.hour, time.minute));
                  },
                  icon: const Icon(CupertinoIcons.clock, color: purple),
                  label: Text(
                      scheduledAt == null
                          ? 'Schedule post'
                          : 'Scheduled: ${scheduledAt!.day}/${scheduledAt!.month} ${scheduledAt!.hour}:${scheduledAt!.minute.toString().padLeft(2, '0')}',
                      style: const TextStyle(color: textMain)),
                  style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: purple),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16))),
                ),
              ),
              if (scheduledAt != null)
                IconButton(
                    icon: const Icon(CupertinoIcons.xmark_circle,
                        color: textDim),
                    onPressed: () => setSheet(() => scheduledAt = null)),
            ]),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(
                  child: GradientButton(
                      label: ' Photo',
                      onTap: () => Navigator.pop(ctx, 'photo'))),
              const SizedBox(width: 10),
              Expanded(
                  child: GradientButton(
                      label: ' Carousel',
                      onTap: () => Navigator.pop(ctx, 'carousel'))),
            ]),
            const SizedBox(height: 10),
            GradientButton(
                label: ' Video / Reel',
                onTap: () => Navigator.pop(ctx, 'video')),
          ]),
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  try {
    // Pick media locally first — nothing uploads before preview confirm.
    final paths = <String>[];
    var isVideo = false;
    if (choice == 'video') {
      isVideo = true;
      final picked = await ImagePicker().pickVideo(
          source: ImageSource.gallery,
          maxDuration: const Duration(seconds: 60));
      if (picked == null) return;
      paths.add(picked.path);
    } else if (choice == 'carousel') {
      final picked = await ImagePicker()
         .pickMultiImage(imageQuality: 92, maxWidth: 2048, limit: 10);
      if (picked.isEmpty) return;
      // Multi-pick skips per-image crop (uCrop is single-image); filter
      // still applies at render time.
      paths.addAll(picked.take(10).map((e) => e.path));
    } else {
      final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery, imageQuality: 92, maxWidth: 2048);
      if (picked == null) return;
      final cropped = await cropImage(picked.path,
          presets: const [
            CropAspectRatioPreset.square,
            _CropPreset4x5(),
            CropAspectRatioPreset.original,
          ],
          initPreset: CropAspectRatioPreset.square,
          title: 'Crop post photo');
      if (cropped == null) return;
      paths.add(cropped);
    }
    if (!context.mounted) return;
    final tags = parseHashtags(captionC.text);
    final summary = <String>[
      if (paths.length > 1) 'Carousel • ${paths.length} photos',
      if (tags.isNotEmpty) 'Tags: ${tags.map((t) => '#$t').join(' ')}',
      if (filter != 'Normal') 'Filter: $filter',
      if (collabC.text.trim().isNotEmpty)
       'Collab invite: @${collabC.text.trim().replaceFirst('@', '')}',
      if (musicTitleC.text.trim().isNotEmpty)
       'Music: ${musicTitleC.text.trim()}',
      if (scheduledAt != null)
       'Scheduled: ${scheduledAt!.day}/${scheduledAt!.month}/${scheduledAt!.year} ${scheduledAt!.hour}:${scheduledAt!.minute.toString().padLeft(2, '0')}',
    ];
    final confirmedCaption = await Navigator.push<String>(
      context,
      MaterialPageRoute(
          builder: (_) => UploadPreviewPage(
                title: isVideo
                    ? 'Preview reel'
                    : paths.length > 1
                        ? 'Preview carousel'
                        : 'Preview post',
                localPaths: paths,
                isVideo: isVideo,
                initialCaption: captionC.text.trim(),
                summary: summary,
                filter: filter,
              )),
    );
    if (confirmedCaption == null || !context.mounted) return;
    // Confirmed — now upload with processing bar.
    final urls = await runWithUploadProgress<List<String>>(
        context,
        isVideo ? 'Uploading reel' : 'Uploading post',
        (report) async {
      final out = <String>[];
      for (var i = 0; i < paths.length; i++) {
        final name = paths[i].toLowerCase();
        final mime = isVideo
            ? (name.endsWith('.mov')
                ? 'video/quicktime'
                : name.endsWith('.webm')
                    ? 'video/webm'
                    : 'video/mp4')
            : 'image/jpeg';
        out.add(await uploadLocalFile(paths[i], mime,
            onProgress: (p) => report((i + p) / paths.length)));
      }
      return out;
    });
    // Resolve collab co-author.
    var collabUid = '';
    var collabUsername = '';
    final collabName =
        collabC.text.trim().replaceFirst('@', '').toLowerCase();
    if (collabName.isNotEmpty) {
      final snap = await db
         .collection('users')
         .where('username', isEqualTo: collabName)
         .limit(1)
         .get();
      if (snap.docs.isNotEmpty && snap.docs.first.id != me.uid) {
        collabUid = snap.docs.first.id;
        collabUsername = collabName;
      } else if (context.mounted) {
        showToast(context, 'Collab user @$collabName not found',
            error: true);
      }
    }
    final ref = await db.collection('posts').add({
     'uid': me.uid,
     'name': me.name,
     'username': me.username,
     'photoUrl': me.photoUrl,
     'badge': me.badge,
     'isPrivateOwner': me.isPrivate,
     'type': isVideo
          ? 'video'
          : urls.length > 1
              ? 'carousel'
              : 'image',
     'mediaUrl': urls.first,
     'mediaUrls': urls,
     'caption': confirmedCaption,
     'tags': parseHashtags(confirmedCaption),
     'filter': filter,
     'musicTitle': musicTitleC.text.trim(),
     'musicUrl': musicUrlC.text.trim(),
     'collabUid': collabUid,
     'collabUsername': collabUsername,
     'collabStatus': collabUid.isEmpty ? '' : 'pending',
     'scheduledAt':
          scheduledAt == null ? null : Timestamp.fromDate(scheduledAt!),
     'likes': <String>[],
     'commentsCount': 0,
     'archived': false,
     'shadowHidden': me.shadowMuted,
     'hideLikes': false,
     'createdAt': FieldValue.serverTimestamp(),
    });
    if (collabUid.isNotEmpty) {
      await createNotification(
        from: me,
        toUid: collabUid,
        type: 'collab_invite',
        text: '${me.name} invited you to collab on a post ',
        targetId: ref.id,
        postId: ref.id,
      );
    }
    if (context.mounted) {
      showToast(
          context,
          scheduledAt != null
              ? 'Post scheduled '
              : 'Post published ');
    }
  } catch (e) {
    if (context.mounted) showToast(context, friendlyError(e), error: true);
  }
}

class FeedPage extends StatelessWidget {
  final AppUser me;
  const FeedPage({super.key, required this.me});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 16, 6),
          child: Row(children: [
            const Expanded(
              child: Text('Lumi',
                  style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      color: textMain)),
            ),
            IconButton(
              icon: const Icon(CupertinoIcons.play_rectangle_fill,
                  color: textMain, size: 26),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => ReelsPage(me: me))),
            ),
            IconButton(
              icon: const Icon(CupertinoIcons.plus_app,
                  color: textMain, size: 27),
              onPressed: () => createPostFlow(context, me),
            ),
            NotificationBell(me: me),
          ]),
        ),
        StoryRow(me: me),
        const ActiveNowRow(),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db
               .collection('follows')
               .where('followerUid', isEqualTo: me.uid)
               .limit(100)
               .snapshots(),
            builder: (context, folSnap) {
              final followingIds = <String>{
                for (final d in folSnap.data?.docs ?? [])
                  d.data()['followingUid'].toString()
              };
              return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: postsStream(),
            builder: (context, snap) {
              if (snap.hasError) {
                return EmptyState(
                  icon: CupertinoIcons.exclamationmark_triangle,
                  title: 'Could not load feed',
                  subtitle: friendlyError(snap.error!),
                );
              }
              if (!snap.hasData) {
                return ListView(children: const [
                  ShimmerBox(height: 320),
                  ShimmerBox(height: 320),
                ]);
              }
              final docs = snap.data!.docs
                 .where((d) =>
                      !hiddenFromMe((d.data()['uid'] ?? '').toString()) &&
                      !(d.data()['shadowHidden'] == true &&
                          d.data()['uid'] != me.uid && !me.isAdmin) &&
                      d.data()['archived'] != true &&
                      !isScheduledFuture(d.data()) &&
                      !(d.data()['isPrivateOwner'] == true &&
                          d.data()['uid'] != me.uid &&
                          !me.isAdmin &&
                          !followingIds.contains(d.data()['uid'])))
                 .toList()
               ..sort((a, b) =>
                  ((b.data()['createdAt'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0)
                     .compareTo((a.data()['createdAt'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0));
              if (docs.isEmpty) {
                return const EmptyState(
                  icon: CupertinoIcons.photo_on_rectangle,
                  title: 'No posts yet',
                  subtitle: 'Tap + to share your first photo or reel.',
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.only(bottom: 20),
                itemCount: docs.length,
                itemBuilder: (context, i) =>
                    PostCard(me: me, doc: docs[i]),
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

/// Online friends row (Instagram "active now" style).
class ActiveNowRow extends StatelessWidget {
  const ActiveNowRow({super.key});
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Set<String>>(
      valueListenable: blockedEitherUids,
      builder: (context, blocked, _) =>
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db
          .collection('users')
          .where('online', isEqualTo: true)
          .limit(30)
          .snapshots(),
      builder: (context, snap) {
        final users = (snap.data?.docs ?? [])
           .map(AppUser.fromDoc)
           .where((u) => u.uid != auth.currentUser?.uid && !u.banned && !blocked.contains(u.uid))
           .toList();
        if (users.isEmpty) return const SizedBox.shrink();
        return SizedBox(
          height: 76,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            children: [
              for (final u in users)
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Column(children: [
                    Avatar(user: u, size: 46),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: 56,
                      child: Text(u.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: textDim, fontSize: 10.5)),
                    ),
                  ]),
                ),
            ],
          ),
        );
      },
          ),
    );
  }
}

class PostCard extends StatefulWidget {
  final AppUser me;
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  const PostCard({super.key, required this.me, required this.doc});
  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  bool _heartPop = false;
  int _page = 0;
  static final Set<String> _viewed = {};

  @override
  void initState() {
    super.initState();
    final d = widget.doc.data();
    if (d['uid'] != widget.me.uid && !_viewed.contains(widget.doc.id)) {
      _viewed.add(widget.doc.id);
      widget.doc.reference
         .update({'views': FieldValue.increment(1)}).catchError((_) {});
    }
  }

  Future<void> _toggleLike(Map<String, dynamic> d) async {
    final likes = List<String>.from(d['likes'] ?? const []);
    final liked = likes.contains(widget.me.uid);
    try {
      await widget.doc.reference.update({
       'likes': liked
            ? FieldValue.arrayRemove([widget.me.uid])
            : FieldValue.arrayUnion([widget.me.uid])
      });
      if (!liked && d['uid'] != widget.me.uid) {
        await createNotification(
          from: widget.me,
          toUid: d['uid'].toString(),
          type: 'post_like',
          text: '${widget.me.name} liked your post',
          targetId: widget.doc.id,
          postId: widget.doc.id,
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.doc.data();
    final me = widget.me;
    final likes = List<String>.from(d['likes'] ?? const []);
    final liked = likes.contains(me.uid);
    final isVideo = d['type'] == 'video';
    final owner = AppUser(
      uid: (d['uid'] ?? '').toString(),
      name: (d['name'] ?? 'User').toString(),
      username: (d['username'] ?? '').toString(),
      photoUrl: (d['photoUrl'] ?? '').toString(),
      badge: (d['badge'] ?? 'none').toString(),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 6),
      decoration: BoxDecoration(
          color: card,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF232B4D))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: Avatar(user: owner, size: 44),
          title: NameWithBadge(user: owner, fontSize: 15.5),
          subtitle: Text(
             '@${owner.username}${d['collabStatus'] == 'accepted' && (d['collabUsername'] ?? '').toString().isNotEmpty ? ' & @${d['collabUsername']}' : ''} • ${relativeTime(d['createdAt'] as Timestamp?)}',
              style: const TextStyle(color: textDim, fontSize: 12)),
          trailing: PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz, color: textDim),
                  color: card2,
                  onSelected: (v) async {
                    if (v == 'edit') {
                      final t = await lumiTextDialog(context,
                          title: 'Edit caption',
                          initial: (d['caption'] ?? '').toString(),
                          hint: 'Caption',
                          action: 'Save');
                      if (t != null) {
                        await widget.doc.reference
                           .update({'caption': t.trim()});
                        if (context.mounted) {
                          showToast(context, 'Caption updated');
                        }
                      }
                    } else if (v == 'archive') {
                      final arch = d['archived'] == true;
                      await widget.doc.reference
                         .update({'archived': !arch});
                      if (context.mounted) {
                        showToast(context,
                            arch ? 'Post unarchived' : 'Post archived');
                      }
                    } else if (v == 'hideLikes') {
                      final hide = d['hideLikes'] == true;
                      await widget.doc.reference
                         .update({'hideLikes': !hide});
                    } else if (v == 'download') {
                      final url = (d['mediaUrl'] ?? d['imageUrl'] ?? '')
                          .toString();
                      await downloadMedia(context, url,
                          kind: d['type'] == 'video' ? 'video' : 'image');
                    } else if (v == 'report') {
                      await reportContent(context, me,
                          type: 'post',
                          targetId: widget.doc.id,
                          targetUid: d['uid'].toString(),
                          targetPath: 'posts/${widget.doc.id}',
                          preview: (d['caption'] ?? '').toString());
                    } else if (v == 'delete') {
                      final ok = await confirmDialog(context, 'Delete post?',
                         'This post will be removed for everyone.',
                          action: 'Delete', destructive: true);
                      if (ok) await widget.doc.reference.delete();
                    }
                  },
                  itemBuilder: (_) => [
                    if (d['uid'] == me.uid)...[
                      const PopupMenuItem(
                          value: 'edit',
                          child: Text('Edit caption',
                              style: TextStyle(color: textMain))),
                      PopupMenuItem(
                          value: 'archive',
                          child: Text(
                              d['archived'] == true
                                  ? 'Unarchive post'
                                  : 'Archive post',
                              style: const TextStyle(color: textMain))),
                      PopupMenuItem(
                          value: 'hideLikes',
                          child: Text(
                              d['hideLikes'] == true
                                  ? 'Show like count'
                                  : 'Hide like count',
                              style: const TextStyle(color: textMain))),
                    ],
                    const PopupMenuItem(
                        value: 'download',
                        child: Text('Download media',
                            style: TextStyle(color: textMain))),
                    if (d['uid'] != me.uid)
                      const PopupMenuItem(
                          value: 'report',
                          child: Text('Report post',
                              style: TextStyle(color: textMain))),
                    if (d['uid'] == me.uid || me.isAdmin)
                      const PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete post',
                              style:
                                  TextStyle(color: Color(0xFFFF6B6B)))),
                  ],
                ),
          onTap: owner.uid == me.uid
              ? null
              : () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) =>
                          UserProfilePage(me: me, other: owner))),
        ),
        GestureDetector(
          onDoubleTap: () async {
            setState(() => _heartPop = true);
            if (!liked) await _toggleLike(d);
            Future.delayed(const Duration(milliseconds: 650), () {
              if (mounted) setState(() => _heartPop = false);
            });
          },
          child: Stack(alignment: Alignment.center, children: [
            AspectRatio(
              aspectRatio: isVideo ? 4 / 5 : 1,
              child: isVideo
                  ? _InlineVideo(url: (d['mediaUrl'] ?? '').toString())
                  : Builder(builder: (context) {
                      final urls = List<String>.from(
                          d['mediaUrls'] ?? [d['mediaUrl'] ?? '']);
                      final filter = (d['filter'] ?? 'Normal').toString();
                      if (urls.length <= 1) {
                        return filteredImage(urls.first, filter);
                      }
                      return Stack(children: [
                        PageView.builder(
                          itemCount: urls.length,
                          onPageChanged: (i) => setState(() => _page = i),
                          itemBuilder: (_, i) =>
                              filteredImage(urls[i], filter),
                        ),
                        Positioned(
                          top: 12,
                          right: 12,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(12)),
                            child: Text('${_page + 1}/${urls.length}',
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 12)),
                          ),
                        ),
                        Positioned(
                          bottom: 12,
                          left: 0,
                          right: 0,
                          child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                for (var i = 0; i < urls.length; i++)
                                  Container(
                                    width: 7,
                                    height: 7,
                                    margin: const EdgeInsets.symmetric(
                                        horizontal: 3),
                                    decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: i == _page
                                            ? Colors.white
                                            : Colors.white38),
                                  ),
                              ]),
                        ),
                      ]);
                    }),
            ),
            if ((d['musicTitle'] ?? '').toString().isNotEmpty)
              Positioned(
                left: 12,
                bottom: 12,
                child: GestureDetector(
                  onTap: () async {
                    final url = (d['musicUrl'] ?? '').toString();
                    if (url.isNotEmpty) {
                      await launchUrl(Uri.parse(url),
                          mode: LaunchMode.externalApplication);
                    }
                  },
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                    decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(16)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(CupertinoIcons.music_note_2,
                          color: Color(0xFFEC4899), size: 16),
                      const SizedBox(width: 7),
                      Text(d['musicTitle'].toString(),
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5)),
                    ]),
                  ),
                ),
              ),
            AnimatedScale(
              scale: _heartPop ? 1.25 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.elasticOut,
              child: const Icon(CupertinoIcons.heart_fill,
                  color: Colors.white, size: 92),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: Row(children: [
            IconButton(
              icon: Icon(
                  liked
                      ? CupertinoIcons.heart_fill
                      : CupertinoIcons.heart,
                  color: liked ? const Color(0xFFEC4899) : textMain,
                  size: 27),
              onPressed: () => _toggleLike(d),
            ),
            IconButton(
              icon: const Icon(CupertinoIcons.chat_bubble,
                  color: textMain, size: 25),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) =>
                          CommentsPage(me: me, postDoc: widget.doc))),
            ),
            IconButton(
              icon: const Icon(CupertinoIcons.paperplane,
                  color: textMain, size: 24),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ForwardPage(me: me, data: {
                           'type': isVideo ? 'text' : 'image',
                           'imageUrl':
                                isVideo ? '' : (d['mediaUrl'] ?? ''),
                           'text': isVideo
                                ? ' Reel: ${d['mediaUrl']}'
                                : (d['caption'] ?? '').toString(),
                          }))),
            ),
            const Spacer(),
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: db
                 .collection('saves')
                 .doc('${me.uid}_${widget.doc.id}')
                 .snapshots(),
              builder: (context, ss) {
                final saved = ss.data?.exists ?? false;
                return IconButton(
                  icon: Icon(
                      saved
                          ? CupertinoIcons.bookmark_fill
                          : CupertinoIcons.bookmark,
                      color: textMain,
                      size: 25),
                  onPressed: () async {
                    final ref = db
                       .collection('saves')
                       .doc('${me.uid}_${widget.doc.id}');
                    if (saved) {
                      await ref.delete();
                    } else {
                      await ref.set({
                       'uid': me.uid,
                       'postId': widget.doc.id,
                       'createdAt': FieldValue.serverTimestamp(),
                      });
                      if (context.mounted) {
                        showToast(context, 'Saved to your collection');
                      }
                    }
                  },
                );
              },
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    d['hideLikes'] == true && d['uid'] != me.uid
                        ? 'Liked by others'
                        : '${likes.length} likes',
                    style: const TextStyle(
                        color: textMain, fontWeight: FontWeight.w800)),
                if ((d['caption'] ?? '').toString().isNotEmpty)...[
                  const SizedBox(height: 4),
                  captionRich(context, me, owner.username,
                      d['caption'].toString()),
                ],
                const SizedBox(height: 4),
                GestureDetector(
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              CommentsPage(me: me, postDoc: widget.doc))),
                  child: Text(
                     'View all ${(d['commentsCount'] as num?)?.toInt() ?? 0} comments',
                      style: const TextStyle(color: textDim, fontSize: 13)),
                ),
              ]),
        ),
      ]),
    );
  }
}

class _InlineVideo extends StatefulWidget {
  final String url;
  const _InlineVideo({required this.url});
  @override
  State<_InlineVideo> createState() => _InlineVideoState();
}

class _InlineVideoState extends State<_InlineVideo> {
  VideoPlayerController? _c;
  @override
  void initState() {
    super.initState();
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _c = c;
    c.initialize().then((_) {
      if (!mounted) return;
      c.setLooping(true);
      c.setVolume(0);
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
      onTap: () =>
          setState(() => c.value.isPlaying ? c.pause() : c.play()),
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


class CommentsPage extends StatefulWidget {
  final AppUser me;
  final QueryDocumentSnapshot<Map<String, dynamic>> postDoc;
  final String highlightCommentId;
  final bool embedded;
  const CommentsPage(
      {super.key,
      required this.me,
      required this.postDoc,
      this.highlightCommentId = '',
      this.embedded = false});
  @override
  State<CommentsPage> createState() => _CommentsPageState();
}

class _CommentsPageState extends State<CommentsPage> {
  final textC = TextEditingController();
  QueryDocumentSnapshot<Map<String, dynamic>>? replyTo;

  Future<void> _send() async {
    final text = textC.text.trim();
    if (text.isEmpty) return;
    final bad = await bannedWords();
    final hit = bad.where((w) => text.toLowerCase().contains(w)).toList();
    if (hit.isNotEmpty) {
      if (mounted) {
        showToast(context,
           'Comment blocked: contains a banned word (${hit.first})',
            error: true);
      }
      return;
    }
    textC.clear();
    final parent = replyTo;
    setState(() => replyTo = null);
    final ref = await widget.postDoc.reference.collection('comments').add({
     'uid': widget.me.uid,
     'name': widget.me.name,
     'username': widget.me.username,
     'photoUrl': widget.me.photoUrl,
     'badge': widget.me.badge,
     'text': text,
     'parentId': parent?.id ?? '',
     'parentUid': parent?.data()['uid'] ?? '',
     'likes': <String>[],
     'createdAt': FieldValue.serverTimestamp(),
    });
    await widget.postDoc.reference
       .update({'commentsCount': FieldValue.increment(1)});
    final ownerUid = (widget.postDoc.data()['uid'] ?? '').toString();
    // Notify parent comment owner (reply) and post owner.
    final notified = <String>{};
    if (parent != null) {
      final puid = (parent.data()['uid'] ?? '').toString();
      if (puid.isNotEmpty && puid != widget.me.uid) {
        notified.add(puid);
        await createNotification(
          from: widget.me,
          toUid: puid,
          type: 'comment_reply',
          text: '${widget.me.name} replied to your comment: $text',
          targetId: widget.postDoc.id,
          postId: widget.postDoc.id,
          commentId: ref.id,
        );
      }
    }
    if (ownerUid != widget.me.uid && !notified.contains(ownerUid)) {
      await createNotification(
        from: widget.me,
        toUid: ownerUid,
        type: parent != null ? 'comment_reply' : 'comment',
        text: parent != null
            ? '${widget.me.name} replied on your post: $text'
            : '${widget.me.name} commented: $text',
        targetId: widget.postDoc.id,
        postId: widget.postDoc.id,
        commentId: ref.id,
      );
    }
  }

  Widget _tile(QueryDocumentSnapshot<Map<String, dynamic>> doc,
      {bool isReply = false}) {
    final d = doc.data();
    final u = AppUser(
      uid: (d['uid'] ?? '').toString(),
      name: (d['name'] ?? 'User').toString(),
      username: (d['username'] ?? '').toString(),
      photoUrl: (d['photoUrl'] ?? '').toString(),
      badge: (d['badge'] ?? 'none').toString(),
    );
    final likes = List<String>.from(d['likes'] ?? const []);
    final liked = likes.contains(widget.me.uid);
    final highlighted = doc.id == widget.highlightCommentId;
    return Container(
      margin: EdgeInsets.only(left: isReply ? 52 : 0, bottom: 4),
      decoration: highlighted
          ? BoxDecoration(
              color: purple.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: purple))
          : null,
      child: ListTile(
        leading: Avatar(user: u, size: isReply ? 34 : 42),
        title: captionRich(context, widget.me, u.username,
            (d['text'] ?? '').toString()),
        subtitle: Row(children: [
          Text(relativeTime(d['createdAt'] as Timestamp?),
              style: const TextStyle(color: textDim, fontSize: 11.5)),
          const SizedBox(width: 14),
          GestureDetector(
            onTap: () => setState(() => replyTo = doc),
            child: const Text('Reply',
                style: TextStyle(
                    color: textDim,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
          ),
          if (likes.isNotEmpty)...[
            const SizedBox(width: 14),
            Text('${likes.length} likes',
                style: const TextStyle(color: textDim, fontSize: 11.5)),
          ],
        ]),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            icon: Icon(
                liked ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                color: liked ? const Color(0xFFEC4899) : textDim,
                size: 19),
            onPressed: () async {
              await doc.reference.update({
               'likes': liked
                    ? FieldValue.arrayRemove([widget.me.uid])
                    : FieldValue.arrayUnion([widget.me.uid])
              });
              if (!liked && d['uid'] != widget.me.uid) {
                await createNotification(
                  from: widget.me,
                  toUid: d['uid'].toString(),
                  type: 'comment_like',
                  text: '${widget.me.name} liked your comment',
                  targetId: widget.postDoc.id,
                  postId: widget.postDoc.id,
                  commentId: doc.id,
                );
              }
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz, color: textDim, size: 19),
            color: card2,
            onSelected: (v) async {
              if (v == 'delete') {
                await doc.reference.delete();
                await widget.postDoc.reference
                   .update({'commentsCount': FieldValue.increment(-1)});
              } else if (v == 'report') {
                await reportContent(context, widget.me,
                    type: 'comment',
                    targetId: doc.id,
                    targetUid: d['uid'].toString(),
                    targetPath:
                       'posts/${widget.postDoc.id}/comments/${doc.id}',
                    preview: (d['text'] ?? '').toString());
              }
            },
            itemBuilder: (_) => [
              if (d['uid'] != widget.me.uid)
                const PopupMenuItem(
                    value: 'report',
                    child: Text('Report comment',
                        style: TextStyle(color: textMain))),
              if (d['uid'] == widget.me.uid || widget.me.isAdmin)
                const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete comment',
                        style: TextStyle(color: Color(0xFFFF6B6B)))),
            ],
          ),
        ]),
        onTap: u.uid == widget.me.uid
            ? null
            : () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) =>
                        UserProfilePage(me: widget.me, other: u))),
      ),
    );
  }

  Widget _body() {
    return Column(children: [
      Expanded(
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: widget.postDoc.reference
              .collection('comments')
              .orderBy('createdAt', descending: true)
              .limit(50)
              .snapshots(),
          builder: (context, snap) {
            final filterWords = prefStringList('commentFilter')
               .map((w) => w.toLowerCase())
               .toList();
            final all = [...(snap.data?.docs ?? [])]
               .where((d) => !filterWords.any((w) =>
                    (d.data()['text'] ?? '')
                       .toString()
                       .toLowerCase()
                       .contains(w)))
               .toList()
             ..sort((a, b) =>
                ((a.data()['createdAt'] as Timestamp?)
                            ?.millisecondsSinceEpoch ??
                        0)
                   .compareTo((b.data()['createdAt'] as Timestamp?)
                            ?.millisecondsSinceEpoch ??
                        0));
            if (all.isEmpty) {
              return const EmptyState(
                  icon: CupertinoIcons.chat_bubble,
                  title: 'No comments yet',
                  subtitle: 'Be the first to comment.');
            }
            final top = all
               .where((d) => (d.data()['parentId'] ?? '').toString().isEmpty)
               .toList();
            final repliesOf = <String,
                List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
            for (final d in all) {
              final pid = (d.data()['parentId'] ?? '').toString();
              if (pid.isNotEmpty) repliesOf.putIfAbsent(pid, () => []).add(d);
            }
            final rows = <Widget>[];
            for (final d in top) {
              rows.add(_tile(d));
              for (final r in repliesOf[d.id] ?? const []) {
                rows.add(_tile(r, isReply: true));
              }
            }
            // Orphan replies whose parent was deleted.
            final topIds = top.map((d) => d.id).toSet();
            for (final d in all) {
              final pid = (d.data()['parentId'] ?? '').toString();
              if (pid.isNotEmpty && !topIds.contains(pid)) {
                rows.add(_tile(d, isReply: true));
              }
            }
            return ListView(
                padding: const EdgeInsets.all(14), children: rows);
          },
        ),
      ),
      if (replyTo != null)
        Container(
          margin: const EdgeInsets.fromLTRB(14, 4, 14, 0),
          padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
          decoration: BoxDecoration(
              color: card, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            const Icon(CupertinoIcons.reply, color: purple, size: 17),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                 'Replying to @${replyTo!.data()['username'] ?? ''}: ${(replyTo!.data()['text'] ?? '').toString()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: textDim, fontSize: 13)),
            ),
            IconButton(
              icon: const Icon(CupertinoIcons.xmark,
                  color: textDim, size: 17),
              onPressed: () => setState(() => replyTo = null),
            ),
          ]),
        ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
          child: Row(children: [
            Avatar(user: widget.me, size: 38),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: textC,
                style: const TextStyle(color: textMain),
                decoration: InputDecoration(
                  hintText: replyTo != null
                      ? 'Add a reply...'
                      : 'Add a comment...',
                  hintStyle: const TextStyle(color: textDim),
                  filled: true,
                  fillColor: card,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none),
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            TextButton(
              onPressed: _send,
              child: const Text('Post',
                  style: TextStyle(
                      color: purple, fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _body();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Comments',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: _body(),
    );
  }
}

/// Explore: user search on top, posts grid below.
class ExplorePage extends StatefulWidget {
  final AppUser me;
  const ExplorePage({super.key, required this.me});
  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    return SafeArea(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const PageHeader(title: 'Explore'),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
          child: TextField(
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            style: const TextStyle(color: textMain),
            decoration:
                inputDeco('Search people or #hashtag', CupertinoIcons.search),
          ),
        ),
        Expanded(
          child: query.startsWith('#') && query.length > 1
              ? PostGrid(me: me, hashtag: query.substring(1))
              : query.isNotEmpty
              ? StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: usersStream(),
                  builder: (context, snap) {
                    final users = (snap.data?.docs ?? [])
                       .map(AppUser.fromDoc)
                       .where((u) =>
                            u.uid != me.uid &&
                            !u.banned &&
                            (u.name.toLowerCase().contains(query) ||
                                u.username.toLowerCase().contains(query)))
                       .take(30)
                       .toList();
                    if (users.isEmpty) {
                      return const EmptyState(
                          icon: CupertinoIcons.search,
                          title: 'No users found');
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: users.length,
                      itemBuilder: (context, i) => ListTile(
                        leading: Avatar(user: users[i], size: 52),
                        title: NameWithBadge(user: users[i], fontSize: 16),
                        subtitle: Text('@${users[i].username}',
                            style: const TextStyle(color: textDim)),
                        trailing: IconButton(
                          icon: const Icon(CupertinoIcons.chat_bubble_2,
                              color: purple),
                          onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      ChatPage(me: me, other: users[i]))),
                        ),
                        onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => UserProfilePage(
                                    me: me, other: users[i]))),
                      ),
                    );
                  },
                )
              : Column(children: [
                  SuggestedUsers(me: me),
                  Expanded(child: PostGrid(me: me)),
                ]),
        ),
      ]),
    );
  }
}


/// Suggested people row for Explore (recently active first).
class SuggestedUsers extends StatelessWidget {
  final AppUser me;
  const SuggestedUsers({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: usersStream(),
      builder: (context, snap) {
        var users = (snap.data?.docs ?? [])
           .map(AppUser.fromDoc)
           .where((u) => u.uid != me.uid && !u.banned && !hiddenFromMe(u.uid))
           .toList()
         ..sort((a, b) {
            if (a.online != b.online) return a.online ? -1 : 1;
            return (b.lastSeen?.millisecondsSinceEpoch ?? 0)
               .compareTo(a.lastSeen?.millisecondsSinceEpoch ?? 0);
          });
        users = users.take(12).toList();
        if (users.isEmpty) return const SizedBox.shrink();
        return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 2, 20, 8),
                child: Text('Suggested for you',
                    style: TextStyle(
                        color: textMain,
                        fontSize: 16,
                        fontWeight: FontWeight.w800)),
              ),
              SizedBox(
                height: 118,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  children: [
                    for (final u in users)
                      GestureDetector(
                        onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) =>
                                    UserProfilePage(me: me, other: u))),
                        child: Container(
                          width: 104,
                          margin: const EdgeInsets.only(right: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: card,
                            borderRadius: BorderRadius.circular(20),
                            border:
                                Border.all(color: const Color(0xFF232B4D)),
                          ),
                          child: Column(children: [
                            Avatar(user: u, size: 46),
                            const SizedBox(height: 7),
                            Text(u.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: textMain,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700)),
                            ValueListenableBuilder<Set<String>>(
                              valueListenable: blockedEitherUids,
                              builder: (context, blocked, _) {
                                final active = u.online &&
                                    !blocked.contains(u.uid);
                                return Text(
                                    active
                                        ? 'Active now'
                                        : '@${u.username}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: active
                                            ? const Color(0xFF22C55E)
                                            : textDim,
                                        fontSize: 11));
                              },
                            ),
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ]);
      },
    );
  }
}

/// 3-column posts grid; [uid] null = all posts (explore).
class PostGrid extends StatelessWidget {
  final AppUser me;
  final String? uid;
  final String? hashtag;
  const PostGrid({super.key, required this.me, this.uid, this.hashtag});

  @override
  Widget build(BuildContext context) {
    // Profile grid: bounded own-posts query (30) merged with accepted
    // collab posts (30), instead of streaming every post. Explore /
    // hashtag grids share the capped postsStream() with feed + reels.
    if (uid != null && hashtag == null) {
      return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
            .collection('posts')
            .where('uid', isEqualTo: uid)
            .limit(30)
            .snapshots(),
        builder: (context, ownSnap) =>
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db
              .collection('posts')
              .where('collabUid', isEqualTo: uid)
              .where('collabStatus', isEqualTo: 'accepted')
              .limit(30)
              .snapshots(),
          builder: (context, collabSnap) {
            final seen = <String>{};
            final merged = <QueryDocumentSnapshot<Map<String, dynamic>>>[
              for (final d in [
                ...(ownSnap.data?.docs ?? []),
                ...(collabSnap.data?.docs ?? []),
              ])
                if (seen.add(d.id)) d,
            ];
            return _grid(context, merged);
          },
        ),
      );
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: postsStream(),
      builder: (context, snap) => _grid(context, [...(snap.data?.docs ?? [])]),
    );
  }

  Widget _grid(BuildContext context,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> allDocs) {
        var docs = [...allDocs];
        if (hashtag != null) {
          docs = docs
             .where((d) =>
                  List<String>.from(d.data()['tags'] ?? const [])
                     .contains(hashtag) &&
                  d.data()['archived'] != true &&
                  !isScheduledFuture(d.data()) &&
                  !(d.data()['isPrivateOwner'] == true &&
                      d.data()['uid'] != me.uid &&
                      !me.isAdmin))
             .toList();
        } else if (uid != null) {
          docs = docs
             .where((d) =>
                  d.data()['uid'] == uid ||
                  (d.data()['collabUid'] == uid &&
                      d.data()['collabStatus'] == 'accepted'))
             .toList();
          if (uid != me.uid) {
            docs = docs.where((d) => !isScheduledFuture(d.data())).toList();
          }
          // Own profile grid keeps archived posts (so they can be
          // unarchived); other profiles hide them.
          if (uid != me.uid) {
            docs = docs.where((d) => d.data()['archived'] != true).toList();
          }
        } else {
          docs = docs
             .where((d) =>
                  d.data()['archived'] != true &&
                  !isScheduledFuture(d.data()) &&
                  !(d.data()['isPrivateOwner'] == true &&
                      d.data()['uid'] != me.uid &&
                      !me.isAdmin))
             .toList();
        }
        docs.sort((a, b) =>
            ((b.data()['createdAt'] as Timestamp?)?.millisecondsSinceEpoch ??
                    0)
               .compareTo(
                    (a.data()['createdAt'] as Timestamp?)
                            ?.millisecondsSinceEpoch ??
                        0));
        if (uid != null && docs.length > 30) docs = docs.sublist(0, 30);
        if (docs.isEmpty) {
          return const EmptyState(
              icon: CupertinoIcons.photo_on_rectangle,
              title: 'No posts yet');
        }
        return GridView.builder(
          padding: const EdgeInsets.all(2),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3, crossAxisSpacing: 2, mainAxisSpacing: 2),
          itemCount: docs.length,
          itemBuilder: (context, i) {
            final d = docs[i].data();
            final isVideo = d['type'] == 'video';
            return GestureDetector(
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) =>
                          PostDetailPage(me: me, doc: docs[i]))),
              child: Stack(fit: StackFit.expand, children: [
                isVideo
                    ? Container(
                        color: card2,
                        child: const Icon(
                            CupertinoIcons.play_rectangle_fill,
                            color: Colors.white70,
                            size: 34))
                    : Image.network((d['mediaUrl'] ?? '').toString(),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                            color: card2,
                            child: const Icon(CupertinoIcons.photo,
                                color: textDim))),
                if (isVideo)
                  const Positioned(
                    top: 6,
                    right: 6,
                    child: Icon(CupertinoIcons.videocam_fill,
                        color: Colors.white, size: 16),
                  ),
                if (d['type'] == 'carousel')
                  const Positioned(
                    top: 6,
                    right: 6,
                    child: Icon(CupertinoIcons.square_stack_3d_up_fill,
                        color: Colors.white, size: 16),
                  ),
              ]),
            );
          },
        );
  }
}

class PostDetailPage extends StatelessWidget {
  final AppUser me;
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final bool openComments;
  final String highlightCommentId;
  const PostDetailPage(
      {super.key,
      required this.me,
      required this.doc,
      this.openComments = false,
      this.highlightCommentId = ''});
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
        title: const Text('Post',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: doc.reference.snapshots(),
        builder: (context, snap) {
          if (!snap.hasData || !snap.data!.exists) {
            return const EmptyState(
                icon: CupertinoIcons.photo, title: 'Post not available');
          }
          final live = snap.data!;
          return ListView(children: [
            PostCard(me: me, doc: _LivePostDoc(live)),
            if (openComments)
              SizedBox(
                height: 560,
                child: CommentsPage(
                    me: me,
                    postDoc: _LivePostDoc(live),
                    embedded: true,
                    highlightCommentId: highlightCommentId),
              ),
          ]);
        },
      ),
    );
  }
}

// Adapter so PostCard can render a live document snapshot.
class _LivePostDoc
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  final DocumentSnapshot<Map<String, dynamic>> _doc;
  _LivePostDoc(this._doc);
  @override
  Map<String, dynamic> data() => _doc.data() ?? <String, dynamic>{};
  @override
  String get id => _doc.id;
  @override
  DocumentReference<Map<String, dynamic>> get reference => _doc.reference;
  @override
  bool get exists => _doc.exists;
  @override
  SnapshotMetadata get metadata => _doc.metadata;
  @override
  dynamic get(Object field) => _doc.get(field);
  @override
  dynamic operator [](Object field) => _doc[field];
}

/// Reels: vertical paging video feed from video posts.
class ReelsPage extends StatelessWidget {
  final AppUser me;
  const ReelsPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: postsStream(),
        builder: (context, snap) {
          final docs = (snap.data?.docs ?? [])
             .where((d) =>
                  d.data()['type'] == 'video' &&
                  d.data()['archived'] != true &&
                  !isScheduledFuture(d.data()) &&
                  !(d.data()['isPrivateOwner'] == true &&
                      d.data()['uid'] != me.uid &&
                      !me.isAdmin))
             .toList()
           ..sort((a, b) =>
                ((b.data()['createdAt'] as Timestamp?)
                            ?.millisecondsSinceEpoch ??
                        0)
                   .compareTo((a.data()['createdAt'] as Timestamp?)
                            ?.millisecondsSinceEpoch ??
                        0));
          if (docs.isEmpty) {
            return Stack(children: [
              const EmptyState(
                  icon: CupertinoIcons.play_rectangle,
                  title: 'No reels yet',
                  subtitle: 'Post a video and it will appear here.'),
              SafeArea(
                child: IconButton(
                  icon:
                      const Icon(CupertinoIcons.back, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ]);
          }
          return PageView.builder(
            scrollDirection: Axis.vertical,
            itemCount: docs.length,
            itemBuilder: (context, i) => _ReelItem(me: me, doc: docs[i]),
          );
        },
      ),
    );
  }
}

class _ReelItem extends StatelessWidget {
  final AppUser me;
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  const _ReelItem({required this.me, required this.doc});
  @override
  Widget build(BuildContext context) {
    final d = doc.data();
    final likes = List<String>.from(d['likes'] ?? const []);
    final liked = likes.contains(me.uid);
    return Stack(fit: StackFit.expand, children: [
      _InlineVideo(url: (d['mediaUrl'] ?? '').toString()),
      SafeArea(
        child: Align(
          alignment: Alignment.topLeft,
          child: IconButton(
            icon: const Icon(CupertinoIcons.back, color: Colors.white),
            onPressed: () => Navigator.pop(context),
          ),
        ),
      ),
      Positioned(
        left: 16,
        right: 84,
        bottom: 28,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('@${d['username'] ?? ''}',
              style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 16)),
          if ((d['caption'] ?? '').toString().isNotEmpty)...[
            const SizedBox(height: 6),
            Text(d['caption'].toString(),
                style: const TextStyle(color: Colors.white, height: 1.35)),
          ],
          if ((d['musicTitle'] ?? '').toString().isNotEmpty)...[
            const SizedBox(height: 8),
            GestureDetector(
              onTap: () async {
                final url = (d['musicUrl'] ?? '').toString();
                if (url.isNotEmpty) {
                  await launchUrl(Uri.parse(url),
                      mode: LaunchMode.externalApplication);
                }
              },
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(CupertinoIcons.music_note_2,
                    color: Color(0xFFEC4899), size: 17),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(d['musicTitle'].toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ],
        ]),
      ),
      Positioned(
        right: 14,
        bottom: 28,
        child: Column(children: [
          IconButton(
            icon: Icon(
                liked ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                color: liked ? const Color(0xFFEC4899) : Colors.white,
                size: 32),
            onPressed: () async {
              await doc.reference.update({
               'likes': liked
                    ? FieldValue.arrayRemove([me.uid])
                    : FieldValue.arrayUnion([me.uid])
              });
              if (!liked && d['uid'] != me.uid) {
                await createNotification(
                  from: me,
                  toUid: d['uid'].toString(),
                  type: 'post_like',
                  text: '${me.name} liked your reel',
                  targetId: doc.id,
                  postId: doc.id,
                );
              }
            },
          ),
          Text('${likes.length}',
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          IconButton(
            icon: const Icon(CupertinoIcons.chat_bubble,
                color: Colors.white, size: 30),
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => CommentsPage(me: me, postDoc: doc))),
          ),
          Text('${(d['commentsCount'] as num?)?.toInt() ?? 0}',
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          IconButton(
            icon: const Icon(CupertinoIcons.flag,
                color: Colors.white, size: 26),
            onPressed: () => reportContent(context, me,
                type: 'post',
                targetId: doc.id,
                targetUid: d['uid'].toString(),
                targetPath: 'posts/${doc.id}',
                preview: (d['caption'] ?? '').toString()),
          ),
        ]),
      ),
    ]);
  }
}

/// Saved posts page (own profile).
class SavedPostsPage extends StatelessWidget {
  final AppUser me;
  const SavedPostsPage({super.key, required this.me});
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
        title: const Text('Saved',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream:
            db
                .collection('saves')
                .where('uid', isEqualTo: me.uid)
                .limit(100)
                .snapshots(),
        builder: (context, ss) {
          final ids = <String>{
            for (final d in ss.data?.docs ?? [])
              (d.data()['postId'] ?? '').toString()
          };
          if (ids.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.bookmark,
                title: 'Nothing saved yet',
                subtitle: 'Tap the bookmark on a post to save it here.');
          }
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: postsStream(),
            builder: (context, ps) {
              final docs = (ps.data?.docs ?? [])
                 .where((d) => ids.contains(d.id))
                 .toList();
              return ListView.builder(
                padding: const EdgeInsets.only(bottom: 20),
                itemCount: docs.length,
                itemBuilder: (context, i) =>
                    PostCard(me: me, doc: docs[i]),
              );
            },
          );
        },
      ),
    );
  }
}

/// Story highlights row for a profile (stories marked highlight=true).
class HighlightsRow extends StatelessWidget {
  final AppUser me;
  final String uid;
  const HighlightsRow({super.key, required this.me, required this.uid});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db
          .collection('stories')
          .where('uid', isEqualTo: uid)
          .where('highlight', isEqualTo: true)
          .limit(30)
          .snapshots(),
      builder: (context, snap) {
        final docs = (snap.data?.docs ?? [])
           .where((d) => d.data()['highlight'] == true)
           .toList()
         ..sort((a, b) =>
              ((a.data()['createdAt'] as Timestamp?)?.millisecondsSinceEpoch ??
                      0)
                 .compareTo((b.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0));
        if (docs.isEmpty) return const SizedBox.shrink();
        return SizedBox(
          height: 92,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            children: [
              for (var i = 0; i < docs.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: GestureDetector(
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => StoryViewerPage(
                                me: me, stories: docs.sublist(i)))),
                    child: Column(children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: purple, width: 2)),
                        child: CircleAvatar(
                          radius: 28,
                          backgroundColor: card2,
                          backgroundImage:
                              docs[i].data()['type'] != 'video' &&
                                      (docs[i].data()['mediaUrl'] ??
                                              docs[i].data()['imageUrl'] ??
                                             '')
                                         .toString()
                                         .isNotEmpty
                                  ? NetworkImage((docs[i].data()['mediaUrl'] ??
                                          docs[i].data()['imageUrl'])
                                     .toString())
                                  : null,
                          child: docs[i].data()['type'] == 'video'
                              ? const Icon(CupertinoIcons.play_fill,
                                  color: Colors.white)
                              : null,
                        ),
                      ),
                      const SizedBox(height: 5),
                      const Text('Highlight',
                          style: TextStyle(color: textDim, fontSize: 11)),
                    ]),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Post count stat (profile). Count-only: aggregation queries via
/// countOf() instead of streaming every post; a display override
/// skips the query entirely. Future is cached in State so rebuilds
/// do not re-run the aggregation.
class PostCountStat extends StatefulWidget {
  final String uid;
  final int overrideCount;
  const PostCountStat({super.key, required this.uid, this.overrideCount = -1});
  @override
  State<PostCountStat> createState() => _PostCountStatState();
}

class _PostCountStatState extends State<PostCountStat> {
  late Future<int> _count;

  Future<int> _load() async {
    final own =
        await countOf(db.collection('posts').where('uid', isEqualTo: widget.uid));
    final collab = await countOf(db
        .collection('posts')
        .where('collabUid', isEqualTo: widget.uid)
        .where('collabStatus', isEqualTo: 'accepted'));
    return own + collab;
  }

  @override
  void initState() {
    super.initState();
    // Display override shown as-is: no aggregation query at all.
    _count = widget.overrideCount >= 0 ? Future.value(0) : _load();
  }

  @override
  void didUpdateWidget(PostCountStat old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid && widget.overrideCount < 0) _count = _load();
  }

  @override
  Widget build(BuildContext context) {
    Widget col(String value) => Column(children: [
          Text(value,
              style: const TextStyle(
                  color: textMain, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          const Text('Posts',
              style: TextStyle(color: textDim, fontSize: 12.5)),
        ]);
    if (widget.overrideCount >= 0) {
      return col(formatCount(widget.overrideCount));
    }
    return FutureBuilder<int>(
      future: _count,
      builder: (context, snap) => col('${snap.data ?? 0}'),
    );
  }
}

/// Mutual friends label between me and another user.
class MutualFriendsLabel extends StatelessWidget {
  final AppUser me;
  final AppUser other;
  const MutualFriendsLabel({super.key, required this.me, required this.other});
  @override
  Widget build(BuildContext context) {
    if (me.uid == other.uid) return const SizedBox.shrink();
    if (other.isPrivate && !me.isAdmin) {
      return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: db.collection('follows').doc('${me.uid}_${other.uid}').snapshots(),
        builder: (context, fs) => (fs.data?.exists ?? false)
            ? _label()
            : const SizedBox.shrink(),
      );
    }
    return _label();
  }

  Widget _label() {
    Stream<Set<String>> friendsOf(String uid) => db
       .collection('friendships')
       .where('users', arrayContains: uid)
       .limit(100)
       .snapshots()
       .map((snap) => <String>{
              for (final d in snap.docs)
               ...(List<String>.from(d.data()['users'] ?? const [])
                   .where((x) => x != uid)),
            });
    return StreamBuilder<Set<String>>(
      stream: friendsOf(me.uid),
      builder: (context, a) => StreamBuilder<Set<String>>(
        stream: friendsOf(other.uid),
        builder: (context, b) {
          final mutual =
              (a.data ?? const <String>{}).intersection(b.data ?? const {});
          if (mutual.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
               '${mutual.length} mutual friend${mutual.length == 1 ? '' : 's'}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: textDim, fontSize: 13)),
          );
        },
      ),
    );
  }
}
