part of 'main.dart';

// ---------------------------------------------------------------------------
// Settings + extra working features. Every toggle here is read by real code:
//  - accent/fontSize/amoled: LumiApp theme + GradientButton
//  - activityStatus/lastSeenPrivacy: presence writes in AuthGate
//  - typingPrivacy/readReceipts: ChatPage
//  - notify_*: createNotification checks receiver's settings map
//  - dataSaver: image pick maxWidth/quality
//  - chatWallpaper: ChatPage background
// Settings sync to users/{uid}.settings so other devices/senders respect
// notification + mute/restrict/hide-story lists.
// ---------------------------------------------------------------------------

Future<void> setSetting(AppUser me, String key, dynamic value) async {
  await setPref(key, value);
  try {
    await db.collection('users').doc(me.uid).set({
     'settings': {key: value}
    }, SetOptions(merge: true));
  } catch (_) {}
}

List<String> settingList(Map<String, dynamic>? settings, String key) =>
    List<String>.from(settings?[key] ?? const []);

class SettingsPage extends StatefulWidget {
  final AppUser me;
  const SettingsPage({super.key, required this.me});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppUser get me => widget.me;

  Widget _toggle(String key, String title, String sub, IconData icon,
      {bool def = true, Color color = purple}) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: appPrefs,
      builder: (_, __, ___) => MenuRow(
        icon: icon,
        title: title,
        subtitle: sub,
        color: color,
        trailing: LumiSwitch(
          value: prefBool(key, def: def),
          onChanged: (v) async {
            await setSetting(me, key, v);
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  void _go(Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: Text('Settings',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 30),
        children: [
          GlowCard(
            child: Row(children: [
              Avatar(user: me, size: 58),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NameWithBadge(user: me, fontSize: 18),
                      Text('@${me.username}',
                          style: TextStyle(color: textDim)),
                    ]),
              ),
            ]),
          ),
          const SectionTitle('Appearance'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              MenuRow(
                  icon: CupertinoIcons.paintbrush_fill,
                  title: 'Accent color',
                  subtitle: prefString('accent', def: 'Violet'),
                  color: accentColors.$1,
                  onTap: () async {
                    await lumiSheet<void>(context,
                        title: 'Accent color',
                        child: Wrap(spacing: 10, runSpacing: 10, children: [
                          for (final o in accentOptions)
                            GestureDetector(
                              onTap: () async {
                                await setSetting(me, 'accent', o.$1);
                                if (context.mounted) Navigator.pop(context);
                                if (mounted) setState(() {});
                              },
                              child: Container(
                                width: 52,
                                height: 52,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                      colors: [o.$2, o.$3]),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                      color: prefString('accent',
                                                  def: 'Violet') ==
                                              o.$1
                                          ? purple2
                                          : Colors.transparent,
                                      width: 2.5),
                                ),
                                child: prefString('accent', def: 'Violet') ==
                                        o.$1
                                    ? const Icon(CupertinoIcons.checkmark,
                                        color: Colors.white)
                                    : null,
                              ),
                            ),
                        ]));
                    if (mounted) setState(() {});
                  }),
              MenuRow(
                  icon: CupertinoIcons.textformat_size,
                  title: 'Font size',
                  subtitle:
                     '${(prefDouble('fontScale') * 100).round()}% — applies everywhere',
                  onTap: () async {
                    var v = prefDouble('fontScale');
                    await lumiSheet<void>(context,
                        title: 'Font size',
                        child: StatefulBuilder(
                            builder: (ctx, setSheet) => Column(children: [
                                  Slider(
                                    value: v,
                                    min: 0.85,
                                    max: 1.3,
                                    divisions: 9,
                                    activeColor: accentColors.$1,
                                    label: '${(v * 100).round()}%',
                                    onChanged: (x) =>
                                        setSheet(() => v = x),
                                  ),
                                  Text('Preview text Aa Bb Cc',
                                      style: TextStyle(
                                          color: textMain,
                                          fontSize: 17 * v)),
                                  const SizedBox(height: 16),
                                  GradientButton(
                                      label: 'Apply',
                                      onTap: () async {
                                        await setSetting(me, 'fontScale', v);
                                        if (ctx.mounted) Navigator.pop(ctx);
                                      }),
                                ])));
                    if (mounted) setState(() {});
                  }),
              _toggle('amoled', 'AMOLED black',
                 'Dark theme with pure black background',
                  CupertinoIcons.moon_fill,
                  def: false, color: const Color(0xFF9AA3C7)),
              MenuRow(
                  icon: CupertinoIcons.photo_fill,
                  title: 'Chat wallpaper',
                  subtitle: prefString('chatWallpaper', def: 'Default'),
                  color: const Color(0xFFEC4899),
                  onTap: () async {
                    const options = [
                     'Default',
                     'Midnight',
                     'Ocean',
                     'Sunset',
                     'Forest',
                     'Royal'
                    ];
                    await lumiSheet<void>(context,
                        title: 'Chat wallpaper',
                        child: Column(children: [
                          for (final o in options)
                            MenuRow(
                                icon: CupertinoIcons.photo,
                                title: o,
                                color: chatWallpaperColor(o),
                                trailing: prefString('chatWallpaper',
                                            def: 'Default') ==
                                        o
                                    ? const Icon(CupertinoIcons.checkmark,
                                        color: purple)
                                    : null,
                                onTap: () async {
                                  await setSetting(me, 'chatWallpaper', o);
                                  if (context.mounted) Navigator.pop(context);
                                  if (mounted) setState(() {});
                                }),
                        ]));
                    if (mounted) setState(() {});
                  }),
              _toggle('dataSaver', 'Data saver',
                 'Upload smaller photos to save data',
                  CupertinoIcons.arrow_down_circle_fill,
                  def: false, color: const Color(0xFF2DD4BF)),
            ]),
          ),
          const SectionTitle('Privacy'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              StreamBuilder<AppUser?>(
                stream: userStream(me.uid),
                builder: (context, snap) {
                  final u = snap.data ?? me;
                  return Column(children: [
                    MenuRow(
                      icon: CupertinoIcons.lock_fill,
                      title: 'Private account',
                      subtitle: u.isPrivate
                          ? 'Only approved followers see your posts, stories and lists'
                          : 'Anyone can see your posts and follow you',
                      color: const Color(0xFFEC4899),
                      trailing: LumiSwitch(
                        value: u.isPrivate,
                        onChanged: (v) async {
                          if (v) {
                            final ok = await confirmDialog(
                                context,
                                'Make account private?',
                                'New followers will need your approval. Your posts, stories and follower lists will be hidden from people who do not follow you.',
                                action: 'Make private');
                            if (!ok) return;
                          }
                          await db.collection('users').doc(me.uid).update(
                              {'isPrivate': v});
                          if (!v) {
                            // Going public approves pending follow requests.
                            final reqs = await db
                                .collection('followRequests')
                                .where('toUid', isEqualTo: me.uid)
                                .limit(100)
                                .get();
                            if (reqs.docs.isNotEmpty) {
                              final batch = db.batch();
                              for (final r in reqs.docs) {
                                final from =
                                    r.data()['fromUid'].toString();
                                batch.set(
                                    db
                                        .collection('follows')
                                        .doc('${from}_${me.uid}'),
                                    {
                                      'followerUid': from,
                                      'followingUid': me.uid,
                                      'createdAt':
                                          FieldValue.serverTimestamp(),
                                    });
                                batch.delete(r.reference);
                              }
                              await batch.commit();
                            }
                          }
                          if (context.mounted) {
                            showToast(context,
                                v ? 'Account is now private' : 'Account is now public');
                          }
                        },
                      ),
                    ),
                    MenuRow(
                      icon: CupertinoIcons.person_2_fill,
                      title: 'Follower list visibility',
                      subtitle: switch (u.listVisibility) {
                        'only_me' => 'Only me',
                        'followers' => 'Followers only',
                        _ => 'Everyone',
                      },
                      color: purple,
                      onTap: () async {
                        await lumiSheet<void>(context,
                            title: 'Follower list visibility',
                            child: Column(children: [
                              for (final o in const [
                                ('everyone', 'Everyone',
                                    'Anyone can see your follower and following lists'),
                                ('followers', 'Followers only',
                                    'Only people who follow you can see the lists'),
                                ('only_me', 'Only me',
                                    'Nobody else can see your lists'),
                              ])
                                MenuRow(
                                    icon: CupertinoIcons.eye_fill,
                                    title: o.$2,
                                    subtitle: o.$3,
                                    trailing: u.listVisibility == o.$1
                                        ? const Icon(
                                            CupertinoIcons.checkmark,
                                            color: purple)
                                        : null,
                                    onTap: () async {
                                      await db
                                          .collection('users')
                                          .doc(me.uid)
                                          .update({
                                        'followerListVisibility': o.$1
                                      });
                                      if (context.mounted) {
                                        Navigator.pop(context);
                                        showToast(context,
                                            'Follower list: ${o.$2}');
                                      }
                                    }),
                            ]));
                      },
                    ),
                    if (me.isAdmin)
                      MenuRow(
                        icon: CupertinoIcons.person_2_fill,
                        title: 'Display counts (admin)',
                        subtitle: u.displayFollowers >= 0
                            ? 'Followers shown as ${formatCount(u.displayFollowers)}'
                            : 'Set shown follower / following / post counts',
                        color: const Color(0xFFF5C542),
                        onTap: () => showDisplayCountsDialog(context, u),
                      ),
                  ]);
                },
              ),
              _toggle('activityStatus', 'Activity status',
                 'Show when you are online', CupertinoIcons.circle_fill,
                  color: const Color(0xFF22C55E)),
              _toggle('lastSeenPrivacy', 'Show last seen',
                 'Others can see when you were last active',
                  CupertinoIcons.clock_fill),
              _toggle('typingPrivacy', 'Typing indicator',
                 'Others see when you are typing',
                  CupertinoIcons.text_bubble_fill),
              _toggle('readReceipts', 'Read receipts',
                 'Send seen ticks in chats',
                  CupertinoIcons.checkmark_circle_fill,
                  color: const Color(0xFF38BDF8)),
              MenuRow(
                  icon: CupertinoIcons.bell_slash_fill,
                  title: 'Muted users',
                  subtitle: 'Their notifications are silenced',
                  color: const Color(0xFFF5C542),
                  onTap: () => _go(UserListSettingPage(
                      me: me,
                      settingKey: 'mutedUsers',
                      title: 'Muted users'))),
              MenuRow(
                  icon: CupertinoIcons.hand_raised_fill,
                  title: 'Restricted accounts',
                  subtitle: 'Their messages go to Message requests',
                  color: const Color(0xFFFF6B6B),
                  onTap: () => _go(UserListSettingPage(
                      me: me,
                      settingKey: 'restrictedUsers',
                      title: 'Restricted accounts'))),
              MenuRow(
                  icon: CupertinoIcons.eye_slash_fill,
                  title: 'Hide story from',
                  subtitle: 'These users cannot see your stories',
                  color: const Color(0xFFEC4899),
                  onTap: () => _go(UserListSettingPage(
                      me: me,
                      settingKey: 'hideStoryFrom',
                      title: 'Hide story from'))),
              MenuRow(
                  icon: CupertinoIcons.heart_fill,
                  title: 'Close friends',
                  subtitle: 'Edit your close friends list',
                  color: const Color(0xFF34D399),
                  onTap: () => _go(CloseFriendsEditPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.text_badge_minus,
                  title: 'Comment filter words',
                  subtitle: 'Comments with these words are hidden for you',
                  onTap: () async {
                    final cur =
                        List<String>.from(appPrefs.value['commentFilter'] ?? const []);
                    final t = await lumiTextDialog(context, title: 'Comment filter words',
                        hint: 'word1, word2',
                        initial: cur.join(', '),
                        maxLines: 2);
                    if (t == null) return;
                    final words = t
                       .split(',')
                       .map((e) => e.trim().toLowerCase())
                       .where((e) => e.isNotEmpty)
                       .toList();
                    await setSetting(me, 'commentFilter', words);
                    if (context.mounted) {
                      showToast(context, 'Comment filter saved');
                    }
                  }),
            ]),
          ),
          const SectionTitle('Notifications'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              _toggle('notify_chat', 'Message notifications',
                 'Chats and groups', CupertinoIcons.chat_bubble_2_fill),
              _toggle('notify_social', 'Social notifications',
                 'Likes, comments, follows', CupertinoIcons.heart_fill,
                  color: const Color(0xFFEC4899)),
              _toggle('notify_friend', 'Friend notifications',
                 'Friend and follow requests',
                  CupertinoIcons.person_2_fill,
                  color: const Color(0xFF2DD4BF)),
              _toggle('notify_story', 'Story notifications',
                 'Story likes and answers', CupertinoIcons.circle_grid_hex_fill,
                  color: const Color(0xFFF5C542)),
              _toggle('notify_call', 'Call notifications',
                 'Incoming audio calls', CupertinoIcons.phone_fill,
                  color: const Color(0xFF22C55E)),
            ]),
          ),
          const SectionTitle('Chats & messages'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              MenuRow(
                  icon: CupertinoIcons.star_fill,
                  title: 'Starred messages',
                  color: const Color(0xFFF5C542),
                  onTap: () => _go(StarredMessagesPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.bookmark_fill,
                  title: 'Saved messages',
                  subtitle: 'Your private notes chat',
                  color: const Color(0xFF38BDF8),
                  onTap: () => _go(SavedMessagesPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.clock_fill,
                  title: 'Scheduled messages',
                  subtitle: 'Send later, automatically on app open',
                  onTap: () => _go(ScheduledMessagesPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.bell_fill,
                  title: 'Reminders',
                  color: const Color(0xFFEC4899),
                  onTap: () => _go(RemindersPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.search,
                  title: 'Search all messages',
                  onTap: () => _go(GlobalMessageSearchPage(me: me))),
            ]),
          ),
          const SectionTitle('Profile & insights'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              MenuRow(
                  icon: CupertinoIcons.chart_bar_fill,
                  title: 'Post insights',
                  subtitle: 'Likes, comments and views on your posts',
                  color: const Color(0xFFEC4899),
                  onTap: () => _go(PostInsightsPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.circle_grid_hex_fill,
                  title: 'Story insights',
                  subtitle: 'Viewers and likes on your stories',
                  color: const Color(0xFFF5C542),
                  onTap: () => _go(StoryInsightsPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.archivebox_fill,
                  title: 'Story archive',
                  subtitle: 'Your expired stories',
                  onTap: () => _go(StoryArchivePage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.eye_fill,
                  title: 'Profile views',
                  subtitle: 'How many times your profile was opened',
                  color: const Color(0xFF38BDF8),
                  onTap: () async {
                    final d =
                        await db.collection('users').doc(me.uid).get();
                    final n = (d.data()?['profileViews'] as num?)?.toInt() ?? 0;
                    if (!context.mounted) return;
                    await lumiDialog<void>(context,
                        title: 'Profile views',
                        subtitle: 'Your profile was opened $n times.',
                        child: Text('$n',
                            style: TextStyle(
                                color: textMain,
                                fontSize: 42,
                                fontWeight: FontWeight.w900)));
                  }),
              MenuRow(
                  icon: CupertinoIcons.gift_fill,
                  title: 'Birthday',
                  subtitle: prefString('birthday').isEmpty
                      ? 'Set your birthday (friends get a banner)'
                      : prefString('birthday'),
                  color: const Color(0xFFEC4899),
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: now,
                      firstDate: DateTime(now.year - 100),
                      lastDate: now,
                      builder: (ctx, child) => Theme(
                          data: Theme.of(ctx).copyWith(
                              colorScheme: Theme.of(ctx)
                                  .colorScheme
                                  .copyWith(primary: purple, surface: card)),
                          child: child!),
                    );
                    if (picked == null) return;
                    final s =
                       '${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                    await setSetting(me, 'birthday', s);
                    await db
                       .collection('users')
                       .doc(me.uid)
                       .update({'birthday': s});
                    if (context.mounted) showToast(context, 'Birthday saved ');
                    if (mounted) setState(() {});
                  }),
              MenuRow(
                  icon: CupertinoIcons.link,
                  title: 'Profile link',
                  subtitle: prefString('profileLink').isEmpty
                      ? 'Add a website link to your profile'
                      : prefString('profileLink'),
                  onTap: () async {
                    final t = await lumiTextDialog(context, title: 'Profile link',
                        hint: 'https://...',
                        initial: prefString('profileLink'));
                    if (t == null) return;
                    await setSetting(me, 'profileLink', t);
                    await db
                       .collection('users')
                       .doc(me.uid)
                       .update({'profileLink': t});
                    if (context.mounted) showToast(context, 'Link saved');
                    if (mounted) setState(() {});
                  }),
              MenuRow(
                  icon: CupertinoIcons.at,
                  title: 'Change username',
                  subtitle: 'Once every 30 days',
                  onTap: () => changeUsernameFlow(context, me)),
            ]),
          ),
          const SectionTitle('Account & security'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              MenuRow(
                  icon: CupertinoIcons.lock_shield_fill,
                  title: 'Two-step PIN',
                  subtitle: prefString('twoStepPinHash').isEmpty
                      ? 'Ask a PIN when the app opens'
                      : 'PIN is ON — tap to change/remove',
                  color: const Color(0xFFF5C542),
                  onTap: () => twoStepPinFlow(context, me)),
              MenuRow(
                  icon: CupertinoIcons.lock_fill,
                  title: 'Chat lock PIN',
                  subtitle: 'Lock individual chats',
                  onTap: () => promptSetPin(context, me)),
              MenuRow(
                  icon: CupertinoIcons.list_bullet,
                  title: 'Login activity',
                  subtitle: 'Recent logins on this account',
                  trailing: SettingsRowDot(
                      uid: me.uid, types: const ['login_alert']),
                  onTap: () => _go(LoginActivityPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.device_phone_portrait,
                  title: 'Devices',
                  subtitle: 'Signed-in devices, remote logout',
                  color: const Color(0xFF2DD4BF),
                  trailing: SettingsRowDot(
                      uid: me.uid,
                      types: const ['login_alert', 'device']),
                  onTap: () => _go(DevicesPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.person_crop_circle_badge_plus,
                  title: 'Invite friends',
                  subtitle: 'Copy an invite message',
                  color: const Color(0xFF2DD4BF),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(
                        text:
                           'Join me on Lumi Chat! My username is @${me.username} '));
                    if (context.mounted) {
                      showToast(context, 'Invite copied — share it anywhere');
                    }
                  }),
              MenuRow(
                  icon: CupertinoIcons.arrow_down_doc_fill,
                  title: 'Download my data',
                  subtitle: 'Copy your profile data as JSON',
                  onTap: () async {
                    final d =
                        await db.collection('users').doc(me.uid).get();
                    final data = Map<String, dynamic>.from(d.data() ?? {});
                    data.remove('fcmToken');
                    await Clipboard.setData(ClipboardData(
                        text: const JsonEncoder.withIndent(' ')
                           .convert(data.map((k, v) => MapEntry(
                                k, v is Timestamp ? v.toDate().toIso8601String() : v)))));
                    if (context.mounted) {
                      showToast(context, 'Your data copied as JSON');
                    }
                  }),
              MenuRow(
                  icon: CupertinoIcons.trash_fill,
                  title: 'Clear cache',
                  subtitle: 'Delete temporary files',
                  color: const Color(0xFFF59E0B),
                  onTap: () async {
                    final dir = await getTemporaryDirectory();
                    var freed = 0;
                    try {
                      await for (final e in dir.list()) {
                        if (e is File) {
                          freed += await e.length();
                          await e.delete();
                        }
                      }
                    } catch (_) {}
                    if (context.mounted) {
                      showToast(
                          context, 'Cache cleared (${fmtBytes(freed)})');
                    }
                  }),
              MenuRow(
                  icon: CupertinoIcons.chart_pie_fill,
                  title: 'Storage usage',
                  subtitle: 'App documents + cache size',
                  onTap: () async {
                    var total = 0;
                    for (final dir in [
                      await getApplicationDocumentsDirectory(),
                      await getTemporaryDirectory()
                    ]) {
                      try {
                        await for (final e
                            in dir.list(recursive: true)) {
                          if (e is File) total += await e.length();
                        }
                      } catch (_) {}
                    }
                    if (!context.mounted) return;
                    await lumiDialog<void>(context,
                        title: 'Storage usage',
                        subtitle: 'Lumi Chat is using ${fmtBytes(total)} '
                           'on this phone (documents + cache).',
                        child: Text(fmtBytes(total),
                            style: TextStyle(
                                color: textMain,
                                fontSize: 36,
                                fontWeight: FontWeight.w900)));
                  }),
              MenuRow(
                  icon: CupertinoIcons.person_crop_circle_badge_xmark,
                  title: 'Delete account',
                  subtitle: 'Permanent — profile and login removed',
                  color: const Color(0xFFFF6B6B),
                  onTap: () => deleteAccountFlow(context, me)),
            ]),
          ),

          const SectionTitle('Mail & account'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              MenuRow(
                  icon: CupertinoIcons.mail,
                  title: 'Mail inbox',
                  subtitle: 'Inbox, sent, starred, trash',
                  color: const Color(0xFFEC4899),
                  trailing: MailUnreadBadge(me: me),
                  onTap: () => _go(MailPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.pencil,
                  title: 'Compose mail',
                  color: const Color(0xFF38BDF8),
                  onTap: () => _go(ComposeMailPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.nosign,
                  title: 'Blocked users',
                  color: const Color(0xFFFF6B6B),
                  onTap: () => _go(BlockedUsersPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.qrcode,
                  title: 'My QR code',
                  onTap: () => showQrProfile(context, me)),
              MenuRow(
                  icon: CupertinoIcons.checkmark_seal_fill,
                  title: 'Get verified',
                  subtitle: 'Apply for the verified badge',
                  color: const Color(0xFF38BDF8),
                  trailing: SettingsRowDot(
                      uid: me.uid,
                      types: const ['verified', 'appeal', 'ban']),
                  onTap: () => requestVerified(context, me)),
              MenuRow(
                  icon: CupertinoIcons.arrow_2_circlepath,
                  title: 'Switch account',
                  onTap: () => _go(SwitchAccountPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.lock_shield_fill,
                  title: 'Change password',
                  color: const Color(0xFFF5C542),
                  trailing: SettingsRowDot(
                      uid: me.uid,
                      types: const ['password', 'security']),
                  onTap: () => changePasswordFlow(context, me)),
              MenuRow(
                  icon: CupertinoIcons.mail,
                  title: 'Forgot password',
                  subtitle: 'Send a reset email',
                  onTap: () => forgotPasswordFlow(context)),
              MenuRow(
                  icon: CupertinoIcons.wrench_fill,
                  title: 'Tools',
                  subtitle: 'Password generator, username ideas, more',
                  color: const Color(0xFF2DD4BF),
                  onTap: () => _go(LumiToolsPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.square_arrow_right,
                  title: 'Log out',
                  color: const Color(0xFFFF6B6B),
                  onTap: () async {
                    final ok = await confirmDialog(context, 'Log out?',
                        'Are you sure you want to log out?',
                        action: 'Log out', destructive: true);
                    if (ok) {
                      try {
                        await db.collection('users').doc(me.uid).set({
                          'online': false,
                          'lastSeen': FieldValue.serverTimestamp(),
                        }, SetOptions(merge: true));
                      } catch (_) {}
                      await lumiSignOut();
                    }
                  }),
            ]),
          ),
          const SectionTitle('Sounds & more'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: SoundSettingsSection(me: me),
          ),
          const SectionTitle('Help'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(children: [
              MenuRow(
                  icon: CupertinoIcons.question_circle_fill,
                  title: 'Help & FAQ',
                  onTap: () => _go(const HelpPage())),
              MenuRow(
                  icon: CupertinoIcons.info_circle_fill,
                  title: 'About Lumi Chat',
                  subtitle: 'Version $realVersionName ($realVersionCode)',
                  trailing: const UpdateRowDot(),
                  onTap: () => _go(const AboutPage())),
            ]),
          ),
        ],
      ),
    );
  }
}

