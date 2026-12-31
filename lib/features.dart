part of 'main.dart';

class FriendsPage extends StatelessWidget {
  final AppUser me;
  const FriendsPage({super.key, required this.me});

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
        child: Text(title,
            style: TextStyle(
                color: textMain, fontSize: 18, fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: usersStream(),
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
                  style: TextStyle(color: textDim)),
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
              FollowRequestsSection(me: me),
              // Incoming requests
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: friendRequestsStream(me.uid),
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
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
                        child: Row(children: [
                          Text('Friend requests (${docs.length})',
                              style: TextStyle(
                                  color: textMain,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800)),
                          const SizedBox(width: 8),
                          CountDot(count: docs.length),
                        ]),
                      ),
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
                                              style: TextStyle(
                                                  color: textDim,
                                                  fontSize: 12.5)),
                                          Text(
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
                                             'You are now friends ');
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
                                        child: Text('Decline',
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
                   .limit(50)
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
                   .limit(100)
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
                       .limit(100)
                       .snapshots(),
                    builder: (context, csnap) {
                      final closeIds = <String>{
                        for (final d in csnap.data?.docs ?? [])
                          d.data()['friendUid'].toString()
                      }.intersection(friendIds.toSet());
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (closeIds.isNotEmpty)...[
                            _section('Close friends '),
                            for (final id in closeIds)
                              tile(id, [
                                act(CupertinoIcons.heart_fill,
                                    const Color(0xFF34D399),
                                    () => setCloseFriend(me.uid, id, false)),
                              ]),
                          ],
                          _section('All friends (${friendIds.length})'),
                          if (friendIds.isEmpty)
                            Padding(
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

Future<String> uploadBytes(List<int> bytes, String mime,
    {void Function(double progress)? onProgress}) async {
  http.StreamedResponse streamed;
  try {
    final req = http.StreamedRequest('POST', Uri.parse(r2UploadEndpoint));
    req.headers['content-type'] = mime;
    req.contentLength = bytes.length;
    const chunk = 64 * 1024;
    var sent = 0;
    onProgress?.call(0);
    final sendFuture = req.send();
    for (var i = 0; i < bytes.length; i += chunk) {
      final end = i + chunk > bytes.length ? bytes.length : i + chunk;
      req.sink.add(bytes.sublist(i, end));
      sent = end;
      onProgress?.call(bytes.isEmpty ? 1 : sent / bytes.length);
      // Yield so the progress dialog can repaint between chunks.
      await Future<void>.delayed(Duration.zero);
    }
    req.sink.close();
    streamed = await sendFuture.timeout(const Duration(seconds: 120));
  } catch (_) {
    throw Exception('Upload failed. Check your connection and try again.');
  }
  final res = await http.Response.fromStream(streamed);
  if (res.statusCode != 200) {
    throw Exception('Upload failed (${res.statusCode})');
  }
  onProgress?.call(1);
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
              style: TextStyle(
                  color: textMain,
                  fontSize: 17,
                  fontWeight: FontWeight.w700)),
          if (subtitle.isNotEmpty)...[
            const SizedBox(height: 6),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(color: textDim, height: 1.5)),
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
  double speed = 1.0;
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
          decoration: BoxDecoration(
              color: widget.mine
                  ? Colors.white24
                  : purple.withValues(alpha: 0.16),
              shape: BoxShape.circle),
          child: Icon(playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
              color: widget.mine ? Colors.white : purple2, size: 19),
        ),
      ),
      const SizedBox(width: 10),
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (var i = 0; i < 24; i++)
              Container(
                width: 3.5,
                height: 8 + ((i * 37 + widget.durationSec * 13) % 17),
                margin: const EdgeInsets.symmetric(horizontal: 1.1),
                decoration: BoxDecoration(
                  color: (i / 24) <= frac
                      ? (widget.mine ? Colors.white : purple2)
                      : (widget.mine
                          ? Colors.white38
                          : purple.withValues(alpha: 0.30)),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
          ],
        ),
        const SizedBox(height: 5),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(
             '${durationLabel(pos.inSeconds)} / ${durationLabel(total.inSeconds)}',
              style: TextStyle(
                  color: widget.mine ? Colors.white70 : textDim,
                  fontSize: 11.5)),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: () async {
              speed = speed >= 2 ? 1.0 : speed + 0.5;
              await player.setPlaybackRate(speed);
              if (mounted) setState(() {});
            },
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                  color: widget.mine
                      ? Colors.white24
                      : purple.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10)),
              child: Text('${speed}x',
                  style: TextStyle(
                      color: widget.mine ? Colors.white : purple2,
                      fontSize: 11,
                      fontWeight: FontWeight.w800)),
            ),
          ),
        ]),
      ]),
    ]);
  }
}

