part of 'main.dart';

// ---------------------------------------------------------------------------
// Social: counts, profile song, relationship buttons, friends, user profile
// ---------------------------------------------------------------------------

class CountsRow extends StatelessWidget {
  final String uid;
  final AppUser me;
  final AppUser? owner;
  const CountsRow({super.key, required this.uid, required this.me, this.owner});

  Widget _count(BuildContext context, String label,
      Query<Map<String, dynamic>> countQuery,
      Stream<List<String>> ids,
      {required bool hideCount, required bool canOpen, int overrideCount = -1}) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (!canOpen) {
            showToast(context, 'This list is private');
            return;
          }
          Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) =>
                    UserListPage(title: label, me: me, idsStream: ids)),
          );
        },
        child: hideCount
            ? Column(children: [
                const Icon(CupertinoIcons.lock_fill,
                    color: textDim, size: 19),
                const SizedBox(height: 2),
                Text(label,
                    style: const TextStyle(color: textDim, fontSize: 12.5)),
              ])
            : _CountValue(
                // Keyed by profile+label so a different profile gets a
                // fresh aggregation; override skips the query entirely.
                key: ValueKey('count-$uid-$label'),
                label: label,
                query: countQuery,
                overrideCount: overrideCount,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AppUser?>(
      stream: userStream(uid),
      builder: (context, us) {
        final o = us.data ?? owner;
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: db.collection('follows').doc('${me.uid}_$uid').snapshots(),
          builder: (context, fs) {
            final iFollow = fs.data?.exists ?? false;
            final isSelf = me.uid == uid;
            final locked =
                o != null && o.isPrivate && !isSelf && !me.isAdmin && !iFollow;
            final vis = o?.listVisibility ?? 'everyone';
            final canOpenList = isSelf ||
                me.isAdmin ||
                (!locked &&
                    (vis == 'everyone' || (vis == 'followers' && iFollow)));
            return Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: const Color(0xFF232B4D))),
              child: Row(
                children: [
                  Expanded(
                      child: locked
                          ? const Column(children: [
                              Icon(CupertinoIcons.lock_fill,
                                  color: textDim, size: 19),
                              SizedBox(height: 2),
                              Text('Posts',
                                  style: TextStyle(
                                      color: textDim, fontSize: 12.5)),
                            ])
                          : PostCountStat(
                              uid: uid,
                              overrideCount: o?.displayPosts ?? -1)),
                  _count(
                      context,
                      'Friends',
                      db
                          .collection('friendships')
                          .where('users', arrayContains: uid),
                      db
                          .collection('friendships')
                          .where('users', arrayContains: uid)
                          .limit(100)
                          .snapshots()
                          .map((snap) => <String>[
                                for (final d in snap.docs)
                                  ...(List<String>.from(
                                          d.data()['users'] ?? const [])
                                      .where((x) => x != uid)),
                              ]),
                      hideCount: locked,
                      canOpen: canOpenList),
                  _count(
                      context,
                      'Followers',
                      db
                          .collection('follows')
                          .where('followingUid', isEqualTo: uid),
                      db
                          .collection('follows')
                          .where('followingUid', isEqualTo: uid)
                          .limit(100)
                          .snapshots()
                          .map((snap) => <String>[
                                for (final d in snap.docs)
                                  d.data()['followerUid'].toString()
                              ]),
                      hideCount: locked,
                      canOpen: canOpenList,
                      overrideCount: o?.displayFollowers ?? -1),
                  _count(
                      context,
                      'Following',
                      db
                          .collection('follows')
                          .where('followerUid', isEqualTo: uid),
                      db
                          .collection('follows')
                          .where('followerUid', isEqualTo: uid)
                          .limit(100)
                          .snapshots()
                          .map((snap) => <String>[
                                for (final d in snap.docs)
                                  d.data()['followingUid'].toString()
                              ]),
                      hideCount: locked,
                      canOpen: canOpenList,
                      overrideCount: o?.displayFollowing ?? -1),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// Profile count via countOf() aggregation (no docs streamed).
/// Future cached in State so rebuilds do not re-run it.
class _CountValue extends StatefulWidget {
  final String label;
  final Query<Map<String, dynamic>> query;
  final int overrideCount;
  const _CountValue(
      {super.key,
      required this.label,
      required this.query,
      this.overrideCount = -1});
  @override
  State<_CountValue> createState() => _CountValueState();
}

class _CountValueState extends State<_CountValue> {
  late final Future<int> _count = countOf(widget.query);

  @override
  Widget build(BuildContext context) {
    Widget col(String value) => Column(children: [
          Text(value,
              style: const TextStyle(
                  color: textMain, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(widget.label,
              style: const TextStyle(color: textDim, fontSize: 12.5)),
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
      if (context.mounted) showToast(context, 'Song link copied');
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
    return BlockedGate(
      me: me.uid,
      other: other.uid,
      builder: (iBlocked, theyBlocked) {
        if (iBlocked || theyBlocked) {
          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                color: card, borderRadius: BorderRadius.circular(18)),
            child: Row(children: [
              const Icon(CupertinoIcons.nosign,
                  color: Color(0xFFFF6B6B), size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                    iBlocked
                        ? 'You blocked ${other.name}.'
                        : 'This user is unavailable.',
                    style: const TextStyle(color: textDim)),
              ),
              if (iBlocked)
                TextButton(
                  onPressed: () => unblockUser(me.uid, other.uid),
                  child: const Text('Unblock',
                      style: TextStyle(
                          color: purple, fontWeight: FontWeight.w700)),
                ),
            ]),
          );
        }
        return _buttons(context);
      },
    );
  }

  Widget _buttons(BuildContext context) {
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
                                         'Remove ${other.name} from your friends?',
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
                                      await acceptFriendRequest(me, other);
                                      if (context.mounted) {
                                        showToast(context,
                                           'You are now friends ');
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
                                      await sendFriendRequest(me, other);
                                      if (context.mounted) {
                                        showToast(
                                            context, 'Friend request sent');
                                      }
                                    },
                                  ),
                                const SizedBox(width: 10),
                                StreamBuilder<
                                    DocumentSnapshot<Map<String, dynamic>>>(
                                  stream: db
                                     .collection('followRequests')
                                     .doc('${me.uid}_${other.uid}')
                                     .snapshots(),
                                  builder: (context, fr) {
                                    final requested =
                                        fr.data?.exists ?? false;
                                    return _ActionButton(
                                      label: following
                                          ? 'Following'
                                          : requested
                                              ? 'Requested'
                                              : 'Follow',
                                      icon: following || requested
                                          ? CupertinoIcons.checkmark
                                          : CupertinoIcons.plus,
                                      onTap: () async {
                                        if (following) {
                                          await unfollowUser(
                                              me.uid, other.uid);
                                        } else if (requested) {
                                          await db
                                             .collection('followRequests')
                                             .doc('${me.uid}_${other.uid}')
                                             .delete();
                                        } else {
                                          await followUser(me, other);
                                          if (context.mounted &&
                                              other.isPrivate) {
                                            showToast(context,
                                               'Follow request sent ');
                                          }
                                        }
                                      },
                                    );
                                  },
                                ),
                              ],
                            ),
                            if (incoming && !isFriend)...[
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
                            if (isFriend)...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  _ActionButton(
                                    label: isClose
                                        ? 'Close friend '
                                        : 'Add to close friends',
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
                                                ? 'Removed from close friends'
                                                : 'Added to close friends ');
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
  static final Set<String> _viewCounted = {};

  @override
  Widget build(BuildContext context) {
    if (hiddenFromMe(other.uid) && !me.isAdmin) {
      return const AccountNotFoundPage();
    }
    if (me.uid != other.uid && !_viewCounted.contains(other.uid)) {
      _viewCounted.add(other.uid);
      db.collection('users').doc(other.uid).update(
          {'profileViews': FieldValue.increment(1)}).catchError((_) {});
    }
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
              Center(child: GestureDetector(onTap: u.photoUrl.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => ImageViewerPage(url: u.photoUrl))), child: Avatar(user: u, size: 104))),
              const SizedBox(height: 16),
              Center(child: NameWithBadge(user: u, fontSize: 23)),
              const SizedBox(height: 5),
              Center(
                  child: ValueListenableBuilder<Set<String>>(
                valueListenable: blockedEitherUids,
                builder: (context, blocked, _) => Text(
                    blocked.contains(u.uid)
                        ? '@${u.username}'
                        : '@${u.username} • ${lastSeenLabel(u)}',
                    style: const TextStyle(color: textDim, fontSize: 14)),
              )),
              if (u.bio.isNotEmpty)...[
                const SizedBox(height: 10),
                Center(
                    child: Text(u.bio,
                        textAlign: TextAlign.center,
                        style:
                            const TextStyle(color: textMain, height: 1.45))),
              ],
              if (u.birthday.isNotEmpty)...[
                const SizedBox(height: 8),
                Center(
                    child: Text(' Birthday: ${u.birthday}',
                        style: const TextStyle(color: textDim))),
              ],
              if (u.profileLink.isNotEmpty)...[
                const SizedBox(height: 6),
                Center(
                  child: GestureDetector(
                    onTap: () => launchUrl(
                        Uri.parse(u.profileLink.startsWith('http')
                            ? u.profileLink
                            : 'https://${u.profileLink}'),
                        mode: LaunchMode.externalApplication),
                    child: Text(' ${u.profileLink}',
                        style: TextStyle(
                            color: accentColors.$1,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
              MutualFriendsLabel(me: me, other: u),
              const SizedBox(height: 22),
              CountsRow(uid: u.uid, me: me, owner: u),
              StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: db
                    .collection('follows')
                    .doc('${me.uid}_${u.uid}')
                    .snapshots(),
                builder: (context, fs) {
                  final locked = u.isPrivate &&
                      me.uid != u.uid &&
                      !me.isAdmin &&
                      !(fs.data?.exists ?? false);
                  if (locked) return const SizedBox.shrink();
                  return Column(children: [
                    HighlightsRow(me: me, uid: u.uid),
                    if (u.songTitle.isNotEmpty || u.songUrl.isNotEmpty)...[
                      const SizedBox(height: 16),
                      SongCard(user: u),
                    ],
                  ]);
                },
              ),
              const SizedBox(height: 18),
              RelationshipButtons(me: me, other: u),
              const SizedBox(height: 12),
              GradientButton(
                label: 'Message',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ChatPage(me: me, other: u)),
                ),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () => startAudioCall(context, me, u),
                child: Container(
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: purple)),
                  child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(CupertinoIcons.phone_fill,
                            color: purple, size: 20),
                        SizedBox(width: 9),
                        Text('Audio call',
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700,
                                fontSize: 15.5)),
                      ]),
                ),
              ),
              const SizedBox(height: 12),
              BlockedGate(
                me: me.uid,
                other: u.uid,
                builder: (iBlocked, theyBlocked) => GestureDetector(
                  onTap: () async {
                    if (iBlocked) {
                      await unblockUser(me.uid, u.uid);
                      if (context.mounted) {
                        showToast(context, '${u.name} unblocked');
                      }
                    } else {
                      final ok = await confirmDialog(
                          context,
                         'Block ${u.name}?',
                         'They will not be able to message you or see your stories.',
                          action: 'Block',
                          destructive: true);
                      if (ok) {
                        await blockUser(me.uid, u.uid);
                        if (context.mounted) {
                          showToast(context, '${u.name} blocked');
                        }
                      }
                    }
                  },
                  child: Container(
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                        color: card,
                        borderRadius: BorderRadius.circular(18),
                        border:
                            Border.all(color: const Color(0xFF232B4D))),
                    child: Text(iBlocked ? 'Unblock user' : 'Block user',
                        style: const TextStyle(
                            color: Color(0xFFFF6B6B),
                            fontWeight: FontWeight.w700,
                            fontSize: 15.5)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: () => reportContent(context, me,
                    type: 'user',
                    targetId: u.uid,
                    targetUid: u.uid,
                    preview: '@${u.username}'),
                child: Container(
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFF232B4D))),
                  child: const Text('Report user',
                      style: TextStyle(
                          color: Color(0xFFFF6B6B),
                          fontWeight: FontWeight.w700,
                          fontSize: 15.5)),
                ),
              ),
              const SizedBox(height: 22),
              const Text('Posts',
                  style: TextStyle(
                      color: textMain,
                      fontSize: 18,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              if (u.isPrivate && !me.isAdmin)
                StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: db
                     .collection('follows')
                     .doc('${me.uid}_${u.uid}')
                     .snapshots(),
                  builder: (context, fs) {
                    final following = fs.data?.exists ?? false;
                    if (following) {
                      return SizedBox(
                          height: 420, child: PostGrid(me: me, uid: u.uid));
                    }
                    return Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                          color: card,
                          borderRadius: BorderRadius.circular(22)),
                      child: const Column(children: [
                        Icon(CupertinoIcons.lock_fill,
                            color: textDim, size: 44),
                        SizedBox(height: 12),
                        Text('This account is private ',
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w800,
                                fontSize: 17)),
                        SizedBox(height: 6),
                        Text(
                           'Follow this account to see their posts and stories.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: textDim, height: 1.45)),
                      ]),
                    );
                  },
                )
              else
                SizedBox(height: 420, child: PostGrid(me: me, uid: u.uid)),
            ],
          );
        },
      ),
    );
  }
}
