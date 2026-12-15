part of 'main.dart';

// Messenger-style notifications: avatar, Like + inline Reply.

@pragma('vm:entry-point')
Future<void> _bgHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  // Chat/group pushes are data-only (see worker.js): build the rich
  // Messenger-style notification here, with avatar + Like/Reply actions.
  if (message.data['type'] == 'chat' || message.data['type'] == 'group') {
    // Phone received it (app closed/background): delivered ack first,
    // so sender sees 2 ticks even before the app is opened.
    await ackDelivered(message.data);
    await initLocalNotifs();
    await showChatNotification(message.data);
  } else if (message.data['type'] == 'call') {
    await initLocalNotifs();
    await showCallNotification(message.data);
  }
}

/// Delivered ack: receiver phone got the push. One batch write
/// (message + parent last-message fields for chat-list ticks).
/// No read needed; arrayUnion is idempotent.
Future<void> ackDelivered(Map<String, dynamic> data) async {
  try {
    final meUid = auth.currentUser?.uid;
    final messageId = (data['messageId'] ?? '').toString();
    final senderUid = (data['senderUid'] ?? '').toString();
    if (meUid == null || messageId.isEmpty || senderUid == meUid) return;
    final batch = db.batch();
    if (data['type'] == 'group') {
      final gid = (data['groupId'] ?? '').toString();
      if (gid.isEmpty) return;
      final gRef = db.collection('groups').doc(gid);
      batch.update(gRef.collection('groupMessages').doc(messageId), {
        'deliveredTo': FieldValue.arrayUnion([meUid]),
        'deliveredAt': FieldValue.serverTimestamp(),
      });
      batch.update(gRef, {
        'lastDeliveredTo': FieldValue.arrayUnion([meUid]),
      });
    } else {
      final convId = (data['convId'] ?? '').toString();
      if (convId.isEmpty) return;
      final cRef = db.collection('conversations').doc(convId);
      batch.update(cRef.collection('messages').doc(messageId), {
        'deliveredTo': FieldValue.arrayUnion([meUid]),
        'deliveredAt': FieldValue.serverTimestamp(),
      });
      batch.update(cRef, {
        'lastDeliveredTo': FieldValue.arrayUnion([meUid]),
      });
    }
    await batch.commit();
  } catch (_) {}
}

/// Tap / action handling for local notifications (foreground isolate).
void _onNotifResponse(NotificationResponse response) {
  final payload = response.payload;
  if (payload == null || payload.isEmpty) return;
  Map<String, dynamic> data;
  try {
    data = Map<String, dynamic>.from(jsonDecode(payload) as Map);
  } catch (_) {
    return;
  }
  if (response.actionId == 'reply' || response.actionId == 'like') {
    handleNotificationAction(data, response.actionId!, response.input);
    return;
  }
  if (response.actionId == 'call_reject') {
    cancelCallNotification();
    rejectCallFromNotification(data);
    return;
  }
  if (response.actionId == 'call_accept') {
    openIncomingCallFromPush(data, accept: true);
    return;
  }
  handleNotificationData(data);
}

/// Background-isolate action handler (Reply / Like while app is closed).
@pragma('vm:entry-point')
Future<void> _onBgNotifResponse(NotificationResponse response) async {
  await Firebase.initializeApp();
  final payload = response.payload;
  if (payload == null || payload.isEmpty) return;
  try {
    final data = Map<String, dynamic>.from(jsonDecode(payload) as Map);
    if (response.actionId == 'reply' || response.actionId == 'like') {
      await handleNotificationAction(
          data, response.actionId!, response.input);
    } else if (response.actionId == 'call_reject') {
      await rejectCallFromNotification(data);
    }
  } catch (_) {}
}