Color chatWallpaperColor([String? name]) => switch (name ?? prefString('chatWallpaper', def: 'Default')) {
     'Midnight' => const Color(0xFF070B1E),
     'Ocean' => const Color(0xFF062A3A),
     'Sunset' => const Color(0xFF2E1226),
     'Forest' => const Color(0xFF0B2417),
     'Royal' => const Color(0xFF1D1033),
      _ => bg,
    };

Future<void> changeUsernameFlow(BuildContext context, AppUser me) async {
  final d = await db.collection('users').doc(me.uid).get();
  final changedAt = d.data()?['usernameChangedAt'] as Timestamp?;
  if (changedAt != null &&
      DateTime.now().difference(changedAt.toDate()).inDays < 30) {
    final left =
        30 - DateTime.now().difference(changedAt.toDate()).inDays;
    if (context.mounted) {
      showToast(context, 'You can change username again in $left days',
          error: true);
    }
    return;
  }
  if (!context.mounted) return;
  final t = await lumiTextDialog(context, title: 'Change username',
      hint: 'new username', initial: me.username);
  if (t == null || t.isEmpty || t == me.username) return;
  final name = t.toLowerCase();
  if (!RegExp(r'^[a-z0-9_.]+$').hasMatch(name) || name.length < 3) {
    if (context.mounted) showToast(context, 'Invalid username', error: true);
    return;
  }
  final taken = await db
     .collection('users')
     .where('username', isEqualTo: name)
     .limit(1)
     .get();
  if (taken.docs.isNotEmpty) {
    if (context.mounted) {
      showToast(context, 'Username already taken', error: true);
    }
    return;
  }
  try {
    await db.collection('users').doc(me.uid).update({
     'username': name,
     'usernameChangedAt': FieldValue.serverTimestamp(),
    });
    if (context.mounted) showToast(context, 'Username changed to @$name');
  } catch (e) {
    if (context.mounted) showToast(context, e.toString(), error: true);
  }
}

