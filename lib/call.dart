part of 'main.dart';

// ---------------------------------------------------------------------------
// Audio calls (1-1, WebRTC + Firestore signaling)
// calls/{callId}: callerId, callerName, callerPhoto, calleeId,
//   status ringing/accepted/rejected/ended/missed, offer/answer SDP,
//   createdAt, endedAt. ICE candidates in callerCandidates /
//   calleeCandidates subcollections. Rules: caller/callee only.
// ICE: Google STUN + free OpenRelay TURN fallback. Replace the TURN
// entries with your own Metered/Twilio TURN for production quality.
// ---------------------------------------------------------------------------

const List<Map<String, dynamic>> _iceServers = [
  {'urls': 'stun:stun.l.google.com:19302'},
  {'urls': 'stun:stun1.l.google.com:19302'},
  {'urls': 'stun:stun2.l.google.com:19302'},
  {'urls': 'stun:stun3.l.google.com:19302'},
  {'urls': 'stun:stun4.l.google.com:19302'},
  {'urls': 'stun:stun.cloudflare.com:3478'},
  {
   'urls': 'turn:openrelay.metered.ca:80',
   'username': 'openrelayproject',
   'credential': 'openrelayproject',
  },
  {
   'urls': 'turn:openrelay.metered.ca:443',
   'username': 'openrelayproject',
   'credential': 'openrelayproject',
  },
  {
   'urls': 'turns:openrelay.metered.ca:443?transport=tcp',
   'username': 'openrelayproject',
   'credential': 'openrelayproject',
  },
];