Future<void> initLocalNotifs() async {
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  await localNotifs.initialize(
    const InitializationSettings(android: androidInit),
    onDidReceiveNotificationResponse: _onNotifResponse,
    onDidReceiveBackgroundNotificationResponse: _onBgNotifResponse,
  );
  // Create channels up front so the call channel exists with MAX
  // importance (heads-up + full-screen) before the first call arrives.
  // Note: if a channel was already created on a phone with lower
  // importance, Android keeps the old setting until app data is
  // cleared or the user raises it in system settings.
  try {
    final android = localNotifs.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        'lumi_calls',
        'Calls',
        description: 'Incoming audio call notifications',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
      ),
    );
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        'lumi_chat_messages',
        'Messages',
        description: 'Chat message notifications',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      ),
    );
  } catch (_) {}
}

/// Messenger-style chat notification: sender avatar as large icon,
/// Like + inline Reply actions.
Future<void> showChatNotification(Map<String, dynamic> data) async {
  final title = (data['title'] ?? data['senderName'] ?? 'Lumi Chat').toString();
  final body = (data['body'] ?? '').toString();
  final avatarUrl = (data['avatarUrl'] ?? '').toString();
  ByteArrayAndroidBitmap? largeIcon;
  if (avatarUrl.startsWith('http')) {
    try {
      final r = await http
         .get(Uri.parse(avatarUrl))
         .timeout(const Duration(seconds: 5));
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
        largeIcon = ByteArrayAndroidBitmap(r.bodyBytes);
      }
    } catch (_) {}
  }
  final id = ((data['convId'] ?? data['groupId'] ?? title).toString())
     .hashCode
     .abs() %
      100000;
  await localNotifs.show(
    id,
    title,
    body,
    NotificationDetails(
      android: AndroidNotificationDetails(
       'lumi_chat_messages',
       'Messages',
        channelDescription: 'Chat message notifications',
        importance: Importance.high,
        priority: Priority.high,
        largeIcon: largeIcon,
        styleInformation:
            BigTextStyleInformation(body, contentTitle: title),
        actions: const <AndroidNotificationAction>[
          AndroidNotificationAction('like', 'Like',
              showsUserInterface: false),
          AndroidNotificationAction('reply', 'Reply',
              showsUserInterface: false,
              inputs: <AndroidNotificationActionInput>[
                AndroidNotificationActionInput(label: 'Reply...'),
              ]),
        ],
      ),
    ),
    payload: jsonEncode(data),
  );
}

/// Handle inline Reply / Like from a chat notification. Works in the
/// background isolate too (Firebase already initialised by caller).
Future<void> handleNotificationAction(
    Map<String, dynamic> data, String actionId, String? input) async {
  try {
    final meUid = auth.currentUser?.uid;
    if (meUid == null) return;
    final meUser = await cachedUser(meUid);
    final meName = meUser?.name ?? 'Me';
    final mePhoto = meUser?.photoUrl ?? '';
    final isGroup = data['type'] == 'group';
    final groupId = (data['groupId'] ?? '').toString();
    final otherUid =
        (data['chatUid'] ?? data['senderUid'] ?? data['fromUid'] ?? '')
           .toString();
    final messageId = (data['messageId'] ?? '').toString();

    if (actionId == 'like') {
      if (messageId.isEmpty) return;
      final ref = isGroup
          ? db
             .collection('groups')
             .doc(groupId)
             .collection('groupMessages')
             .doc(messageId)
          : db
             .collection('conversations')
             .doc((data['convId'] ?? convIdFor(meUid, otherUid)).toString())
             .collection('messages')
             .doc(messageId);
      await ref.update({'reactions.$meUid': '❤️'});
      return;
    }
    // Inline reply
    final text = (input ?? '').trim();
    if (text.isEmpty) return;
    if (isGroup) {
      if (groupId.isEmpty) return;
      final gRef = db.collection('groups').doc(groupId);
      await gRef.collection('groupMessages').add({
       'senderId': meUid,
       'senderName': meName,
       'senderPhoto': mePhoto,
       'text': text,
       'type': 'text',
       'imageUrl': '',
       'audioUrl': '',
       'durationSec': 0,
       'seenBy': [meUid],
       'deliveredTo': [meUid],
       'createdAt': FieldValue.serverTimestamp(),
      });
      final g = await gRef.get();
      final members = List<String>.from(g.data()?['members'] ?? const []);
      await gRef.update({
       'lastMessage': '$meName: $text',
       'lastTime': FieldValue.serverTimestamp(),
        for (final m in members)
          if (m != meUid) 'unread.$m': FieldValue.increment(1),
       'unread.$meUid': 0,
      });
    } else {
      if (otherUid.isEmpty) return;
      final convRef = db
         .collection('conversations')
         .doc((data['convId'] ?? convIdFor(meUid, otherUid)).toString());
      await convRef.set({
       'participants': sortedPair(meUid, otherUid),
      }, SetOptions(merge: true));
      await convRef.collection('messages').add({
       'senderId': meUid,
       'senderName': meName,
       'text': text,
       'type': 'text',
       'imageUrl': '',
       'audioUrl': '',
       'durationSec': 0,
       'seenBy': [meUid],
       'deliveredTo': [meUid],
       'createdAt': FieldValue.serverTimestamp(),
      });
      await convRef.set({
       'participants': sortedPair(meUid, otherUid),
       'lastMessage': text,
       'lastTime': FieldValue.serverTimestamp(),
       'unread': {otherUid: FieldValue.increment(1), meUid: 0},
      }, SetOptions(merge: true));
      // Notify the other side about the reply.
      pushNotify(otherUid, meName, text,
          data: {'type': 'chat', 'chatUid': meUid},
          avatarUrl: mePhoto,
          senderUid: meUid,
          senderName: meName,
          convId: convRef.id);
    }
  } catch (_) {}
}