/// Instagram-style voice button:
///  - Press & hold to record (waveform + timer), release to send.
///  - Slide up while holding to LOCK hands-free, then tap send/cancel.
///  - Slide left while holding to cancel.
///  - Quick tap also starts recording (tap again to send) as fallback.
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
  bool locked = false;
  bool cancelArmed = false;
  bool _holdMode = false;
  DateTime? startedAt;
  Timer? ticker;
  Timer? waveTicker;
  int elapsed = 0;
  double dragX = 0;
  double dragY = 0;
  final List<double> wave = List.filled(14, 0.25);

  @override
  void dispose() {
    ticker?.cancel();
    waveTicker?.cancel();
    recorder.dispose();
    super.dispose();
  }

  Future<bool> _start() async {
    if (uploading || recording) return recording;
    try {
      if (!await recorder.hasPermission()) {
        if (mounted) {
          showToast(context, 'Microphone permission denied', error: true);
        }
        return false;
      }
      final dir = await getTemporaryDirectory();
      final path =
         '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await recorder.start(
          const RecordConfig(encoder: AudioEncoder.aacLc), path: path);
      if (!mounted) return false;
      setState(() {
        recording = true;
        locked = false;
        cancelArmed = false;
        dragX = 0;
        dragY = 0;
        startedAt = DateTime.now();
        elapsed = 0;
      });
      ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => elapsed++);
      });
      var seed = 7;
      waveTicker =
          Timer.periodic(const Duration(milliseconds: 140), (_) async {
        // Real amplitude when available, animated fallback otherwise.
        double amp = 0.3;
        try {
          final a = await recorder.getAmplitude();
          amp = ((a.current + 50) / 50).clamp(0.08, 1.0);
        } catch (_) {
          seed = (seed * 37 + 11) % 97;
          amp = 0.2 + (seed % 60) / 80;
        }
        if (mounted) {
          setState(() {
            wave.removeAt(0);
            wave.add(amp);
          });
        }
      });
      return true;
    } catch (_) {
      if (mounted) {
        showToast(context, 'Could not start recording', error: true);
      }
      return false;
    }
  }

  Future<void> _finish({required bool send}) async {
    if (!recording) return;
    ticker?.cancel();
    waveTicker?.cancel();
    final secs = startedAt == null
        ? elapsed
        : DateTime.now().difference(startedAt!).inSeconds;
    setState(() {
      recording = false;
      locked = false;
      cancelArmed = false;
      uploading = send;
    });
    try {
      final path = await recorder.stop();
      if (!send) {
        if (path != null) {
          try {
            await File(path).delete();
          } catch (_) {}
        }
        if (mounted) showToast(context, 'Voice cancelled');
        return;
      }
      if (path == null) throw Exception('Recording failed');
      if (secs < 1) {
        if (mounted) {
          showToast(context, 'Hold the mic to record', error: true);
        }
        return;
      }
      final bytes = await File(path).readAsBytes();
      final url = await uploadBytes(bytes, 'audio/mp4');
      await widget.onSend(url, secs);
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString().replaceFirst('Exception: ', ''),
            error: true);
      }
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (uploading) {
      return const Padding(
        padding: EdgeInsets.all(10),
        child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(color: purple, strokeWidth: 2.5)),
      );
    }
    if (recording) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: cancelArmed
              ? (lumiDark
                  ? const Color(0xFF3A1626)
                  : const Color(0xFFFFE3E3))
              : card2,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
              color: cancelArmed
                  ? const Color(0xFFFF6B6B)
                  : accentColors.$1.withValues(alpha: 0.5)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (locked)
            GestureDetector(
              onTap: () => _finish(send: false),
              child: const Icon(CupertinoIcons.trash_fill,
                  color: Color(0xFFFF6B6B), size: 21),
            )
          else
            Icon(
                cancelArmed
                    ? CupertinoIcons.trash_fill
                    : CupertinoIcons.chevron_left,
                color: cancelArmed
                    ? const Color(0xFFFF6B6B)
                    : textDim,
                size: 18),
          const SizedBox(width: 6),
          // Live waveform bars
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final w in wave)
                Container(
                  width: 3,
                  height: 6 + w * 22,
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  decoration: BoxDecoration(
                    color: cancelArmed
                        ? const Color(0xFFFF6B6B)
                        : accentColors.$1,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 8),
          Text(durationLabel(elapsed),
              style: TextStyle(
                  color: cancelArmed
                      ? const Color(0xFFFF6B6B)
                      : textMain,
                  fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          if (locked)
            GestureDetector(
              onTap: () => _finish(send: true),
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                    gradient: LinearGradient(
                        colors: [accentColors.$1, accentColors.$2]),
                    shape: BoxShape.circle),
                child: const Icon(CupertinoIcons.paperplane_fill,
                    color: Colors.white, size: 18),
              ),
            )
          else
            Tooltip(
              message: cancelArmed ? 'Release to cancel' : 'Slide up to lock',
              child: Icon(
                  cancelArmed
                      ? CupertinoIcons.trash_fill
                      : CupertinoIcons.lock_fill,
                  color: cancelArmed
                      ? const Color(0xFFFF6B6B)
                      : (dragY < -40 ? accentColors.$1 : textDim),
                  size: 17),
            ),
        ]),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        // Tap fallback: tap to start (locked), tap send to finish.
        if (await _start()) {
          setState(() => locked = true);
        }
      },
      onLongPressStart: (_) async {
        _holdMode = true;
        await _start();
      },
      onLongPressMoveUpdate: (d) {
        if (!recording || locked) return;
        setState(() {
          dragX = d.offsetFromOrigin.dx;
          dragY = d.offsetFromOrigin.dy;
          cancelArmed = dragX < -70;
          if (dragY < -70 && !cancelArmed) {
            locked = true;
            showToast(context, 'Recording locked — tap send when done');
          }
        });
      },
      onLongPressEnd: (_) {
        if (!_holdMode) return;
        _holdMode = false;
        if (!recording || locked) return;
        _finish(send: !cancelArmed);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Icon(CupertinoIcons.mic_fill,
            color: accentColors.$1, size: 27),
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
  final bool delivered;
  final bool showSeen;
  final bool isLastOwn;
  final AppUser? otherUser;
  final List<AppUser> seenByUsers;
  final void Function(Map<String, dynamic> data, String id)? onReply;
  const MessageBubble({
    super.key,
    required this.me,
    required this.data,
    required this.docRef,
    this.senderName,
    this.senderBadge = 'none',
    this.seen = false,
    this.delivered = false,
    this.showSeen = false,
    this.isLastOwn = false,
    this.otherUser,
    this.seenByUsers = const [],
    this.onReply,
  });

  Future<void> _actions(BuildContext context) async {
    final mine = data['senderId'] == me.uid || data['senderUid'] == me.uid || data['fromUid'] == me.uid;
    final deleted = data['deleted'] == true;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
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
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.82),
            child: SingleChildScrollView(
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
              item(CupertinoIcons.arrow_down_circle_fill,
                 'Download image', () =>
                    downloadMedia(context, data['imageUrl'].toString())),
            if (!deleted &&
                (data['audioUrl'] ?? '').toString().isNotEmpty)
              item(CupertinoIcons.arrow_down_circle_fill,
                 'Download voice', () => downloadMedia(
                    context, data['audioUrl'].toString(),
                    kind: 'audio')),
            if (!deleted)
              item(CupertinoIcons.star, 'Star message', () async {
                await db.collection('starred').doc('${me.uid}_${docRef.id}').set({
                 'uid': me.uid,
                 'text': (data['text'] ?? '').toString(),
                 'type': (data['type'] ?? 'text').toString(),
                 'imageUrl': (data['imageUrl'] ?? '').toString(),
                 'senderId': (data['senderId'] ?? '').toString(),
                 'senderName': (data['senderName'] ?? senderName ?? '')
                     .toString(),
                 'path': docRef.path,
                 'createdAt': FieldValue.serverTimestamp(),
                });
                if (context.mounted) showToast(context, 'Starred');
              }),
            if (!deleted && mine && (data['type'] == 'text' || data['type'] == null) && (data['text'] ?? '').toString().isNotEmpty)
              item(CupertinoIcons.pencil, 'Edit message', () async {
                final t = await lumiTextDialog(context,
                    title: 'Edit message',
                    initial: (data['text'] ?? '').toString(),
                    hint: 'Message',
                    action: 'Save');
                if (t != null && t.trim().isNotEmpty) {
                  await docRef
                     .update({'text': t.trim(), 'edited': true});
                }
              }),
            if (!deleted)
              item(CupertinoIcons.pin, 'Pin message', () async {
                final parent = docRef.parent.parent;
                if (parent == null) return;
                await parent.set({
                 'pinnedText': (data['text'] ?? ' Pinned message')
                     .toString(),
                 'pinnedBy': me.name,
                }, SetOptions(merge: true));
                if (context.mounted) showToast(context, 'Message pinned ');
              }),
            if (!deleted)
              item(CupertinoIcons.bell, 'Remind me in 1 hour', () async {
                await db.collection('reminders').add({
                 'uid': me.uid,
                 'text': (data['text'] ?? 'Message reminder').toString(),
                 'remindAt': Timestamp.fromDate(
                      DateTime.now().add(const Duration(hours: 1))),
                 'done': false,
                 'createdAt': FieldValue.serverTimestamp(),
                });
                if (context.mounted) {
                  showToast(context, 'Reminder set ⏰ (Settings → Reminders)');
                }
              }),
            item(CupertinoIcons.info_circle, 'Message info', () async {
              final seenBy = List<String>.from(data['seenBy'] ?? const []);
              final t = data['createdAt'] as Timestamp?;
              await lumiDialog<void>(context,
                  title: 'Message info',
                  subtitle:
                     'Sent: ${t == null ? 'just now' : timeLabel(t)}\n'
                     'Seen by: ${seenBy.isEmpty ? 'nobody yet' : '${seenBy.length} person(s)'}\n'
                     '${data['edited'] == true ? 'Edited: yes' : 'Edited: no'}',
                  child: const SizedBox.shrink(),
                  actions: [
                    lumiActionBtn('OK', () => Navigator.pop(context)),
                  ]);
            }),
            if (!mine && !deleted)
              item(CupertinoIcons.flag, 'Report message', () {
                reportContent(context, me,
                    type: 'message',
                    targetId: docRef.id,
                    targetUid: data['senderId'].toString(),
                    targetPath: docRef.path,
                    preview: (data['text'] ?? '').toString());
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
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final mine = data['senderId'] == me.uid || data['senderUid'] == me.uid || data['fromUid'] == me.uid;
    final deleted = data['deleted'] == true;
    if (data['type'] == 'call' && !deleted) {
      final callStatus = (data['callStatus'] ?? '').toString();
      final dur = (data['durationSec'] as num?)?.toInt() ?? 0;
      final label = (data['text'] ?? '').toString().isNotEmpty
          ? data['text'].toString()
          : callStatus == 'missed'
              ? 'Missed audio call'
              : callStatus == 'declined'
                  ? 'Audio call declined'
                  : dur > 0
                      ? 'Audio call ended \u2022 ${callDurationWords(dur)}'
                      : 'Audio call ended';
      final bad = callStatus == 'missed' || callStatus == 'declined';
      final t = data['createdAt'] as Timestamp?;
      return Center(
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: lumiBorder)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(
                bad
                    ? CupertinoIcons.phone_down_fill
                    : CupertinoIcons.phone_fill,
                color: bad ? const Color(0xFFFF6B6B) : const Color(0xFF22C55E),
                size: 15),
            const SizedBox(width: 7),
            Text(label,
                style: TextStyle(
                    color: bad ? const Color(0xFFFF6B6B) : textDim,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700)),
            if (t != null) ...[
              const SizedBox(width: 8),
              Text(timeLabel(t),
                  style: TextStyle(color: textDim, fontSize: 11.5)),
            ],
          ]),
        ),
      );
    }
    final replyTo = data['replyTo'] as Map?;
    final reactions = (data['reactions'] as Map?) ?? const {};
    final bubble = GestureDetector(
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
                : Border.all(color: lumiBorder),
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(prefBool('bubbleSharp', def: false) ? 8 : 20),
              topRight: Radius.circular(prefBool('bubbleSharp', def: false) ? 8 : 20),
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
                    if (senderBadge != 'none')...[
                      const SizedBox(width: 6),
                      BadgePill(badge: senderBadge),
                    ],
                  ]),
                ),
              if (deleted)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(CupertinoIcons.nosign,
                      color: mine ? Colors.white70 : textDim, size: 15),
                  const SizedBox(width: 6),
                  Text('This message was deleted',
                      style: TextStyle(
                          color: mine ? Colors.white70 : textDim,
                          fontStyle: FontStyle.italic,
                          fontSize: 14)),
                ])
              else...[
                if (replyTo != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 7),
                    padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                    decoration: BoxDecoration(
                      color: mine ? Colors.black26 : card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border(
                          left: BorderSide(
                              color: mine ? Colors.white70 : purple,
                              width: 3)),
                    ),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((replyTo['senderName'] ?? '').toString(),
                              style: TextStyle(
                                  color: mine ? Colors.white : purple2,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700)),
                          Text((replyTo['text'] ?? '').toString(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: mine ? Colors.white70 : textDim,
                                  fontSize: 12.5)),
                        ]),
                  ),
                if (data['type'] == 'poll')
                  Builder(builder: (context) {
                    final options =
                        List<String>.from(data['pollOptions'] ?? const []);
                    final votes =
                        (data['pollVotes'] as Map?) ?? const {};
                    final total = votes.length;
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(CupertinoIcons.chart_bar_fill,
                                color: mine ? Colors.white : purple2,
                                size: 17),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text((data['text'] ?? '').toString(),
                                  style: TextStyle(
                                      color: mine ? Colors.white : textMain,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w800)),
                            ),
                          ]),
                          const SizedBox(height: 10),
                          for (var i = 0; i < options.length; i++)
                            Builder(builder: (context) {
                              final count = votes.values
                                 .where((v) => v == i)
                                 .length;
                              final frac =
                                  total == 0 ? 0.0 : count / total;
                              final mineVote = votes[me.uid] == i;
                              return GestureDetector(
                                onTap: () => docRef.update(
                                    {'pollVotes.${me.uid}': i}),
                                child: Container(
                                  width: 230,
                                  margin:
                                      const EdgeInsets.only(bottom: 7),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 9),
                                  decoration: BoxDecoration(
                                    color: mine ? Colors.black26 : card,
                                    borderRadius:
                                        BorderRadius.circular(13),
                                    border: Border.all(
                                        color: mineVote
                                            ? (mine ? Colors.white : purple)
                                            : (mine
                                                ? Colors.white24
                                                : lumiBorder),
                                        width: mineVote ? 1.6 : 1),
                                  ),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(children: [
                                          Expanded(
                                              child: Text(options[i],
                                                  style: TextStyle(
                                                      color: mine
                                                          ? Colors.white
                                                          : textMain,
                                                      fontWeight:
                                                          FontWeight
                                                             .w700))),
                                          Text(
                                             '${(frac * 100).round()}%',
                                              style: TextStyle(
                                                  color: mine
                                                      ? Colors.white70
                                                      : textDim,
                                                  fontSize: 12,
                                                  fontWeight:
                                                      FontWeight.w700)),
                                        ]),
                                        const SizedBox(height: 6),
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          child: LinearProgressIndicator(
                                            value: frac,
                                            minHeight: 6,
                                            backgroundColor: mine
                                                ? Colors.white24
                                                : card2,
                                            valueColor:
                                                AlwaysStoppedAnimation<Color>(
                                                    mine
                                                        ? Colors.white
                                                        : purple),
                                          ),
                                        ),
                                      ]),
                                ),
                              );
                            }),
                          Text('$total votes • tap to vote',
                              style: TextStyle(
                                  color: mine ? Colors.white70 : textDim,
                                  fontSize: 11.5)),
                        ]);
                  }),
                if (data['type'] == 'sticker')
                  Text((data['text'] ?? '').toString(),
                      style: TextStyle(
                          fontSize:
                              (data['text'] ?? '').toString().length > 2
                                  ? 34
                                  : 64,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFFEC4899))),
                if (data['type'] == 'image' &&
                    data['viewOnce'] == true &&
                    (data['imageUrl'] ?? '').toString().isNotEmpty)
                  Builder(builder: (context) {
                    final openedBy =
                        List<String>.from(data['viewOnceOpenedBy'] ?? const []);
                    final opened = openedBy.contains(me.uid);
                    if (mine) {
                      return Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(CupertinoIcons.eye_slash_fill,
                            color: Colors.white70, size: 18),
                        const SizedBox(width: 8),
                        Text(
                            openedBy.isEmpty
                                ? 'View once photo • Not opened'
                                : 'View once photo • Opened',
                            style: const TextStyle(color: Colors.white70)),
                      ]);
                    }
                    return GestureDetector(
                      onTap: opened
                          ? null
                          : () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => ImageViewerPage(
                                        url: data['imageUrl'].toString())),
                              );
                              // Opened once: mark + delete for everyone.
                              try {
                                await docRef.update({
                                 'viewOnceOpenedBy':
                                      FieldValue.arrayUnion([me.uid])
                                });
                                await docRef.delete();
                              } catch (_) {}
                            },
                      child: Container(
                        width: 220,
                        height: 150,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: Colors.black38,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.white24)),
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                  opened
                                      ? CupertinoIcons.eye_slash_fill
                                      : CupertinoIcons.eye_fill,
                                  color: Colors.white,
                                  size: 34),
                              const SizedBox(height: 8),
                              Text(opened ? 'Opened' : 'Tap to view once',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700)),
                            ]),
                      ),
                    );
                  }),
                if (data['type'] == 'image' &&
                    data['viewOnce'] != true &&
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
                          errorBuilder: (_, __, ___) => SizedBox(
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
                if (data['type'] != 'sticker' &&
                    (data['text'] ?? '').toString().isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(
                        top: data['type'] == 'image' ? 7 : 0),
                    child: Text(data['text'].toString(),
                        style: TextStyle(
                            color: mine ? Colors.white : textMain,
                            fontSize: 15.5,
                            height: 1.35)),
                  ),
              ],
              const SizedBox(height: 3),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (reactions.isNotEmpty)...[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                        color: mine ? Colors.black26 : card,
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
                    style: TextStyle(
                        color: mine ? Colors.white70 : textDim,
                        fontSize: 10.5)),
                if (mine && showSeen)...[
                  const SizedBox(width: 4),
                  TickIcon(
                    pending: data['createdAt'] == null,
                    delivered: delivered,
                    blue: seen,
                    size: 14,
                  ),
                ],
              ]),
            ],
          ),
        ),
      );
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          bubble,
          if (mine && isLastOwn && !deleted)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, right: 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (seenByUsers.isNotEmpty) ...[
                  for (final u in seenByUsers.take(5))
                    Padding(
                      padding: const EdgeInsets.only(right: 3),
                      child: Avatar(user: u, size: 17),
                    ),
                  if (seenByUsers.length > 5)
                    Text('+${seenByUsers.length - 5} ',
                        style: TextStyle(
                            color: textDim, fontSize: 11)),
                  Text('Seen',
                      style: TextStyle(
                          color: textDim,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600)),
                ] else if (seen && otherUser != null) ...[
                  Avatar(user: otherUser!, size: 17),
                  const SizedBox(width: 5),
                  Text('Seen',
                      style: TextStyle(
                          color: textDim,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600)),
                ] else ...[
                  TickIcon(
                    pending: data['createdAt'] == null,
                    delivered: delivered,
                    blue: seen,
                    size: 15,
                  ),
                  const SizedBox(width: 4),
                  Text(
                      data['createdAt'] == null
                          ? 'Sending...'
                          : seen
                              ? 'Seen'
                              : delivered
                                  ? 'Delivered'
                                  : 'Sent',
                      style: TextStyle(
                          color: textDim,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600)),
                ],
              ]),
            ),
        ],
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
       'deliveredTo': [me.uid],
       'createdAt': FieldValue.serverTimestamp(),
      };

  String _preview() {
    if (data['type'] == 'image') return ' Photo';
    if (data['type'] == 'voice') return ' Voice message';
    return (data['text'] ?? '').toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('Forward to',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: usersStream(),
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
                 .limit(100)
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
                            style: TextStyle(color: textDim)),
                        onTap: () async {
                          final cid = convIdFor(me.uid, id);
                          final ref =
                              db.collection('conversations').doc(cid);
                          await ref.set({
                           'participants': sortedPair(me.uid, id),
                           'lastMessage': _preview(),
                           'lastTime': FieldValue.serverTimestamp(),
                           'unread.$id': FieldValue.increment(1),
                          }, SetOptions(merge: true));
                          final fwd =
                              await ref.collection('messages').add(_payload());
                          await ref.set({
                           'lastSenderId': me.uid,
                           'lastMessageId': fwd.id,
                           'lastDeliveredTo': [me.uid],
                           'lastSeenBy': [me.uid],
                          }, SetOptions(merge: true));
                          pushNotify(id, me.name, _preview(),
                              data: {'type': 'chat', 'chatUid': me.uid},
                              senderUid: me.uid,
                              senderName: me.name,
                              convId: cid,
                              messageId: fwd.id);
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
              stream: groupsStream(me.uid),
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
                          style: TextStyle(
                              color: textMain, fontWeight: FontWeight.w700)),
                      subtitle: Text('Group',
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
          icon: Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(title,
            style: TextStyle(
                color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: usersStream(),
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
                    subtitle: ValueListenableBuilder<Set<String>>(
                      valueListenable: blockedEitherUids,
                      builder: (context, blocked, _) => Text(
                          blocked.contains(u.uid)
                              ? '@${u.username}'
                              : '@${u.username} • ${lastSeenLabel(u)}',
                          style: TextStyle(color: textDim)),
                    ),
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
          icon: Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('Blocked users',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w700)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: usersStream(),
        builder: (context, usersSnap) {
          final byId = <String, AppUser>{
            for (final d in usersSnap.data?.docs ?? [])
              d.id: AppUser.fromDoc(d)
          };
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db
               .collection('blockedUsers')
               .where('blockerUid', isEqualTo: me.uid)
               .limit(100)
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
                        style: TextStyle(color: textDim)),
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
    if (me.postingLimited) {
      showToast(context, 'Posting is limited on your account', error: true);
      return;
    }
    if (!await featureEnabled('flagStories')) {
      if (context.mounted) {
        showToast(context, 'Stories are turned off by admin', error: true);
      }
      return;
    }
    final captionC = TextEditingController();
    final pollC = TextEditingController();
    final pollAC = TextEditingController(text: 'Yes');
    final pollBC = TextEditingController(text: 'No');
    final questionC = TextEditingController();
    final musicTitleC = TextEditingController();
    final musicUrlC = TextEditingController();
    final mentionC = TextEditingController();
    var closeOnly = false;
    Widget field(TextEditingController c, String hint, IconData icon) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
              controller: c,
              style: TextStyle(color: textMain),
              decoration: inputDeco(hint, icon)),
        );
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
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Add to story',
                      style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: textMain)),
                  const SizedBox(height: 6),
                  Text('Visible for 24 hours',
                      style: TextStyle(color: textDim)),
                  const SizedBox(height: 18),
                  field(captionC, 'Text overlay / caption (optional)',
                      CupertinoIcons.text_quote),
                  field(pollC, 'Poll question (optional)',
                      CupertinoIcons.chart_bar),
                  Row(children: [
                    Expanded(
                        child: field(pollAC, 'Option A',
                            CupertinoIcons.checkmark_circle)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: field(pollBC, 'Option B',
                            CupertinoIcons.xmark_circle)),
                  ]),
                  field(questionC, 'Question sticker (optional)',
                      CupertinoIcons.question_circle),
                  Row(children: [
                    Expanded(
                        child: field(musicTitleC, 'Music title',
                            CupertinoIcons.music_note_2)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: field(
                            musicUrlC, 'Music link', CupertinoIcons.link)),
                  ]),
                  field(mentionC, 'Mention @username (optional)',
                      CupertinoIcons.at),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                          child: Text('Close friends only ',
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
                          label: ' Photo',
                          onTap: () => Navigator.pop(ctx, 'photo')),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GradientButton(
                          label: ' Video',
                          onTap: () => Navigator.pop(ctx, 'video')),
                    ),
                  ]),
                ]),
          ),
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    try {
      final isVideo = choice == 'video';
      // Pick locally first; preview confirm before any upload.
      String? localPath;
      if (isVideo) {
        final picked = await ImagePicker().pickVideo(
            source: ImageSource.gallery,
            maxDuration: const Duration(seconds: 60));
        localPath = picked?.path;
      } else {
        final picked = await ImagePicker().pickImage(
            source: ImageSource.gallery, imageQuality: 92, maxWidth: 2048);
        if (picked == null) return;
        localPath = await cropImage(picked.path,
            presets: const [_CropPreset9x16()],
            aspectRatio: CropAspectRatio(ratioX: 9, ratioY: 16),
            hideBottomControls: true,
            title: 'Crop story photo',
            maxWidth: 1080,
            maxHeight: 1920);
      }
      if (localPath == null || !context.mounted) return;
      final summary = <String>[
        if (closeOnly) 'Close friends only ',
        if (pollC.text.trim().isNotEmpty) 'Poll: ${pollC.text.trim()}',
        if (questionC.text.trim().isNotEmpty)
         'Question: ${questionC.text.trim()}',
        if (musicTitleC.text.trim().isNotEmpty)
         'Music: ${musicTitleC.text.trim()}',
        if (mentionC.text.trim().isNotEmpty)
         'Mention: @${mentionC.text.trim().replaceFirst('@', '')}',
      ];
      final confirmedCaption = await Navigator.push<String>(
        context,
        MaterialPageRoute(
            builder: (_) => UploadPreviewPage(
                  title: 'Preview story',
                  localPaths: [localPath!],
                  isVideo: isVideo,
                  initialCaption: captionC.text.trim(),
                  captionHint: 'Text overlay / caption (optional)',
                  summary: summary,
                )),
      );
      if (confirmedCaption == null || !context.mounted) return;
      final name = localPath.toLowerCase();
      final mime = isVideo
          ? (name.endsWith('.mov')
              ? 'video/quicktime'
              : name.endsWith('.webm')
                  ? 'video/webm'
                  : 'video/mp4')
          : 'image/jpeg';
      final url = await runWithUploadProgress(
          context,
          isVideo ? 'Uploading story video' : 'Uploading story',
          (report) =>
              uploadLocalFile(localPath!, mime, onProgress: report));
      final now = DateTime.now();
      await db.collection('stories').add({
       'uid': me.uid,
       'name': me.name,
       'username': me.username,
       'photoUrl': me.photoUrl,
       'isPrivateOwner': me.isPrivate,
       'type': isVideo ? 'video' : 'image',
       'mediaUrl': url,
       'imageUrl': isVideo ? '' : url,
       'caption': confirmedCaption,
       'overlayText': confirmedCaption,
       'pollQuestion': pollC.text.trim(),
       'pollOptionA': pollAC.text.trim().isEmpty ? 'Yes' : pollAC.text.trim(),
       'pollOptionB': pollBC.text.trim().isEmpty ? 'No' : pollBC.text.trim(),
       'pollVotes': <String, String>{},
       'questionText': questionC.text.trim(),
       'questionAnswers': <String, String>{},
       'musicTitle': musicTitleC.text.trim(),
       'musicUrl': musicUrlC.text.trim(),
       'mentionUsername':
            mentionC.text.trim().replaceFirst('@', '').toLowerCase(),
       'likes': <String>[],
       'closeFriendsOnly': closeOnly,
       'hideFrom': prefStringList('hideStoryFrom'),
       'viewers': <String>[],
       'createdAt': Timestamp.fromDate(now),
       'expiresAt': Timestamp.fromDate(now.add(const Duration(hours: 24))),
      });
      if (context.mounted) showToast(context, 'Story posted');
    } catch (e) {
      if (context.mounted) showToast(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: storiesStream(),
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
             .limit(100)
             .snapshots(),
          builder: (context, cfSnap) {
            final closePosters = <String>{
              for (final d in cfSnap.data?.docs ?? [])
                d.data()['ownerUid'].toString()
            };
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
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
              stream: db
                 .collection('friendships')
                 .where('users', arrayContains: me.uid)
                 .limit(100)
                 .snapshots(),
              builder: (context, frSnap) {
                final friendIds = <String>{
                  for (final d in frSnap.data?.docs ?? [])
                    for (final u in List<String>.from(
                        d.data()['users'] ?? const []))
                      if (u != me.uid) u
                };
                return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: db
                 .collection('blockedUsers')
                 .where('blockerUid', isEqualTo: me.uid)
                 .limit(100)
                 .snapshots(),
              builder: (context, bSnap) {
                final blocked = <String>{
                  for (final d in bSnap.data?.docs ?? [])
                    d.data()['blockedUid'].toString()
                };
                final hideFrom =
                    prefStringList('hideStoryFrom').toSet();
                final visible = active.where((d) {
                  final data = d.data();
                  final uid = data['uid'].toString();
                  if (blocked.contains(uid)) return false;
                  if (hiddenFromMe(uid)) return false;
                  // Friend-only stories: own + friends (+ admin sees all).
                  // Approved followers of a private account can also see.
                  if (uid != me.uid &&
                      !me.isAdmin &&
                      !friendIds.contains(uid) &&
                      !(data['isPrivateOwner'] == true &&
                          followingIds.contains(uid))) {
                    return false;
                  }
                  // Owner hid their story from me (their settings list).
                  final ownerHide = List<String>.from(
                      ((data['hideFrom'] as List?) ?? const []));
                  if (ownerHide.contains(me.uid)) return false;
                  if (hideFrom.contains(uid)) return false;
                  if (data['closeFriendsOnly'] == true &&
                      uid != me.uid &&
                      !me.isAdmin &&
                      !closePosters.contains(uid)) {
                    return false;
                  }
                  if (data['isPrivateOwner'] == true &&
                      uid != me.uid &&
                      !me.isAdmin &&
                      !followingIds.contains(uid)) {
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
                final uids = (byUser.keys.toList()
                      ..sort((a, b) {
                        if (a == me.uid) return -1;
                        if (b == me.uid) return 1;
                        return 0;
                      }))
                    .take(30)
                    .toList();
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
                          Text('Your story',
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
                                    decoration: BoxDecoration(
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
                                                  color: purple2,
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
                                    style: TextStyle(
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
          },
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Group chat