String callDurationLabel(int seconds) {
  final m = (seconds ~/ 60).toString().padLeft(2, '0');
  final s = (seconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Instagram-style duration words for call history: 2m 35s / 45s / 1h 2m.
String callDurationWords(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final sec = seconds % 60;
  if (h > 0) return '${h}h ${m}m';
  return sec == 0 ? '${m}m' : '${m}m ${sec}s';
}

/// Write/update the call-history system message in chat (deterministic
/// id = callId, so caller/callee writes never duplicate).
Future<void> logCallHistory({
  required String callId,
  required AppUser caller,
  required String calleeUid,
  required String status, // ended/missed/declined
  required int durationSec,
}) async {
  final text = status == 'missed'
      ? 'Missed audio call'
      : status == 'declined'
          ? 'Audio call declined'
          : durationSec > 0
              ? 'Audio call ended \u2022 ${callDurationWords(durationSec)}'
              : 'Audio call ended';
  try {
    final convRef = db
        .collection('conversations')
        .doc(convIdFor(caller.uid, calleeUid));
    await convRef.set({
      'participants': sortedPair(caller.uid, calleeUid),
    }, SetOptions(merge: true));
    await convRef.collection('messages').doc('call_$callId').set({
      'senderId': caller.uid,
      'senderName': caller.name,
      'text': text,
      'type': 'call',
      'callId': callId,
      'callStatus': status,
      'imageUrl': '',
      'audioUrl': '',
      'durationSec': durationSec,
      'seenBy': [caller.uid],
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await convRef.set({
      'participants': sortedPair(caller.uid, calleeUid),
      'lastMessage': text,
      'lastTime': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  } catch (_) {}
}

/// Start an audio call. Blocked users and message-request-pending
/// users cannot call until the request is accepted / they are friends.
Future<void> startAudioCall(
    BuildContext context, AppUser me, AppUser other) async {
  if (other.uid == me.uid) return;
  if (!await featureEnabled('flagCalls')) {
    if (context.mounted) {
      showToast(context, 'Calls are turned off by admin', error: true);
    }
    return;
  }
  try {
    // Missing docs used to throw permission-denied under old rules and
    // kill every call from new/non-friend accounts. Treat any read
    // failure as "not blocked / not friends" instead of failing.
    Future<bool> docExists(String col, String id) async {
      try {
        return (await db.collection(col).doc(id).get()).exists;
      } catch (_) {
        return false;
      }
    }

    final iBlocked =
        await docExists('blockedUsers', '${me.uid}_${other.uid}');
    final theyBlocked =
        await docExists('blockedUsers', '${other.uid}_${me.uid}');
    if (iBlocked || theyBlocked) {
      if (context.mounted) {
        showToast(context, 'You cannot call this user', error: true);
      }
      return;
    }
    // Admin is always callable; friends are always callable even if an
    // old conversation doc still says requestStatus=pending (legacy bug
    // that blocked old accounts from calling anyone).
    final isFriend =
        await docExists('friendships', convIdFor(me.uid, other.uid));
    final exempt = me.isAdmin || other.isAdmin || isFriend;
    if (!exempt) {
      Map<String, dynamic>? convData;
      var convExists = false;
      try {
        final conv = await db
            .collection('conversations')
            .doc(convIdFor(me.uid, other.uid))
            .get();
        convExists = conv.exists;
        convData = conv.data();
      } catch (_) {}
      final status = (convData?['requestStatus'] ?? 'accepted').toString();
      if (!convExists || status == 'pending' || status == 'declined') {
        if (context.mounted) {
          showToast(context,
             'Only friends can call. Send a friend request first.',
              error: true);
        }
        return;
      }
    }
    final callRef = db.collection('calls').doc();
    await callRef.set({
     'callerId': me.uid,
     'callerName': me.name,
     'callerPhoto': me.photoUrl,
     'calleeId': other.uid,
     'status': 'ringing',
     'createdAt': FieldValue.serverTimestamp(),
    });
    final pushed = await pushNotify(other.uid, me.name, 'Incoming audio call',
        data: {
         'type': 'call',
         'callId': callRef.id,
         'callerId': me.uid,
         'chatUid': me.uid,
        },
        avatarUrl: me.photoUrl,
        senderUid: me.uid,
        senderName: me.name);
    if (!pushed && context.mounted) {
      showToast(context,
          'Calling... if their phone does not ring, their notifications may be off');
    }
    if (!context.mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => CallPage(
              me: me, other: other, callId: callRef.id, isCaller: true)),
    );
  } catch (e) {
    if (context.mounted) {
      showToast(context, 'Could not start call: ${friendlyError(e)}',
          error: true);
    }
  }
}


/// Call ids already shown on this phone (watcher + FCM paths share it,
/// so the incoming screen never opens twice for one call).
final Set<String> shownCallIds = {};

/// Open the incoming-call screen from an FCM push (foreground message,
/// notification tap, or Accept action). Verifies the call is still
/// ringing first. [accept] goes straight into the call.
Future<bool> openIncomingCallFromPush(Map<String, dynamic> data,
    {bool accept = false}) async {
  try {
    final callId = (data['callId'] ?? '').toString();
    final uid = auth.currentUser?.uid;
    if (callId.isEmpty || uid == null) return false;
    if (!accept && shownCallIds.contains(callId)) return true;
    final callDoc = await db.collection('calls').doc(callId).get();
    final cd = callDoc.data();
    if (!callDoc.exists || cd?['status'] != 'ringing') return false;
    if (cd?['calleeId'] != uid) return false;
    final callerId = (cd?['callerId'] ?? data['callerId'] ?? '').toString();
    if (callerId.isEmpty) return false;
    final blocked =
        await db.collection('blockedUsers').doc('${uid}_$callerId').get();
    if (blocked.exists) return false;
    final meUser = await cachedUser(uid);
    final callerUser = await cachedUser(callerId);
    if (meUser == null || callerUser == null) return false;
    final nav = navigatorKey.currentState;
    if (nav == null) return false;
    shownCallIds.add(callId);
    await cancelCallNotification();
    nav.push(MaterialPageRoute(
        builder: (_) => accept
            ? CallPage(
                me: meUser,
                other: callerUser,
                callId: callId,
                isCaller: false)
            : IncomingCallPage(
                me: meUser,
                caller: callerUser,
                callId: callId)));
    return true;
  } catch (_) {
    return false;
  }
}

/// Watches for incoming ringing calls while the app is open and shows
/// the incoming call screen. Background calls arrive via push.
class IncomingCallWatcher extends StatefulWidget {
  final AppUser me;
  final Widget child;
  const IncomingCallWatcher(
      {super.key, required this.me, required this.child});
  @override
  State<IncomingCallWatcher> createState() => _IncomingCallWatcherState();
}

class _IncomingCallWatcherState extends State<IncomingCallWatcher> {
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(IncomingCallWatcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.me.uid != widget.me.uid) {
      _sub?.cancel();
      _listen();
    }
  }

  void _listen() {
    _sub = db
       .collection('calls')
       .where('calleeId', isEqualTo: widget.me.uid)
       .where('status', isEqualTo: 'ringing')
       .limit(5)
       .snapshots()
       .listen((snap) {
      for (final d in snap.docs) {
        final data = d.data();
        if (data['status'] != 'ringing') {
          // Call ended/missed/rejected elsewhere: clear the ringing
          // notification so it does not stay stuck on the phone.
          if (shownCallIds.contains(d.id)) cancelCallNotification();
          continue;
        }
        if (shownCallIds.contains(d.id)) continue;
        final created = data['createdAt'] as Timestamp?;
        if (created != null &&
            DateTime.now().difference(created.toDate()).inSeconds > 60) {
          continue; // stale ring, ignore
        }
        shownCallIds.add(d.id);
        _openIncoming(d.id, data);
      }
    }, onError: (_) {});
  }

  Future<void> _openIncoming(
      String callId, Map<String, dynamic> data) async {
    final callerId = (data['callerId'] ?? '').toString();
    if (callerId.isEmpty) return;
    // Blocked callers never ring.
    try {
      final blocked = await db
         .collection('blockedUsers')
         .doc('${widget.me.uid}_$callerId')
         .get();
      if (blocked.exists) {
        await db
           .collection('calls')
           .doc(callId)
           .update({'status': 'rejected'});
        return;
      }
      final caller = await cachedUser(callerId);
      if (caller == null) return;
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      await cancelCallNotification();
      nav.push(MaterialPageRoute(
          builder: (_) => IncomingCallPage(
              me: widget.me, caller: caller, callId: callId)));
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class IncomingCallPage extends StatefulWidget {
  final AppUser me;
  final AppUser caller;
  final String callId;
  const IncomingCallPage(
      {super.key,
      required this.me,
      required this.caller,
      required this.callId});
  @override
  State<IncomingCallPage> createState() => _IncomingCallPageState();
}

class _IncomingCallPageState extends State<IncomingCallPage> {
  Timer? _buzz;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    cancelCallNotification();
    playRingtone();
    vibratePattern();
    _buzz = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      vibratePattern();
    });
    _sub = db
       .collection('calls')
       .doc(widget.callId)
       .snapshots()
       .listen((snap) {
      final status = (snap.data()?['status'] ?? '').toString();
      if (status != 'ringing' && !_done && mounted) {
        _done = true;
        Navigator.pop(context);
      }
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _buzz?.cancel();
    _sub?.cancel();
    stopRingtone();
    super.dispose();
  }

  Future<void> _reject() async {
    _done = true;
    try {
      await db.collection('calls').doc(widget.callId).update({
        'status': 'rejected',
        'durationSec': 0,
        'endedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
    await logCallHistory(
        callId: widget.callId,
        caller: widget.caller,
        calleeUid: widget.me.uid,
        status: 'declined',
        durationSec: 0);
    if (mounted) Navigator.pop(context);
  }

  void _accept() {
    _done = true;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
          builder: (_) => CallPage(
              me: widget.me,
              other: widget.caller,
              callId: widget.callId,
              isCaller: false)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1B1035), bg],
            ),
          ),
          child: SafeArea(
            child: Column(children: [
              const Spacer(),
              Avatar(user: widget.caller, size: 128),
              const SizedBox(height: 22),
              NameWithBadge(user: widget.caller, fontSize: 26),
              const SizedBox(height: 8),
              const Text('Incoming audio call...',
                  style: TextStyle(color: textDim, fontSize: 16)),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _CallActionButton(
                    icon: CupertinoIcons.phone_down_fill,
                    label: 'Reject',
                    color: const Color(0xFFFF3B5C),
                    onTap: _reject,
                  ),
                  _CallActionButton(
                    icon: CupertinoIcons.phone_fill,
                    label: 'Accept',
                    color: const Color(0xFF22C55E),
                    onTap: _accept,
                  ),
                ],
              ),
              const SizedBox(height: 56),
            ]),
          ),
        ),
      ),
    );
  }
}