Future<void> setupNotifications() async {
  FirebaseMessaging.onBackgroundMessage(_bgHandler);
  await initLocalNotifs();
  // App was terminated and user tapped a local notification (e.g. an
  // incoming call): onDidReceiveNotificationResponse does not fire for
  // the launch tap, so read the launch details explicitly.
  try {
    final launch = await localNotifs.getNotificationAppLaunchDetails();
    final resp = launch?.notificationResponse;
    if (launch?.didNotificationLaunchApp == true && resp != null) {
      Future.delayed(
          const Duration(seconds: 1), () => _onNotifResponse(resp));
    }
  } catch (_) {}
  FirebaseMessaging.onMessageOpenedApp.listen(
      (m) => handleNotificationData(m.data));
  FirebaseMessaging.instance.getInitialMessage().then((m) {
    if (m != null) {
      Future.delayed(const Duration(seconds: 1),
          () => handleNotificationData(m.data));
    }
  });
  await FirebaseMessaging.instance.requestPermission();
  try {
    final android = localNotifs.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
    // Android 14+: full-screen call screen needs this grant. Ask once;
    // if denied, calls still arrive as heads-up notifications.
    if (!prefBool('askedFullScreenIntent', def: false)) {
      await setPref('askedFullScreenIntent', true);
      await android?.requestFullScreenIntentPermission();
    }
  } catch (_) {}
  FirebaseMessaging.onMessage.listen((m) async {
    if (m.data['type'] == 'chat' || m.data['type'] == 'group') {
      ackDelivered(m.data);
      await playNotifSound();
      await playReceivedSound();
      vibratePattern();
      await showChatNotification(m.data);
      return;
    }
    if (m.data['type'] == 'call') {
      // App open: open the incoming screen directly from the push.
      // (Previously this relied only on the Firestore watcher; if that
      // listener was not mounted yet, nothing showed at all.)
      final opened = await openIncomingCallFromPush(m.data);
      if (!opened) await showCallNotification(m.data);
      return;
    }
    final n = m.notification;
    final title = n?.title ?? (m.data['title'] ?? 'Lumi Chat').toString();
    final body = n?.body ?? (m.data['body'] ?? '').toString();
    if (body.isEmpty && n == null) return;
    await playNotifSound();
    vibratePattern();
    localNotifs.show(
      m.hashCode,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
         'lumi_chat_messages',
         'Messages',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      payload: jsonEncode(m.data),
    );
  });
}