String pinHash(String uid, String pin) {
  var h = 5381;
  final s = '$uid:$pin:lumi';
  for (final c in s.codeUnits) {
    h = ((h * 33) ^ c) & 0x7fffffff;
  }
  return h.toString();
}

Future<void> twoStepPinFlow(BuildContext context, AppUser me) async {
  final has = prefString('twoStepPinHash').isNotEmpty;
  if (has) {
    final ok = await lumiConfirm(context, 'Two-step PIN is ON',
       'Remove it, or set a new PIN?',
        action: 'Remove PIN', destructive: true);
    if (ok) {
      await setPref('twoStepPinHash', '');
      if (context.mounted) showToast(context, 'Two-step PIN removed');
      return;
    }
    if (!context.mounted) return;
  }
  final pin = await lumiTextDialog(context, title: 'Set two-step PIN',
      hint: '4-6 digit PIN', keyboardType: TextInputType.number);
  if (pin == null || pin.length < 4) {
    if (context.mounted && pin != null) {
      showToast(context, 'PIN must be at least 4 digits', error: true);
    }
    return;
  }
  await setPref('twoStepPinHash', pinHash(me.uid, pin));
  if (context.mounted) showToast(context, 'Two-step PIN set ');
}

Future<void> deleteAccountFlow(BuildContext context, AppUser me) async {
  final ok = await lumiConfirm(context, 'Delete account?',
     'Your profile will be permanently deleted and you will be logged out. This cannot be undone.',
      action: 'Delete forever', destructive: true);
  if (!ok) return;
  try {
    await db.collection('users').doc(me.uid).delete();
    try {
      await auth.currentUser?.delete();
    } catch (_) {
      await lumiSignOut();
    }
    if (context.mounted) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      showToast(context, 'Account deleted');
    }
  } catch (e) {
    if (context.mounted) showToast(context, e.toString(), error: true);
  }
}