class _CallActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool active;
  const _CallActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 68,
          height: 68,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active ? Colors.white : color,
            boxShadow: [
              BoxShadow(
                  color: color.withValues(alpha: 0.45),
                  blurRadius: 18,
                  offset: const Offset(0, 6)),
            ],
          ),
          child: Icon(icon,
              color: active ? bg : Colors.white, size: 30),
        ),
        const SizedBox(height: 9),
        Text(label,
            style: const TextStyle(
                color: textMain,
                fontSize: 13.5,
                fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class CallPage extends StatefulWidget {
  final AppUser me;
  final AppUser other;
  final String callId;
  final bool isCaller;
  const CallPage({
    super.key,
    required this.me,
    required this.other,
    required this.callId,
    required this.isCaller,
  });
  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  // Keeps the remote audio stream attached/alive for playout even
  // though no video is shown (audio-only call).
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();
  bool _remoteRendererReady = false;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _callSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _candSub;
  Timer? _ticker;
  Timer? _ringTimeout;
  String _status = 'Connecting...';
  bool _connected = false;
  bool _muted = prefBool('micMutedDefault', def: false);
  bool _speaker = prefBool('callSpeakerDefault', def: false);
  bool _finished = false;
  bool _logged = false;
  bool _remoteSet = false;
  int _seconds = 0;
  final List<RTCIceCandidate> _pendingCandidates = [];

  DocumentReference<Map<String, dynamic>> get _callRef =>
      db.collection('calls').doc(widget.callId);
  String get _myCandCollection =>
      widget.isCaller ? 'callerCandidates' : 'calleeCandidates';
  String get _theirCandCollection =>
      widget.isCaller ? 'calleeCandidates' : 'callerCandidates';

  @override
  void initState() {
    super.initState();
    _status = widget.isCaller ? 'Calling...' : 'Connecting...';
    if (widget.isCaller) playRingback();
    _setup();
  }

  Future<void> _setup() async {
    try {
      // getUserMedia triggers the Android mic permission prompt
      // (RECORD_AUDIO is in the manifest via the workflow patch).
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
      // Apply the saved mute default to the actual mic track.
      for (final track in _localStream!.getAudioTracks()) {
        track.enabled = !_muted;
      }
      await _remoteRenderer.initialize();
      _remoteRendererReady = true;
      // Apply the saved speaker default up front; re-applied again
      // when ICE connects because Android resets audio routing then.
      try {
        await Helper.setSpeakerphoneOn(_speaker);
      } catch (_) {}
    } catch (_) {
      if (mounted) {
        showToast(context,
           'Microphone permission is needed for calls',
            error: true);
      }
      await _finish(status: 'ended', logText: null, pop: true);
      return;
    }
    try {
      _pc = await createPeerConnection({
       'iceServers': _iceServers,
       'sdpSemantics': 'unified-plan',
      });
      for (final track in _localStream!.getAudioTracks()) {
        await _pc!.addTrack(track, _localStream!);
      }
      _pc!.onIceCandidate = (candidate) {
        if (candidate.candidate == null) return;
        _callRef.collection(_myCandCollection).add({
         'candidate': candidate.candidate,
         'sdpMid': candidate.sdpMid,
         'sdpMLineIndex': candidate.sdpMLineIndex,
        }).catchError((_) => _callRef);
      };
      // Remote audio: attach the stream and make sure its tracks are
      // enabled, otherwise the call connects but stays silent.
      _pc!.onTrack = (event) {
        if (event.streams.isNotEmpty && _remoteRendererReady) {
          _remoteRenderer.srcObject = event.streams.first;
        }
        event.track.enabled = true;
        for (final stream in event.streams) {
          for (final track in stream.getAudioTracks()) {
            track.enabled = true;
          }
        }
        // Android can reset routing when remote audio starts.
        _applySpeaker();
      };
      _pc!.onAddStream = (stream) {
        if (_remoteRendererReady) _remoteRenderer.srcObject = stream;
        for (final track in stream.getAudioTracks()) {
          track.enabled = true;
        }
      };
      _pc!.onConnectionState = (state) {
        if (!mounted || _finished) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _onConnected();
        } else if (state ==
                RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state ==
                RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          setState(() => _status = 'Reconnecting...');
        }
      };
      // Only call it Connected when media can actually flow.
      _pc!.onIceConnectionState = (state) {
        if (!mounted || _finished) return;
        if (state ==
                RTCIceConnectionState.RTCIceConnectionStateConnected ||
            state ==
                RTCIceConnectionState.RTCIceConnectionStateCompleted) {
          _onConnected();
        } else if (state ==
                RTCIceConnectionState.RTCIceConnectionStateDisconnected ||
            state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
          if (_connected) setState(() => _status = 'Reconnecting...');
        }
      };

      // Remote ICE candidates.
      _candSub = _callRef
         .collection(_theirCandCollection)
         .snapshots()
         .listen((snap) async {
        for (final change in snap.docChanges) {
          if (change.type != DocumentChangeType.added) continue;
          final d = change.doc.data();
          if (d == null) continue;
          final cand = RTCIceCandidate(
            (d['candidate'] ?? '').toString(),
            d['sdpMid']?.toString(),
            (d['sdpMLineIndex'] as num?)?.toInt(),
          );
          if (_remoteSet) {
            try {
              await _pc?.addCandidate(cand);
            } catch (_) {}
          } else {
            _pendingCandidates.add(cand);
          }
        }
      }, onError: (_) {});

      // Call document: answer (caller) / status changes.
      _callSub = _callRef.snapshots().listen((snap) async {
        final data = snap.data();
        if (data == null || _finished) return;
        final status = (data['status'] ?? '').toString();
        if (widget.isCaller &&
            !_remoteSet &&
            data['answer'] is Map) {
          final answer = Map<String, dynamic>.from(data['answer'] as Map);
          try {
            await _pc?.setRemoteDescription(RTCSessionDescription(
                (answer['sdp'] ?? '').toString(),
                (answer['type'] ?? 'answer').toString()));
            _remoteSet = true;
            await _flushCandidates();
          } catch (_) {}
        }
        if (status == 'accepted') {
          // Answered, but voice only flows once ICE connects.
          if (!_connected && mounted) {
            setState(() => _status = 'Connecting...');
          }
        } else if (status == 'rejected') {
          await _finish(
              status: null,
              logText: 'declined',
              pop: true,
              toast: 'Call declined');
        } else if (status == 'ended') {
          await _finish(
              status: null,
logText: 'ended',
              pop: true);
        } else if (status == 'missed') {
          await _finish(
              status: null,
              logText: 'missed',
              pop: true);
        }
      }, onError: (_) {});

      if (widget.isCaller) {
        final offer = await _pc!.createOffer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': false,
        });
        await _pc!.setLocalDescription(offer);
        await _callRef.update({
         'offer': {'sdp': offer.sdp, 'type': offer.type},
        });
        _ringTimeout = Timer(const Duration(seconds: 45), () async {
          if (_finished || _connected) return;
          await _finish(
              status: 'missed',
              logText: 'missed',
              pop: true,
              toast: 'No answer');
        });
      } else {
        // Callee: answer the offer.
        Map<String, dynamic>? data;
        for (var i = 0; i < 20; i++) {
          final snap = await _callRef.get();
          data = snap.data();
          if (data != null && data['offer'] is Map) break;
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (data == null || data['offer'] is! Map) {
          await _finish(status: 'ended', logText: null, pop: true);
          return;
        }
        final offer = Map<String, dynamic>.from(data['offer'] as Map);
        await _pc!.setRemoteDescription(RTCSessionDescription(
            (offer['sdp'] ?? '').toString(),
            (offer['type'] ?? 'offer').toString()));
        _remoteSet = true;
        await _flushCandidates();
        final answer = await _pc!.createAnswer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': false,
        });
        await _pc!.setLocalDescription(answer);
        await _callRef.update({
         'answer': {'sdp': answer.sdp, 'type': answer.type},
         'status': 'accepted',
        });
        if (mounted) setState(() => _status = 'Connecting...');
        // If media never connects, do not sit in a silent call.
        _ringTimeout = Timer(const Duration(seconds: 45), () async {
          if (_finished || _connected) return;
          await _finish(
              status: 'ended',
              logText: 'ended',
              pop: true,
              toast: 'Could not connect. Check internet and try again.');
        });
      }
    } catch (_) {
      if (mounted) {
        showToast(context, 'Call failed. Try again.', error: true);
      }
      await _finish(status: 'ended', logText: null, pop: true);
    }
  }

  Future<void> _flushCandidates() async {
    for (final cand in _pendingCandidates) {
      try {
        await _pc?.addCandidate(cand);
      } catch (_) {}
    }
    _pendingCandidates.clear();
  }

  Future<void> _applySpeaker() async {
    try {
      await Helper.setSpeakerphoneOn(_speaker);
    } catch (_) {}
  }

  void _onConnected() {
    stopRingback();
    if (_connected || _finished) return;
    _ringTimeout?.cancel();
    // Re-apply audio routing/mute now that media is flowing.
    _applySpeaker();
    for (final track in _localStream?.getAudioTracks() ?? []) {
      track.enabled = !_muted;
    }
    if (mounted) {
      setState(() {
        _connected = true;
        _status = 'Connected';
      });
    } else {
      _connected = true;
    }
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
    });
  }

  /// Caller writes the call-history system message in chat (once).
  Future<void> _logCall(String status) async {
    if (!widget.isCaller || _logged) return;
    _logged = true;
    await logCallHistory(
        callId: widget.callId,
        caller: widget.me,
        calleeUid: widget.other.uid,
        status: status,
        durationSec: _connected ? _seconds : 0);
  }

  Future<void> _finish({
    required String? status,
    required String? logText,
    required bool pop,
    String? toast,
  }) async {
    if (_finished) return;
    _finished = true;
    stopRingback();
    _ringTimeout?.cancel();
    _ticker?.cancel();
    if (status != null) {
      try {
        await _callRef.update({
          'status': status,
          'durationSec': _connected ? _seconds : 0,
          'endedAt': FieldValue.serverTimestamp(),
        });
      } catch (_) {}
    }
    if (logText != null) await _logCall(logText);
    await _cleanup();
    if (toast != null && mounted) showToast(context, toast);
    if (pop && mounted) Navigator.pop(context);
  }

  Future<void> _cleanup() async {
    await _callSub?.cancel();
    await _candSub?.cancel();
    try {
      for (final track in _localStream?.getTracks() ?? []) {
        await track.stop();
      }
      await _localStream?.dispose();
    } catch (_) {}
    try {
      await _pc?.close();
      await _pc?.dispose();
    } catch (_) {}
    try {
      if (_remoteRendererReady) {
        _remoteRenderer.srcObject = null;
        await _remoteRenderer.dispose();
        _remoteRendererReady = false;
      }
    } catch (_) {}
    try {
      await Helper.setSpeakerphoneOn(false);
    } catch (_) {}
  }

  Future<void> _endCall() async {
    await _finish(
      status: 'ended',
logText: 'ended',
      pop: true,
    );
  }

  void _toggleMute() {
    final tracks = _localStream?.getAudioTracks() ?? [];
    if (tracks.isEmpty) return;
    setState(() => _muted = !_muted);
    for (final t in tracks) {
      t.enabled = !_muted;
    }
  }

  Future<void> _toggleSpeaker() async {
    setState(() => _speaker = !_speaker);
    try {
      await Helper.setSpeakerphoneOn(_speaker);
    } catch (_) {}
  }

  @override
  void dispose() {
    if (!_finished) {
      _finished = true;
      _ringTimeout?.cancel();
      _ticker?.cancel();
      _cleanup();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1B1035), bg],
            ),
          ),
          child: SafeArea(
            child: Column(children: [
              const Spacer(),
              Avatar(user: widget.other, size: 128),
              const SizedBox(height: 22),
              NameWithBadge(user: widget.other, fontSize: 26),
              const SizedBox(height: 8),
              Text(
                _connected
                    ? callDurationLabel(_seconds)
                    : _status,
                style: const TextStyle(color: textDim, fontSize: 16),
              ),
              if (_muted)...[
                const SizedBox(height: 8),
                const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(CupertinoIcons.mic_slash_fill,
                          color: Color(0xFFFF6B6B), size: 16),
                      SizedBox(width: 6),
                      Text('Muted',
                          style: TextStyle(
                              color: Color(0xFFFF6B6B), fontSize: 13.5)),
                    ]),
              ],
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _CallActionButton(
                    icon: _muted
                        ? CupertinoIcons.mic_slash_fill
                        : CupertinoIcons.mic_fill,
                    label: _muted ? 'Unmute' : 'Mute',
                    color: card2,
                    active: _muted,
                    onTap: _toggleMute,
                  ),
                  _CallActionButton(
                    icon: CupertinoIcons.phone_down_fill,
                    label: 'End',
                    color: const Color(0xFFFF3B5C),
                    onTap: _endCall,
                  ),
                  _CallActionButton(
                    icon: CupertinoIcons.speaker_2_fill,
                    label: 'Speaker',
                    color: card2,
                    active: _speaker,
                    onTap: _toggleSpeaker,
                  ),
                ],
              ),
              const SizedBox(height: 56),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Incoming-call push notification (background / app closed).
/// Full-screen intent + Accept/Reject actions; tapping opens the app,
/// which shows the incoming call screen if the call is still ringing.
Future<void> showCallNotification(Map<String, dynamic> data) async {
  final title =
      (data['senderName'] ?? data['title'] ?? 'Lumi Chat').toString();
  final avatarUrl = (data['avatarUrl'] ?? '').toString();
  ByteArrayAndroidBitmap? largeIcon;
  if (avatarUrl.startsWith('http')) {
    try {
      final r = await http
         .get(Uri.parse(avatarUrl))
         .timeout(const Duration(seconds: 3));
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
        largeIcon = ByteArrayAndroidBitmap(r.bodyBytes);
      }
    } catch (_) {}
  }
  await localNotifs.show(
    777001,
    title,
   'Incoming audio call',
    NotificationDetails(
      android: AndroidNotificationDetails(
       'lumi_calls',
       'Calls',
        channelDescription: 'Incoming audio call notifications',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        fullScreenIntent: true,
        ongoing: true,
        autoCancel: false,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 700, 400, 700, 400, 700]),
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        visibility: NotificationVisibility.public,
        timeoutAfter: 45000,
        // FLAG_INSISTENT: ringtone repeats until answered/dismissed.
        additionalFlags: Int32List.fromList([4]),
        largeIcon: largeIcon,
        actions: const <AndroidNotificationAction>[
          AndroidNotificationAction('call_reject', 'Reject',
              showsUserInterface: false, cancelNotification: true),
          AndroidNotificationAction('call_accept', 'Accept',
              showsUserInterface: true, cancelNotification: true),
        ],
      ),
    ),
    payload: jsonEncode(data),
  );
}

/// Reject a ringing call from its push notification (background-safe).
Future<void> rejectCallFromNotification(
    Map<String, dynamic> data) async {
  try {
    final callId = (data['callId'] ?? '').toString();
    if (callId.isEmpty) return;
    await db.collection('calls').doc(callId).update({
     'status': 'rejected',
     'endedAt': FieldValue.serverTimestamp(),
    });
  } catch (_) {}
}

Future<void> cancelCallNotification() async {
  try {
    await localNotifs.cancel(777001);
  } catch (_) {}
}