// ---------------------------------------------------------------------------
// Settings sub-pages
// ---------------------------------------------------------------------------

AppBar lumiAppBar(BuildContext context, String title) => AppBar(
      backgroundColor: bg,
      elevation: 0,
      leading: IconButton(
          icon: Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context)),
      title: Text(title,
          style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
    );

/// Pick users into a settings list (muted / restricted / hide-story).
class UserListSettingPage extends StatefulWidget {
  final AppUser me;
  final String settingKey;
  final String title;
  const UserListSettingPage(
      {super.key,
      required this.me,
      required this.settingKey,
      required this.title});
  @override
  State<UserListSettingPage> createState() => _UserListSettingPageState();
}

class _UserListSettingPageState extends State<UserListSettingPage> {
  @override
  Widget build(BuildContext context) {
    final selected =
        List<String>.from(appPrefs.value[widget.settingKey] ?? const []);
    return Scaffold(
      appBar: lumiAppBar(context, widget.title),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: usersStream(),
        builder: (context, snap) {
          final users = (snap.data?.docs ?? [])
             .map(AppUser.fromDoc)
             .where((u) => u.uid != widget.me.uid)
             .toList()
           ..sort((a, b) => a.name.compareTo(b.name));
          if (users.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.person_2,
                title: 'No users yet',
                subtitle: 'Users will appear here.');
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
            itemCount: users.length,
            itemBuilder: (context, i) {
              final u = users[i];
              final on = selected.contains(u.uid);
              return ListTile(
                leading: Avatar(user: u, size: 48),
                title: NameWithBadge(user: u, fontSize: 16),
                subtitle: Text('@${u.username}',
                    style: TextStyle(color: textDim)),
                trailing: LumiSwitch(
                  value: on,
                  onChanged: (v) async {
                    final next = [...selected];
                    if (v) {
                      next.add(u.uid);
                    } else {
                      next.remove(u.uid);
                    }
                    await setSetting(widget.me, widget.settingKey, next);
                    if (mounted) setState(() {});
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class CloseFriendsEditPage extends StatelessWidget {
  final AppUser me;
  const CloseFriendsEditPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Close friends '),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
           .collection('friendships')
           .where('users', arrayContains: me.uid)
           .limit(100)
           .snapshots(),
        builder: (context, fs) {
          final friendIds = <String>[
            for (final d in fs.data?.docs ?? [])
             ...List<String>.from(d.data()['users'] ?? const [])
                 .where((x) => x != me.uid),
          ];
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db
               .collection('closeFriends')
               .where('ownerUid', isEqualTo: me.uid)
               .limit(100)
               .snapshots(),
            builder: (context, cs) {
              final closeIds = <String>{
                for (final d in cs.data?.docs ?? [])
                  d.data()['friendUid'].toString()
              };
              if (friendIds.isEmpty) {
                return const EmptyState(
                    icon: CupertinoIcons.heart,
                    title: 'No friends yet',
                    subtitle: 'Add friends first, then mark close friends.');
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
                children: [
                  for (final id in friendIds)
                    StreamBuilder<AppUser?>(
                      stream: userStream(id),
                      builder: (context, us) {
                        final u = us.data;
                        if (u == null) return const SizedBox.shrink();
                        return ListTile(
                          leading: Avatar(user: u, size: 48),
                          title: NameWithBadge(user: u, fontSize: 16),
                          subtitle: Text('@${u.username}',
                              style: TextStyle(color: textDim)),
                          trailing: LumiSwitch(
                            value: closeIds.contains(id),
                            onChanged: (v) => setCloseFriend(me.uid, id, v),
                          ),
                        );
                      },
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

class StarredMessagesPage extends StatelessWidget {
  final AppUser me;
  const StarredMessagesPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Starred messages '),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
           .collection('starred')
           .where('uid', isEqualTo: me.uid)
           .limit(50)
           .snapshots(),
        builder: (context, snap) {
          final docs = [...(snap.data?.docs ?? [])]..sort((a, b) =>
              ((b.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0)
                 .compareTo((a.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0));
          if (docs.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.star,
                title: 'No starred messages',
                subtitle: 'Long-press a message and tap Star.');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
            children: [
              for (final d in docs)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: GlowCard(
                    child: Row(children: [
                      const Icon(CupertinoIcons.star_fill,
                          color: Color(0xFFF5C542)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((d.data()['senderName'] ?? '').toString(),
                                  style: TextStyle(
                                      color: textMain,
                                      fontWeight: FontWeight.w800)),
                              Text((d.data()['text'] ?? '').toString(),
                                  style: TextStyle(
                                      color: textDim, height: 1.4)),
                            ]),
                      ),
                      IconButton(
                          icon: const Icon(CupertinoIcons.trash,
                              color: Color(0xFFFF6B6B)),
                          onPressed: () => d.reference.delete()),
                    ]),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Private notes: stored in savedMessages/{uid}/items.
class SavedMessagesPage extends StatefulWidget {
  final AppUser me;
  const SavedMessagesPage({super.key, required this.me});
  @override
  State<SavedMessagesPage> createState() => _SavedMessagesPageState();
}

class _SavedMessagesPageState extends State<SavedMessagesPage> {
  final textC = TextEditingController();
  CollectionReference<Map<String, dynamic>> get ref => db
     .collection('savedMessages')
     .doc(widget.me.uid)
     .collection('items');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Saved messages '),
      body: Column(children: [
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: ref
                .orderBy('createdAt', descending: true)
                .limit(50)
                .snapshots(),
            builder: (context, snap) {
              final docs = [...(snap.data?.docs ?? [])]..sort((a, b) =>
                  ((a.data()['createdAt'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0)
                     .compareTo((b.data()['createdAt'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0));
              if (docs.isEmpty) {
                return const EmptyState(
                    icon: CupertinoIcons.bookmark,
                    title: 'Your private notes',
                    subtitle: 'Save links, ideas and notes here.');
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                children: [
                  for (final d in docs)
                    Align(
                      alignment: Alignment.centerRight,
                      child: GestureDetector(
                        onLongPress: () async {
                          final ok = await lumiConfirm(
                              context, 'Delete note?', 'This note will be removed.',
                              action: 'Delete', destructive: true);
                          if (ok) await d.reference.delete();
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 9),
                          padding: const EdgeInsets.fromLTRB(15, 11, 15, 9),
                          constraints: BoxConstraints(
                              maxWidth:
                                  MediaQuery.of(context).size.width * 0.8),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                                colors: [accentColors.$1, accentColors.$2]),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text((d.data()['text'] ?? '').toString(),
                              style: const TextStyle(
                                  color: Colors.white, height: 1.4)),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: textC,
                  style: TextStyle(color: textMain),
                  decoration: inputDeco(
                     'Write a note...', CupertinoIcons.bookmark),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () async {
                  final t = textC.text.trim();
                  if (t.isEmpty) return;
                  textC.clear();
                  await ref.add({
                   'text': t,
                   'createdAt': FieldValue.serverTimestamp(),
                  });
                },
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                      gradient: LinearGradient(
                          colors: [accentColors.$1, accentColors.$2]),
                      shape: BoxShape.circle),
                  child: const Icon(CupertinoIcons.paperplane_fill,
                      color: Colors.white),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class ScheduledMessagesPage extends StatelessWidget {
  final AppUser me;
  const ScheduledMessagesPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Scheduled messages'),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: accentColors.$1,
        icon: const Icon(CupertinoIcons.plus, color: Colors.white),
        label: const Text('Schedule',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        onPressed: () => scheduleMessageFlow(context, me),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
           .collection('scheduledMessages')
           .where('fromUid', isEqualTo: me.uid)
           .limit(50)
           .snapshots(),
        builder: (context, snap) {
          final docs = [...(snap.data?.docs ?? [])]..sort((a, b) =>
              ((a.data()['sendAt'] as Timestamp?)?.millisecondsSinceEpoch ?? 0)
                 .compareTo(
                      (b.data()['sendAt'] as Timestamp?)
                              ?.millisecondsSinceEpoch ??
                          0));
          if (docs.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.clock,
                title: 'No scheduled messages',
                subtitle: 'Schedule a message to send later.');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
            children: [
              for (final d in docs)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: GlowCard(
                    child: Row(children: [
                      const Icon(CupertinoIcons.clock_fill, color: purple),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                 'To ${d.data()['toName'] ?? ''} • ${timeLabel(d.data()['sendAt'] as Timestamp?)}',
                                  style: TextStyle(
                                      color: textMain,
                                      fontWeight: FontWeight.w800)),
                              Text((d.data()['text'] ?? '').toString(),
                                  style: TextStyle(color: textDim)),
                            ]),
                      ),
                      IconButton(
                          icon: const Icon(CupertinoIcons.trash,
                              color: Color(0xFFFF6B6B)),
                          onPressed: () => d.reference.delete()),
                    ]),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

Future<void> scheduleMessageFlow(BuildContext context, AppUser me,
    {String? toUid, String? toName}) async {
  if (toUid != null && toUid.isNotEmpty) {
    final text = await lumiTextDialog(context,
        title: 'Schedule message to ${toName ?? ''}',
        hint: 'Message...',
        action: 'Next',
        maxLines: 3);
    if (text == null || text.isEmpty || !context.mounted) return;
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
        context: context, initialTime: TimeOfDay.now());
    if (time == null) return;
    await db.collection('scheduledMessages').add({
     'fromUid': me.uid,
     'fromName': me.name,
     'toUid': toUid,
     'toName': toName ?? '',
     'text': text,
     'sendAt': Timestamp.fromDate(
          DateTime(date.year, date.month, date.day, time.hour, time.minute)),
     'createdAt': FieldValue.serverTimestamp(),
    });
    if (context.mounted) showToast(context, 'Message scheduled ⏰');
    return;
  }
  final usersSnap = await usersStream().first;
  if (!context.mounted) return;
  final users = usersSnap.docs
     .map(AppUser.fromDoc)
     .where((u) => u.uid != me.uid && !u.banned)
     .toList();
  AppUser? picked;
  await lumiSheet<void>(context,
      title: 'Send to',
      child: Column(children: [
        for (final u in users.take(30))
          ListTile(
            leading: Avatar(user: u, size: 46),
            title: NameWithBadge(user: u, fontSize: 16),
            subtitle: Text('@${u.username}',
                style: TextStyle(color: textDim)),
            onTap: () {
              picked = u;
              Navigator.pop(context);
            },
          ),
      ]));
  if (picked == null || !context.mounted) return;
  final text = await lumiTextDialog(context, title: 'Message to ${picked!.name}',
      hint: 'Message...', action: 'Next', maxLines: 3);
  if (text == null || text.isEmpty || !context.mounted) return;
  final date = await showDatePicker(
    context: context,
    initialDate: DateTime.now(),
    firstDate: DateTime.now(),
    lastDate: DateTime.now().add(const Duration(days: 365)),
    builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
                              colorScheme: Theme.of(ctx)
                                  .colorScheme
                                  .copyWith(primary: purple, surface: card)),
        child: child!),
  );
  if (date == null || !context.mounted) return;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.now(),
    builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
                              colorScheme: Theme.of(ctx)
                                  .colorScheme
                                  .copyWith(primary: purple, surface: card)),
        child: child!),
  );
  if (time == null) return;
  final sendAt =
      DateTime(date.year, date.month, date.day, time.hour, time.minute);
  await db.collection('scheduledMessages').add({
   'fromUid': me.uid,
   'fromName': me.name,
   'toUid': picked!.uid,
   'toName': picked!.name,
   'text': text,
   'sendAt': Timestamp.fromDate(sendAt),
   'createdAt': FieldValue.serverTimestamp(),
  });
  if (context.mounted) showToast(context, 'Message scheduled ⏰');
}

/// Send any due scheduled messages (called on app start / home open).
Future<void> sendDueScheduledMessages(AppUser me) async {
  try {
    final snap = await db
       .collection('scheduledMessages')
       .where('fromUid', isEqualTo: me.uid)
       .limit(50)
       .get();
    for (final d in snap.docs) {
      final sendAt = d.data()['sendAt'] as Timestamp?;
      if (sendAt == null || sendAt.toDate().isAfter(DateTime.now())) {
        continue;
      }
      final toUid = (d.data()['toUid'] ?? '').toString();
      final text = (d.data()['text'] ?? '').toString();
      if (toUid.isEmpty || text.isEmpty) {
        await d.reference.delete();
        continue;
      }
      final convRef =
          db.collection('conversations').doc(convIdFor(me.uid, toUid));
      await convRef.set({
       'participants': sortedPair(me.uid, toUid),
      }, SetOptions(merge: true));
      final msg = await convRef.collection('messages').add({
       'senderId': me.uid,
       'senderName': me.name,
       'text': text,
       'type': 'text',
       'imageUrl': '',
       'audioUrl': '',
       'durationSec': 0,
       'seenBy': [me.uid],
       'deliveredTo': [me.uid],
       'createdAt': FieldValue.serverTimestamp(),
      });
      await convRef.set({
       'participants': sortedPair(me.uid, toUid),
       'lastMessage': text,
       'lastSenderId': me.uid,
       'lastMessageId': msg.id,
       'lastDeliveredTo': [me.uid],
       'lastSeenBy': [me.uid],
       'lastTime': FieldValue.serverTimestamp(),
       'unread': {toUid: FieldValue.increment(1), me.uid: 0},
      }, SetOptions(merge: true));
      pushNotify(toUid, me.name, text,
          data: {'type': 'chat', 'chatUid': me.uid},
          avatarUrl: me.photoUrl,
          senderUid: me.uid,
          senderName: me.name,
          convId: convRef.id,
          messageId: msg.id);
      await d.reference.delete();
    }
  } catch (_) {}
}

class RemindersPage extends StatelessWidget {
  final AppUser me;
  const RemindersPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Reminders '),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: accentColors.$1,
        icon: const Icon(CupertinoIcons.plus, color: Colors.white),
        label: const Text('Remind me',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        onPressed: () async {
          final text = await lumiTextDialog(context, title: 'New reminder',
              hint: 'Remind me to...', action: 'Next');
          if (text == null || text.isEmpty || !context.mounted) return;
          final date = await showDatePicker(
            context: context,
            initialDate: DateTime.now(),
            firstDate: DateTime.now(),
            lastDate: DateTime.now().add(const Duration(days: 365)),
            builder: (ctx, child) => Theme(
                data: Theme.of(ctx).copyWith(
                              colorScheme: Theme.of(ctx)
                                  .colorScheme
                                  .copyWith(primary: purple, surface: card)),
                child: child!),
          );
          if (date == null || !context.mounted) return;
          final time = await showTimePicker(
            context: context,
            initialTime: TimeOfDay.now(),
            builder: (ctx, child) => Theme(
                data: Theme.of(ctx).copyWith(
                              colorScheme: Theme.of(ctx)
                                  .colorScheme
                                  .copyWith(primary: purple, surface: card)),
                child: child!),
          );
          if (time == null) return;
          final at =
              DateTime(date.year, date.month, date.day, time.hour, time.minute);
          await db.collection('reminders').add({
           'uid': me.uid,
           'text': text,
           'remindAt': Timestamp.fromDate(at),
           'done': false,
           'createdAt': FieldValue.serverTimestamp(),
          });
          if (context.mounted) showToast(context, 'Reminder set ');
        },
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream:
            db.collection('reminders').where('uid', isEqualTo: me.uid).limit(50).snapshots(),
        builder: (context, snap) {
          final docs = [...(snap.data?.docs ?? [])]..sort((a, b) =>
              ((a.data()['remindAt'] as Timestamp?)?.millisecondsSinceEpoch ??
                      0)
                 .compareTo((b.data()['remindAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0));
          if (docs.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.bell,
                title: 'No reminders',
                subtitle: 'Set a reminder and we will show it here.');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
            children: [
              for (final d in docs)
                Builder(builder: (context) {
                  final at = d.data()['remindAt'] as Timestamp?;
                  final due =
                      at != null && at.toDate().isBefore(DateTime.now());
                  final done = d.data()['done'] == true;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: GlowCard(
                      child: Row(children: [
                        Icon(
                            done
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.bell_fill,
                            color: done
                                ? const Color(0xFF22C55E)
                                : due
                                    ? const Color(0xFFFF6B6B)
                                    : const Color(0xFFF5C542)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((d.data()['text'] ?? '').toString(),
                                    style: TextStyle(
                                        color: textMain,
                                        fontWeight: FontWeight.w700,
                                        decoration: done
                                            ? TextDecoration.lineThrough
                                            : null)),
                                Text(
                                   '${due && !done ? 'Due • ' : ''}${timeLabel(at)}',
                                    style: TextStyle(
                                        color: textDim, fontSize: 12.5)),
                              ]),
                        ),
                        IconButton(
                            icon: const Icon(CupertinoIcons.checkmark_circle,
                                color: Color(0xFF22C55E)),
                            onPressed: () =>
                                d.reference.update({'done': !done})),
                        IconButton(
                            icon: const Icon(CupertinoIcons.trash,
                                color: Color(0xFFFF6B6B)),
                            onPressed: () => d.reference.delete()),
                      ]),
                    ),
                  );
                }),
            ],
          );
        },
      ),
    );
  }
}

class GlobalMessageSearchPage extends StatefulWidget {
  final AppUser me;
  final String? convId;
  const GlobalMessageSearchPage({super.key, required this.me, this.convId});
  @override
  State<GlobalMessageSearchPage> createState() =>
      _GlobalMessageSearchPageState();
}

class _GlobalMessageSearchPageState extends State<GlobalMessageSearchPage> {
  String query = '';
  List<(String, Map<String, dynamic>)> results = [];
  bool searching = false;

  Future<void> _search() async {
    if (query.isEmpty) return;
    setState(() {
      searching = true;
      results = [];
    });
    final found = <(String, Map<String, dynamic>)>[];
    try {
      final convs = widget.convId != null
          ? [
              await db
                 .collection('conversations')
                 .doc(widget.convId)
                 .get()
            ]
          : (await db
                 .collection('conversations')
                 .where('participants', arrayContains: widget.me.uid)
                 .limit(50)
                 .get())
             .docs;
      for (final c in convs) {
        final msgs = await c.reference
           .collection('messages')
           .orderBy('createdAt', descending: true)
           .limit(50)
           .get();
        for (final m in msgs.docs) {
          if ((m.data()['text'] ?? '')
             .toString()
             .toLowerCase()
             .contains(query)) {
            found.add((c.id, m.data()));
          }
        }
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        results = found;
        searching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Search messages'),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 12),
          child: TextField(
            onChanged: (v) => query = v.trim().toLowerCase(),
            onSubmitted: (_) => _search(),
            style: TextStyle(color: textMain),
            decoration: inputDeco(
               'Search in all chats, then press enter',
                CupertinoIcons.search),
          ),
        ),
        if (searching)
          const Padding(
            padding: EdgeInsets.all(30),
            child: CircularProgressIndicator(color: purple),
          )
        else if (results.isEmpty)
          const EmptyState(
              icon: CupertinoIcons.search,
              title: 'Search your messages',
              subtitle: 'Results from all your chats appear here.')
        else
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 26),
              children: [
                for (final r in results)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: GlowCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text((r.$2['senderName'] ?? '').toString(),
                                style: TextStyle(
                                    color: textMain,
                                    fontWeight: FontWeight.w800)),
                            const SizedBox(height: 3),
                            Text((r.$2['text'] ?? '').toString(),
                                style: TextStyle(
                                    color: textDim, height: 1.4)),
                            const SizedBox(height: 3),
                            Text(
                                timeLabel(r.$2['createdAt'] as Timestamp?),
                                style: TextStyle(
                                    color: textDim, fontSize: 11.5)),
                          ]),
                    ),
                  ),
              ],
            ),
          ),
      ]),
    );
  }
}

class PostInsightsPage extends StatelessWidget {
  final AppUser me;
  const PostInsightsPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Post insights '),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream:
            db.collection('posts').where('uid', isEqualTo: me.uid).limit(100).snapshots(),
        builder: (context, snap) {
          final docs = [...(snap.data?.docs ?? [])]..sort((a, b) =>
              ((b.data()['createdAt'] as Timestamp?)?.millisecondsSinceEpoch ??
                      0)
                 .compareTo((a.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0));
          if (docs.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.chart_bar,
                title: 'No posts yet',
                subtitle: 'Post something to see insights.');
          }
          final totalLikes = docs.fold<int>(
              0,
              (s, d) =>
                  s + List.from(d.data()['likes'] ?? const []).length);
          final totalViews = docs.fold<int>(
              0, (s, d) => s + ((d.data()['views'] as num?)?.toInt() ?? 0));
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 26),
            children: [
              Row(children: [
                Expanded(
                    child: StatCard(
                        label: 'Total likes',
                        value: fmtCount(totalLikes),
                        icon: CupertinoIcons.heart_fill,
                        color: const Color(0xFFEC4899))),
                const SizedBox(width: 12),
                Expanded(
                    child: StatCard(
                        label: 'Total views',
                        value: fmtCount(totalViews),
                        icon: CupertinoIcons.eye_fill,
                        color: const Color(0xFF38BDF8))),
              ]),
              const SizedBox(height: 16),
              for (final d in docs)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: GlowCard(
                    onTap: () => openPostById(context, me, d.id),
                    child: Row(children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.network(
                            (d.data()['mediaUrl'] ?? '').toString(),
                            width: 54,
                            height: 54,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                                width: 54,
                                height: 54,
                                color: card2,
                                child: Icon(CupertinoIcons.photo,
                                    color: textDim))),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  (d.data()['caption'] ?? 'Post').toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: textMain,
                                      fontWeight: FontWeight.w700)),
                              Text(
                                 ' ${List.from(d.data()['likes'] ?? const []).length} •  ${d.data()['commentsCount'] ?? 0} •  ${(d.data()['views'] as num?)?.toInt() ?? 0}',
                                  style: TextStyle(color: textDim)),
                            ]),
                      ),
                    ]),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class StoryInsightsPage extends StatelessWidget {
  final AppUser me;
  const StoryInsightsPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Story insights'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
           .collection('stories')
           .where('uid', isEqualTo: me.uid)
           .limit(100)
           .snapshots(),
        builder: (context, snap) {
          final docs = [...(snap.data?.docs ?? [])]..sort((a, b) =>
              ((b.data()['createdAt'] as Timestamp?)?.millisecondsSinceEpoch ??
                      0)
                 .compareTo((a.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0));
          if (docs.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.circle_grid_hex,
                title: 'No stories',
                subtitle: 'Your story insights appear here.');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
            children: [
              for (final d in docs)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: GlowCard(
                    child: Row(children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.network(
                            (d.data()['mediaUrl'] ??
                                    d.data()['imageUrl'] ??
                                   '')
                               .toString(),
                            width: 54,
                            height: 54,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                                width: 54,
                                height: 54,
                                color: card2,
                                child: Icon(CupertinoIcons.photo,
                                    color: textDim))),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  (d.data()['caption'] ?? 'Story').toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: textMain,
                                      fontWeight: FontWeight.w700)),
                              Text(
                                 ' ${List.from(d.data()['viewers'] ?? const []).length} viewers •  ${List.from(d.data()['likes'] ?? const []).length} likes',
                                  style: TextStyle(color: textDim)),
                            ]),
                      ),
                    ]),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class StoryArchivePage extends StatelessWidget {
  final AppUser me;
  const StoryArchivePage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Story archive'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
           .collection('stories')
           .where('uid', isEqualTo: me.uid)
           .limit(100)
           .snapshots(),
        builder: (context, snap) {
          final docs = (snap.data?.docs ?? []).where((d) {
            final exp = d.data()['expiresAt'] as Timestamp?;
            return exp != null && exp.toDate().isBefore(DateTime.now());
          }).toList()
           ..sort((a, b) => ((b.data()['createdAt'] as Timestamp?)
                        ?.millisecondsSinceEpoch ??
                    0)
               .compareTo((a.data()['createdAt'] as Timestamp?)
                        ?.millisecondsSinceEpoch ??
                    0));
          if (docs.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.archivebox,
                title: 'Archive is empty',
                subtitle: 'Expired stories are kept here.');
          }
          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8),
            itemCount: docs.length,
            itemBuilder: (context, i) {
              final d = docs[i].data();
              final url =
                  (d['mediaUrl'] ?? d['imageUrl'] ?? '').toString();
              return GestureDetector(
                onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => ImageViewerPage(url: url))),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.network(url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                          color: card2,
                          child: Icon(CupertinoIcons.photo,
                              color: textDim))),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class LoginActivityPage extends StatelessWidget {
  final AppUser me;
  const LoginActivityPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'Login activity'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
           .collection('loginActivity')
           .where('uid', isEqualTo: me.uid)
           .limit(50)
           .snapshots(),
        builder: (context, snap) {
          final docs = [...(snap.data?.docs ?? [])]..sort((a, b) =>
              ((b.data()['at'] as Timestamp?)?.millisecondsSinceEpoch ?? 0)
                 .compareTo(
                      (a.data()['at'] as Timestamp?)?.millisecondsSinceEpoch ??
                          0));
          if (docs.isEmpty) {
            return const EmptyState(
                icon: CupertinoIcons.list_bullet,
                title: 'No login activity yet',
                subtitle: 'Logins from now on will be recorded here.');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
            children: [
              for (final d in docs.take(50))
                Container(
                  margin: const EdgeInsets.only(bottom: 9),
                  child: GlowCard(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 15, vertical: 12),
                    child: Row(children: [
                      const Icon(CupertinoIcons.device_phone_portrait,
                          color: purple),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                            (d.data()['device'] ?? 'Android device')
                               .toString(),
                            style: TextStyle(
                                color: textMain,
                                fontWeight: FontWeight.w700)),
                      ),
                      Text(relativeTime(d.data()['at'] as Timestamp?),
                          style: TextStyle(color: textDim)),
                    ]),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});
  @override
  Widget build(BuildContext context) {
    const faqs = [
      ('How do I send a voice message?',
         'Press and hold the mic button, slide left to cancel, slide up to lock, release to send. Tap also works.'),
      ('Why did my message go to Message requests?',
         'If you are not friends yet, the first message goes to their Message requests. They can Accept it there.'),
      ('How do badges work?',
         'Developer, Moderator, VIP, Premium and Verified badges are given by the admin.'),
      ('How do I lock a chat?',
         'Set a Chat lock PIN in Settings, then long-press a chat and tap Lock chat.'),
      ('Is my data private?',
         'Chats are only readable by the people in them. Firestore rules block everyone else, even with the database link.'),
      ('How do updates work?',
         'When a new version is available, the app downloads it inside the app with a progress bar and opens the installer.'),
    ];
    return Scaffold(
      appBar: lumiAppBar(context, 'Help & FAQ'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 26),
        children: [
          for (final f in faqs)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              child: GlowCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(f.$1,
                          style: TextStyle(
                              color: textMain,
                              fontWeight: FontWeight.w800,
                              fontSize: 15.5)),
                      const SizedBox(height: 6),
                      Text(f.$2,
                          style: TextStyle(
                              color: textDim, height: 1.5)),
                    ]),
              ),
            ),
        ],
      ),
    );
  }
}

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: lumiAppBar(context, 'About'),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                    colors: [accentColors.$1, accentColors.$2]),
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                      color: accentColors.$1.withValues(alpha: 0.4),
                      blurRadius: 30,
                      offset: const Offset(0, 14)),
                ],
              ),
              child: const Icon(CupertinoIcons.chat_bubble_2_fill,
                  color: Colors.white, size: 48),
            ),
            const SizedBox(height: 22),
            Text('Lumi Chat',
                style: TextStyle(
                    color: textMain,
                    fontSize: 30,
                    fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            Text('Version $realVersionName ($realVersionCode)',
                style: TextStyle(color: textDim)),
            const SizedBox(height: 14),
            Text(
               'A premium chat & social app for friends — chats, calls, posts, stories, reels and more.',
                textAlign: TextAlign.center,
                style: TextStyle(color: textDim, height: 1.55)),
          ]),
        ),
      ),
    );
  }
}

class TwoStepPinPage extends StatefulWidget {
  final AppUser me;
  final VoidCallback onVerified;
  const TwoStepPinPage({super.key, required this.me, required this.onVerified});
  @override
  State<TwoStepPinPage> createState() => _TwoStepPinPageState();
}

class _TwoStepPinPageState extends State<TwoStepPinPage> {
  final pinC = TextEditingController();
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                gradient:
                    LinearGradient(colors: [accentColors.$1, accentColors.$2]),
                borderRadius: BorderRadius.circular(26),
              ),
              child: const Icon(CupertinoIcons.lock_shield_fill,
                  color: Colors.white, size: 42),
            ),
            const SizedBox(height: 22),
            Text('Two-step verification',
                style: TextStyle(
                    color: textMain,
                    fontSize: 24,
                    fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text('Enter your PIN to open Lumi Chat',
                style: TextStyle(color: textDim)),
            const SizedBox(height: 24),
            TextField(
              controller: pinC,
              obscureText: true,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: textMain, fontSize: 22, letterSpacing: 6),
              decoration: inputDeco('PIN', CupertinoIcons.lock),
            ),
            const SizedBox(height: 18),
            GradientButton(
              label: 'Unlock',
              onTap: () {
                if (pinHash(widget.me.uid, pinC.text.trim()) ==
                    prefString('twoStepPinHash')) {
                  widget.onVerified();
                } else {
                  showToast(context, 'Wrong PIN', error: true);
                }
              },
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => lumiSignOut(),
              child: Text('Log out instead',
                  style: TextStyle(color: textDim)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Banner when a friend's birthday is today.
class BirthdayBanner extends StatelessWidget {
  final AppUser me;
  const BirthdayBanner({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today =
       '${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db
         .collection('users')
         .where('birthday', isEqualTo: today)
         .limit(30)
         .snapshots(),
      builder: (context, snap) {
        final people = (snap.data?.docs ?? [])
           .where((d) => d.id != me.uid)
           .toList();
        if (people.isEmpty) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.fromLTRB(18, 4, 18, 10),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [Color(0xFF7C2D12), Color(0xFFB45309)]),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(children: [
            const Icon(CupertinoIcons.gift_fill, color: Colors.white, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                people.length == 1
                    ? "Today is ${people.first.data()['name']}'s birthday! Send a wish "
                    : '${people.length} friends have a birthday today! ',
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w700),
              ),
            ),
            GestureDetector(
              onTap: () {
                final u = AppUser.fromDoc(people.first);
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => ChatPage(me: me, other: u)));
              },
              child: const Text('Wish',
                  style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      decoration: TextDecoration.underline)),
            ),
          ]),
        );
      },
    );
  }
}
