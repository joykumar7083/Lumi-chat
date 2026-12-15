part of 'main.dart';

// ---------------------------------------------------------------------------
// Admin console (real admin-app style): dashboard stats, all-users manager,
// user detail + actions, content moderation (posts/stories/groups/channels/
// announcements), queues (reports/verified/appeals), broadcast + push to all,
// app control + feature flags, banned words, welcome message, Cloudflare R2
// storage manager (via Worker admin endpoints), activity log, CSV export.
// Every action writes an adminLogs entry.
// ---------------------------------------------------------------------------

Future<void> adminLog(AppUser me, String action, String target) async {
  try {
    await db.collection('adminLogs').add({
     'adminUid': me.uid,
     'adminName': me.name,
     'action': action,
     'target': target,
     'createdAt': FieldValue.serverTimestamp(),
    });
  } catch (_) {}
}

/// Feature flags live in config/app (flagStories/flagPosts/flagCalls/
/// flagSignup, default ON). Entry points check this before proceeding.
Future<bool> featureEnabled(String key) async {
  try {
    final d = await configStream().first;
    return d.data()?[key] != false;
  } catch (_) {
    return true;
  }
}

Future<List<String>> bannedWords() async {
  try {
    final d = await configStream().first;
    return List<String>.from(d.data()?['bannedWords'] ?? const [])
       .map((e) => e.toLowerCase())
       .toList();
  } catch (_) {
    return const [];
  }
}

/// Delete a doc and (best-effort) its messages subcollection.
Future<void> deleteWithMessages(
    DocumentReference<Map<String, dynamic>> ref) async {
  try {
    final msgs = await ref.collection('messages').limit(400).get();
    final batch = db.batch();
    for (final m in msgs.docs) {
      batch.delete(m.reference);
    }
    if (msgs.docs.isNotEmpty) await batch.commit();
  } catch (_) {}
  await ref.delete();
}

Future<void> deleteGroupWithMessages(String gid) async {
  final ref = db.collection('groups').doc(gid);
  try {
    final msgs = await ref.collection('groupMessages').limit(400).get();
    final batch = db.batch();
    for (final m in msgs.docs) {
      batch.delete(m.reference);
    }
    if (msgs.docs.isNotEmpty) await batch.commit();
  } catch (_) {}
  await ref.delete();
}

class AdminPage extends StatefulWidget {
  final AppUser me;
  const AdminPage({super.key, required this.me});
  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  AppUser get me => widget.me;

  // Dashboard stats are on-demand count() aggregations (1 read each),
  // fetched once and cached here; the refresh button clears the cache.
  // No collection snapshot streams are opened for stats any more.
  final Map<String, Future<int>> _counts = {};

  Widget _countCard(BuildContext context, String label, IconData icon,
      Color color, Query<Map<String, dynamic>> query,
      {VoidCallback? onTap, bool badge = false}) {
    return FutureBuilder<int>(
      future: _counts.putIfAbsent(label, () => countOf(query)),
      builder: (context, snap) => StatCard(
          label: label,
          value: snap.hasData ? fmtCount(snap.data!) : '…',
          icon: icon,
          color: color,
          onTap: onTap,
          badgeCount: badge ? (snap.data ?? 0) : 0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final todayStart = DateTime.now();
    final dayStart =
        Timestamp.fromDate(DateTime(todayStart.year, todayStart.month, todayStart.day));
    void go(Widget page) =>
        Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 30),
        children: [
          Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShaderMask(
                      shaderCallback: (r) => const LinearGradient(colors: [
                        Color(0xFFF5C542),
                        Color(0xFFEC4899),
                        purple
                      ]).createShader(r),
                      child: const Text('Admin Console',
                          style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                              color: Colors.white)),
                    ),
                    Text('Welcome back, ${me.name} ',
                        style: const TextStyle(color: textDim)),
                  ]),
            ),
            IconButton(
              icon: const Icon(CupertinoIcons.refresh, color: purple),
              tooltip: 'Refresh stats',
              onPressed: () => setState(_counts.clear),
            ),
            Avatar(user: me, size: 48),
          ]),
          const SectionTitle('Overview', subtitle: 'Tap a card to manage'),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.28,
            children: [
              _countCard(context, 'Total users',
                  CupertinoIcons.person_2_fill, purple, db.collection('users'),
                  onTap: () => go(AdminUsersPage(me: me))),
              _countCard(
                  context,
                  'Online now',
                  CupertinoIcons.circle_fill,
                  const Color(0xFF22C55E),
                  db.collection('users').where('online', isEqualTo: true),
                  onTap: () =>
                      go(AdminUsersPage(me: me, initialFilter: 'online'))),
              _countCard(
                  context,
                  'Banned users',
                  CupertinoIcons.nosign,
                  const Color(0xFFFF6B6B),
                  db.collection('users').where('banned', isEqualTo: true),
                  onTap: () =>
                      go(AdminUsersPage(me: me, initialFilter: 'banned'))),
              _countCard(context, 'Total posts', CupertinoIcons.photo_fill,
                  const Color(0xFFEC4899), db.collection('posts'),
                  onTap: () => go(AdminContentPage(me: me, tab: 0))),
              _countCard(
                  context,
                  'Active stories',
                  CupertinoIcons.circle_grid_hex_fill,
                  const Color(0xFFF5C542),
                  db.collection('stories').where('expiresAt',
                      isGreaterThan: Timestamp.now()),
                  onTap: () => go(AdminContentPage(me: me, tab: 1))),
              _countCard(context, 'Groups', CupertinoIcons.person_3_fill,
                  const Color(0xFF38BDF8), db.collection('groups'),
                  onTap: () => go(AdminContentPage(me: me, tab: 2))),
              _countCard(context, 'Channels', CupertinoIcons.speaker_2_fill,
                  const Color(0xFF2DD4BF), db.collection('channels'),
                  onTap: () => go(AdminContentPage(me: me, tab: 3))),
              _countCard(
                  context,
                  'Calls today',
                  CupertinoIcons.phone_fill,
                  const Color(0xFFA78BFA),
                  db
                      .collection('calls')
                      .where('createdAt', isGreaterThanOrEqualTo: dayStart)),
              _countCard(
                  context,
                  'Reports pending',
                  CupertinoIcons.flag_fill,
                  const Color(0xFFFF6B6B),
                  db
                      .collection('reports')
                      .where('status', isEqualTo: 'pending'),
                  badge: true,
                  onTap: () => go(AdminQueuesPage(me: me, tab: 0))),
              _countCard(context, 'Verified pending',
                  CupertinoIcons.checkmark_seal_fill,
                  const Color(0xFF38BDF8),
                  db
                      .collection('verifiedRequests')
                      .where('status', isEqualTo: 'pending'),
                  badge: true,
                  onTap: () => go(AdminQueuesPage(me: me, tab: 1))),
              _countCard(context, 'Ban appeals',
                  CupertinoIcons.hand_raised_fill, const Color(0xFFF5C542),
                  db
                      .collection('appeals')
                      .where('status', isEqualTo: 'pending'),
                  badge: true,
                  onTap: () => go(AdminQueuesPage(me: me, tab: 2))),
              _countCard(
                  context,
                  'Premium / VIP',
                  CupertinoIcons.star_fill,
                  const Color(0xFFF5C542),
                  db
                      .collection('users')
                      .where('badge', whereIn: ['premium', 'vip']),
                  onTap: () =>
                      go(AdminUsersPage(me: me, initialFilter: 'premium'))),
            ],
          ),
          const SectionTitle('Manage'),
          GlowCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: Column(children: [
              MenuRow(
                  icon: CupertinoIcons.person_2_fill,
                  title: 'All users',
                  subtitle: 'Search, filter, badge, ban, premium',
                  onTap: () => go(AdminUsersPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.shield_fill,
                  title: 'Content moderation',
                  subtitle: 'Posts, stories, groups, channels, notices',
                  color: const Color(0xFFEC4899),
                  onTap: () => go(AdminContentPage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.flag_fill,
                  title: 'Review queues',
                  subtitle: 'Reports, verified requests, ban appeals',
                  color: const Color(0xFFFF6B6B),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    _AdminCountDot(tick: _counts.length),
                    const SizedBox(width: 8),
                    const Icon(CupertinoIcons.chevron_right,
                        color: textDim, size: 17),
                  ]),
                  onTap: () async {
                    await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => AdminQueuesPage(me: me)));
                    if (mounted) setState(_counts.clear);
                  }),
              MenuRow(
                  icon: CupertinoIcons.cloud_fill,
                  title: 'Cloudflare storage',
                  subtitle: 'View and delete R2 files',
                  color: const Color(0xFFF59E0B),
                  onTap: () => go(AdminStoragePage(me: me))),
              MenuRow(
                  icon: CupertinoIcons.speaker_2_fill,
                  title: 'Broadcast to all',
                  subtitle: 'Announcement + notification + push',
                  color: const Color(0xFF2DD4BF),
                  onTap: () => adminBroadcast(context, me)),
              MenuRow(
                  icon: CupertinoIcons.doc_text_fill,
                  title: 'Export users (CSV)',
                  subtitle: 'Copy user list to clipboard',
                  color: const Color(0xFF38BDF8),
                  onTap: () => adminExportUsers(context, me)),
              MenuRow(
                  icon: CupertinoIcons.list_bullet,
                  title: 'Activity log',
                  subtitle: 'Every admin action, recorded',
                  color: const Color(0xFFA78BFA),
                  onTap: () => go(AdminLogPage(me: me))),
            ]),
          ),
          const SectionTitle('App control',
              subtitle: 'Maintenance, updates, feature flags'),
          AdminAppControl(me: me),
        ],
      ),
    );
  }
}

Future<void> adminExportUsers(BuildContext context, AppUser me) async {
  try {
    final snap = await db.collection('users').get();
    final rows = <String>['uid,name,username,email,badge,role,banned,online'];
    for (final d in snap.docs) {
      final x = d.data();
      String esc(dynamic v) =>
         '"${(v ?? '').toString().replaceAll('"', '""')}"';
      rows.add([
        d.id,
        esc(x['name']),
        esc(x['username']),
        esc(x['email']),
        esc(x['badge']),
        esc(x['role']),
        x['banned'] == true,
        x['online'] == true,
      ].join(','));
    }
    await Clipboard.setData(ClipboardData(text: rows.join('\n')));
    await adminLog(me, 'export_users_csv', '${snap.docs.length} users');
    if (context.mounted) {
      showToast(context, 'CSV copied (${snap.docs.length} users)');
    }
  } catch (e) {
    if (context.mounted) showToast(context, e.toString(), error: true);
  }
}

/// Broadcast: announcement banner + in-app notification to every user +
/// push to all via Worker admin endpoint (best-effort).
Future<void> adminBroadcast(BuildContext context, AppUser me) async {
  final text = await lumiTextDialog(context, title: 'Broadcast to all users',
      hint: 'Announcement message...', action: 'Send to all', maxLines: 3);
  if (text == null || text.isEmpty) return;
  try {
    await db.collection('announcements').doc('latest').set({
     'text': text,
     'by': me.uid,
     'createdAt': FieldValue.serverTimestamp(),
    });
    final users = await db.collection('users').get();
    var batch = db.batch();
    var count = 0;
    for (final u in users.docs) {
      if (u.id == me.uid) continue;
      batch.set(db.collection('notifications').doc(), {
       'toUid': u.id,
       'fromUid': me.uid,
       'fromName': me.name,
       'fromPhoto': me.photoUrl,
       'type': 'broadcast',
       'text': text,
       'targetId': '',
       'postId': '',
       'commentId': '',
       'read': false,
       'createdAt': FieldValue.serverTimestamp(),
      });
      count++;
      if (count % 400 == 0) {
        await batch.commit();
        batch = db.batch();
      }
    }
    await batch.commit();
    // Push to all through the Worker (admin-authenticated).
    try {
      final token = await auth.currentUser?.getIdToken();
      if (token != null) {
        await http
           .post(Uri.parse('$r2UploadEndpoint/admin/broadcast'),
                headers: {
                 'content-type': 'application/json',
                 'authorization': 'Bearer $token',
                },
                body: jsonEncode({'title': 'Lumi Chat ', 'body': text}))
           .timeout(const Duration(seconds: 30));
      }
    } catch (_) {}
    await adminLog(me, 'broadcast', text);
    if (context.mounted) showToast(context, 'Broadcast sent to all ');
  } catch (e) {
    if (context.mounted) showToast(context, e.toString(), error: true);
  }
}

// ---------------------------------------------------------------------------
// All users manager + user detail
// ---------------------------------------------------------------------------


/// Admin display-count override: shown on profile only, real lists unchanged.
/// Empty field = real count. Unlimited value, formatted 10K / 1M / 1B.
Future<void> showDisplayCountsDialog(BuildContext context, AppUser target) async {
  final fC = TextEditingController(
      text: target.displayFollowers >= 0 ? '${target.displayFollowers}' : '');
  final gC = TextEditingController(
      text: target.displayFollowing >= 0 ? '${target.displayFollowing}' : '');
  final pC = TextEditingController(
      text: target.displayPosts >= 0 ? '${target.displayPosts}' : '');
  int parse(TextEditingController c) {
    final s = c.text.replaceAll(',', '').trim();
    if (s.isEmpty) return -1;
    final v = int.tryParse(s);
    return (v == null || v < 0) ? -2 : v;
  }

  Widget field(String label, TextEditingController c) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          style: const TextStyle(color: textMain),
          decoration: inputDeco(label, CupertinoIcons.number),
        ),
      );
  final ok = await lumiSheet<bool>(context,
      title: 'Display counts @${target.username}',
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text(
            'Shown on the profile only. Leave empty to show the real count. The real follower list does not change.',
            style: TextStyle(color: textDim, height: 1.4)),
        const SizedBox(height: 16),
        field('Display followers (e.g. 100000)', fC),
        field('Display following (optional)', gC),
        field('Display posts (optional)', pC),
        GradientButton(
            label: 'Save display counts',
            onTap: () => Navigator.pop(context, true)),
      ]));
  if (ok != true) return;
  final f = parse(fC), g = parse(gC), p = parse(pC);
  if (f == -2 || g == -2 || p == -2) {
    if (context.mounted) {
      showToast(context, 'Enter numbers only, or leave empty', error: true);
    }
    return;
  }
  await db.collection('users').doc(target.uid).update({
    'displayFollowers': f,
    'displayFollowing': g,
    'displayPosts': p,
  });
  if (context.mounted) showToast(context, 'Display counts updated');
}

class AdminUsersPage extends StatefulWidget {
  final AppUser me;
  final String initialFilter;
  const AdminUsersPage({super.key, required this.me, this.initialFilter = 'all'});
  @override
  State<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends State<AdminUsersPage> {
  String query = '';
  late String filter = widget.initialFilter;
  String sort = 'name';

  @override
  Widget build(BuildContext context) {
    const filters = [
      ('all', 'All'),
      ('online', 'Online'),
      ('banned', 'Banned'),
      ('admin', 'Admins'),
      ('premium', 'Premium/VIP'),
      ('verified', 'Verified'),
      ('developer', 'Developer'),
      ('moderator', 'Moderator'),
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('All users',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
          child: TextField(
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            style: const TextStyle(color: textMain),
            decoration: inputDeco('Search name or @username',
                CupertinoIcons.search),
          ),
        ),
        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            children: [
              for (final f in filters)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () => setState(() => filter = f.$1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 15, vertical: 9),
                      decoration: BoxDecoration(
                        gradient: filter == f.$1
                            ? LinearGradient(
                                colors: [accentColors.$1, accentColors.$2])
                            : null,
                        color: filter == f.$1 ? null : card,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFF2A3260)),
                      ),
                      child: Text(f.$2,
                          style: TextStyle(
                              color: filter == f.$1 ? Colors.white : textDim,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                    ),
                  ),
                ),
              GestureDetector(
                onTap: () => setState(
                    () => sort = sort == 'name' ? 'online' : 'name'),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                  decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFF2A3260))),
                  child: Text(
                      sort == 'name' ? 'Sort: Name' : 'Sort: Online first',
                      style: const TextStyle(
                          color: textDim,
                          fontWeight: FontWeight.w700,
                          fontSize: 13)),
                ),
              ),
            ],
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
              var users = snap.data!.docs.map(AppUser.fromDoc).where((u) {
                if (query.isNotEmpty &&
                    !u.name.toLowerCase().contains(query) &&
                    !u.username.toLowerCase().contains(query)) {
                  return false;
                }
                return switch (filter) {
                 'online' => u.online,
                 'banned' => u.banned,
                 'admin' => u.isAdmin,
                 'premium' => u.badge == 'premium' || u.badge == 'vip',
                 'verified' => u.badge == 'verified',
                 'developer' => u.badge == 'developer',
                 'moderator' => u.badge == 'moderator',
                  _ => true,
                };
              }).toList();
              users.sort((a, b) => sort == 'online'
                  ? (b.online ? 1 : 0).compareTo(a.online ? 1 : 0)
                  : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
              if (users.isEmpty) {
                return const EmptyState(
                    icon: CupertinoIcons.person_2,
                    title: 'No users found',
                    subtitle: 'Try another search or filter.');
              }
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
                itemCount: users.length,
                itemBuilder: (context, i) {
                  final u = users[i];
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: GlowCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => AdminUserDetailPage(
                                  me: widget.me, uid: u.uid))),
                      child: Row(children: [
                        Avatar(user: u, size: 50),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                NameWithBadge(user: u, fontSize: 16),
                                const SizedBox(height: 2),
                                Text(
                                   '@${u.username} • ${u.role}${u.banned ? ' • BANNED' : ''} • ${u.online ? 'Online' : 'Offline'}',
                                    style: TextStyle(
                                        color: u.banned
                                            ? const Color(0xFFFF6B6B)
                                            : textDim,
                                        fontSize: 12.5)),
                              ]),
                        ),
                        const Icon(CupertinoIcons.chevron_right,
                            color: textDim, size: 17),
                      ]),
                    ),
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

class AdminUserDetailPage extends StatefulWidget {
  final AppUser me;
  final String uid;
  const AdminUserDetailPage({super.key, required this.me, required this.uid});
  @override
  State<AdminUserDetailPage> createState() => _AdminUserDetailPageState();
}

class _AdminUserDetailPageState extends State<AdminUserDetailPage> {
  AppUser get me => widget.me;
  String get uid => widget.uid;
  final Map<String, Future<int>> _counts = {};

  DocumentReference<Map<String, dynamic>> get ref =>
      db.collection('users').doc(uid);

  Future<void> _act(BuildContext context, String action, String target,
      Future<void> Function() fn, String done) async {
    try {
      await fn();
      await adminLog(me, action, target);
      if (context.mounted) showToast(context, done);
    } catch (e) {
      if (context.mounted) showToast(context, e.toString(), error: true);
    }
  }

  Widget _count(String label, Query<Map<String, dynamic>> q) {
    return Expanded(
      child: FutureBuilder<int>(
        future: _counts.putIfAbsent(label, () => countOf(q)),
        builder: (_, snap) => Column(children: [
          Text(snap.hasData ? fmtCount(snap.data!) : '…',
              style: const TextStyle(
                  color: textMain, fontSize: 20, fontWeight: FontWeight.w900)),
          Text(label, style: const TextStyle(color: textDim, fontSize: 12)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: ref.snapshots(),
      builder: (context, snap) {
        final d = snap.data?.data();
        if (d == null) {
          return Scaffold(
            appBar: AppBar(backgroundColor: bg, elevation: 0),
            body: const Center(
                child: CircularProgressIndicator(color: purple)),
          );
        }
        final u = AppUser.fromDoc(snap.data!);
        final premiumUntil = d['premiumUntil'] as Timestamp?;
        final isSelf = u.uid == me.uid;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: bg,
            elevation: 0,
            leading: IconButton(
                icon: const Icon(CupertinoIcons.back, color: textMain),
                onPressed: () => Navigator.pop(context)),
            title: const Text('User detail',
                style:
                    TextStyle(color: textMain, fontWeight: FontWeight.w900)),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 30),
            children: [
              GlowCard(
                child: Column(children: [
                  Avatar(user: u, size: 92),
                  const SizedBox(height: 14),
                  NameWithBadge(user: u, fontSize: 22),
                  const SizedBox(height: 4),
                  Text('@${u.username} • ${u.role}',
                      style: const TextStyle(color: textDim)),
                  if (u.bio.isNotEmpty)...[
                    const SizedBox(height: 8),
                    Text(u.bio,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: textMain, height: 1.4)),
                  ],
                  const SizedBox(height: 16),
                  Row(children: [
                    _count('Posts',
                        db.collection('posts').where('uid', isEqualTo: uid)),
                    _count(
                       'Friends',
                        db
                           .collection('friendships')
                           .where('users', arrayContains: uid)),
                    _count(
                       'Followers',
                        db
                           .collection('follows')
                           .where('followingUid', isEqualTo: uid)),
                    _count(
                       'Following',
                        db
                           .collection('follows')
                           .where('followerUid', isEqualTo: uid)),
                  ]),
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    _chip(u.online ? ' Online' : ' Offline'),
                    if (u.banned) _chip(' Banned: ${u.banReason}'),
                    if (u.isPrivate) _chip(' Private'),
                    if (premiumUntil != null)
                      _chip(
                         ' Premium until ${premiumUntil.toDate().day}/${premiumUntil.toDate().month}/${premiumUntil.toDate().year}'),
                    _chip('UID: ${u.uid.substring(0, 8)}…'),
                  ]),
                ]),
              ),
              const SectionTitle('Badge'),
              GlowCard(
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final b in const [
                   'none',
                   'developer',
                   'moderator',
                   'vip',
                   'premium',
                   'verified'
                  ])
                    GestureDetector(
                      onTap: isSelf
                          ? null
                          : () => _act(
                              context,
                             'set_badge_$b',
                             '@${u.username}',
                              () => ref.update({'badge': b}),
                             'Badge set to $b'),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          gradient: u.badge == b
                              ? LinearGradient(
                                  colors: [accentColors.$1, accentColors.$2])
                              : null,
                          color: u.badge == b ? null : card2,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(b,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 13)),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 10),
              GlowCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                child: MenuRow(
                  icon: CupertinoIcons.textformat,
                  title: 'Badge name text',
                  subtitle: u.badge == 'developer'
                      ? 'Developer badge always shows its name'
                      : (u.showBadgeName
                          ? 'Badge shows icon + name'
                          : 'Badge shows icon only'),
                  trailing: LumiSwitch(
                    value: u.badge == 'developer' || u.showBadgeName,
                    onChanged: isSelf || u.badge == 'developer'
                        ? (_) {}
                        : (v) => _act(
                            context,
                            'badge_style',
                            '@${u.username} name=$v',
                            () => ref.update({'showBadgeName': v}),
                            v ? 'Badge will show name' : 'Badge icon only'),
                  ),
                ),
              ),
              const SectionTitle('Actions'),
              GlowCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                child: Column(children: [
                  MenuRow(
                      icon: CupertinoIcons.person_crop_circle,
                      title: 'View profile',
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) =>
                                  UserProfilePage(me: me, other: u)))),
                  MenuRow(
                      icon: CupertinoIcons.chat_bubble_2_fill,
                      title: 'Message user',
                      color: const Color(0xFF2DD4BF),
                      onTap: isSelf
                          ? null
                          : () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      ChatPage(me: me, other: u)))),
                  MenuRow(
                      icon: CupertinoIcons.bell_fill,
                      title: 'Send notification',
                      subtitle: 'In-app + push to this user',
                      color: const Color(0xFFF5C542),
                      onTap: isSelf
                          ? null
                          : () async {
                              final t = await lumiTextDialog(context, title: 'Notify @${u.username}',
                                  hint: 'Message...',
                                  action: 'Send',
                                  maxLines: 3);
                              if (t == null || t.isEmpty) return;
                              if (!context.mounted) return;
                              await _act(
                                  context,
                                 'notify_user',
                                 '@${u.username}: $t',
                                  () => createNotification(
                                      from: me,
                                      toUid: u.uid,
                                      type: 'admin',
                                      text: t),
                                 'Notification sent');
                            }),
                  MenuRow(
                      icon: CupertinoIcons.star_fill,
                      title: 'Grant Premium (30 days)',
                      color: const Color(0xFFF5C542),
                      onTap: isSelf
                          ? null
                          : () => _act(
                              context,
                             'grant_premium_30d',
                             '@${u.username}',
                              () => ref.update({
                                   'badge': 'premium',
                                   'premiumUntil': Timestamp.fromDate(
                                        DateTime.now()
                                           .add(const Duration(days: 30))),
                                  }),
                             'Premium granted for 30 days ')),
                  MenuRow(
                      icon: Icons.diamond,
                      title: 'Grant VIP (30 days)',
                      color: const Color(0xFF2DD4BF),
                      onTap: isSelf
                          ? null
                          : () => _act(
                              context,
                             'grant_vip_30d',
                             '@${u.username}',
                              () => ref.update({
                                   'badge': 'vip',
                                   'premiumUntil': Timestamp.fromDate(
                                        DateTime.now()
                                           .add(const Duration(days: 30))),
                                  }),
                             'VIP granted for 30 days ')),
                  MenuRow(
                      icon: CupertinoIcons.checkmark_seal_fill,
                      title: 'Verify user',
                      color: const Color(0xFF38BDF8),
                      onTap: isSelf
                          ? null
                          : () => _act(
                              context,
                             'verify_user',
                             '@${u.username}',
                              () => ref.update({'badge': 'verified'}),
                             'User verified ')),
                  MenuRow(
                      icon: CupertinoIcons.shield_fill,
                      title: u.isAdmin ? 'Remove admin' : 'Make admin',
                      color: const Color(0xFF4F8CFF),
                      onTap: isSelf
                          ? null
                          : () async {
                              final ok = await lumiConfirm(
                                  context,
                                  u.isAdmin
                                      ? 'Remove admin?'
                                      : 'Make admin?',
                                  u.isAdmin
                                      ? '@${u.username} will lose admin access.'
                                      : '@${u.username} will get full admin access.',
                                  action: u.isAdmin ? 'Remove' : 'Make admin',
                                  destructive: u.isAdmin);
                              if (!ok || !context.mounted) return;
                              await _act(
                                  context,
                                  u.isAdmin ? 'remove_admin' : 'make_admin',
                                 '@${u.username}',
                                  () => ref.update({
                                       'role': u.isAdmin ? 'user' : 'admin'
                                      }),
                                  u.isAdmin
                                      ? 'Admin removed'
                                      : 'Admin granted');
                            }),
                  MenuRow(
                      icon: CupertinoIcons.at,
                      title: 'Reset username',
                      subtitle: 'Change @${u.username} to a new username',
                      onTap: () async {
                        final t = await lumiTextDialog(context, title: 'New username',
                            hint: 'username', initial: u.username);
                        if (t == null || t.isEmpty || t == u.username) return;
                        final name = t.toLowerCase();
                        if (!RegExp(r'^[a-z0-9_.]+$').hasMatch(name) ||
                            name.length < 3) {
                          if (context.mounted) {
                            showToast(context, 'Invalid username',
                                error: true);
                          }
                          return;
                        }
                        final taken = await db
                           .collection('users')
                           .where('username', isEqualTo: name)
                           .limit(1)
                           .get();
                        if (taken.docs.isNotEmpty) {
                          if (context.mounted) {
                            showToast(context, 'Username already taken',
                                error: true);
                          }
                          return;
                        }
                        if (!context.mounted) return;
                        await _act(
                            context,
                           'reset_username',
                           '@${u.username} -> @$name',
                            () => ref.update({'username': name}),
                           'Username changed to @$name');
                      }),
                  MenuRow(
                      icon: CupertinoIcons.photo_fill,
                      title: 'View user posts',
                      subtitle: 'Moderate this user\'s posts',
                      color: const Color(0xFFEC4899),
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => AdminContentPage(
                                  me: me, tab: 0, onlyUid: uid)))),
                  if (!isSelf)
                    MenuRow(
                        icon: CupertinoIcons.nosign,
                        title: u.banned ? 'Unban user' : 'Ban user',
                        subtitle: u.banned
                            ? 'Reason: ${u.banReason}'
                            : 'With reason + appeal option',
                        color: const Color(0xFFFF6B6B),
                        onTap: () async {
                          if (u.banned) {
                            await _act(
                                context,
                               'unban',
                               '@${u.username}',
                                () => ref.update(
                                    {'banned': false, 'banReason': ''}),
                               'User unbanned');
                            return;
                          }
                          final reason = await lumiTextDialog(context, title: 'Ban @${u.username}?',
                              hint: 'Reason for ban...',
                              action: 'Ban user',
                              maxLines: 3);
                          if (reason == null) return;
                          if (!context.mounted) return;
                          await _act(
                              context,
                             'ban',
                             '@${u.username}: $reason',
                              () => ref.update({
                                   'banned': true,
                                   'banReason': reason.isEmpty
                                        ? 'Violation of community guidelines'
                                        : reason,
                                   'bannedAt':
                                        FieldValue.serverTimestamp(),
                                  }),
                             'User banned');
                        }),

                  MenuRow(
                      icon: CupertinoIcons.pencil,
                      title: 'Edit name / bio',
                      onTap: () async {
                        final name = await lumiTextDialog(context,
                            title: 'Edit name', initial: u.name);
                        if (name == null || name.isEmpty || !context.mounted) {
                          return;
                        }
                        final bio = await lumiTextDialog(context,
                            title: 'Edit bio', initial: u.bio, maxLines: 3);
                        if (bio == null || !context.mounted) return;
                        await _act(context, 'edit_profile', '@${u.username}',
                            () => ref.update({'name': name, 'bio': bio}),
                            'Profile updated');
                      }),
                  MenuRow(
                      icon: CupertinoIcons.person_2_fill,
                      title: 'Display counts',
                      subtitle: u.displayFollowers >= 0
                          ? 'Followers shown as ${formatCount(u.displayFollowers)}'
                          : 'Set shown follower / following / post counts',
                      color: const Color(0xFFF5C542),
                      onTap: () => showDisplayCountsDialog(context, u)),
                  MenuRow(
                      icon: CupertinoIcons.photo_fill,
                      title: 'Change profile photo',
                      subtitle: 'Pick a photo for this user',
                      color: const Color(0xFFEC4899),
                      onTap: () async {
                        try {
                          final url = await pickAndUploadImage(
                              kind: ImageCropKind.profile);
                          if (url == null || !context.mounted) return;
                          await _act(
                              context,
                              'edit_photo',
                              '@${u.username}',
                              () => ref.update({'photoUrl': url}),
                              'Photo updated');
                        } catch (e) {
                          if (context.mounted) {
                            showToast(context, e.toString(), error: true);
                          }
                        }
                      }),
                  MenuRow(
                      icon: CupertinoIcons.mail,
                      title: 'Send mail to user',
                      color: const Color(0xFF38BDF8),
                      onTap: isSelf
                          ? null
                          : () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      ComposeMailPage(me: me, toUser: u)))),
                  MenuRow(
                      icon: CupertinoIcons.lock_shield_fill,
                      title: 'Send password reset email',
                      subtitle: (d['email'] ?? '').toString(),
                      color: const Color(0xFFF5C542),
                      onTap: () async {
                        final email = (d['email'] ?? '').toString();
                        if (email.isEmpty) {
                          showToast(context, 'No email on this profile',
                              error: true);
                          return;
                        }
                        await _act(
                            context,
                            'password_reset',
                            '@${u.username}',
                            () => auth.sendPasswordResetEmail(email: email),
                            'Reset email sent');
                      }),
                  MenuRow(
                      icon: CupertinoIcons.square_arrow_right,
                      title: 'Force logout',
                      subtitle: 'Signs the user out on next app open',
                      color: const Color(0xFFFF6B6B),
                      onTap: isSelf
                          ? null
                          : () => _act(
                              context,
                              'force_logout',
                              '@${u.username}',
                              () => ref.update({'forceLogout': true}),
                              'User will be logged out')),
                  MenuRow(
                      icon: CupertinoIcons.clock_fill,
                      title: 'Temporary ban',
                      subtitle: 'Ban for 1, 7 or 30 days',
                      color: const Color(0xFFFF6B6B),
                      onTap: isSelf
                          ? null
                          : () async {
                              final days = await lumiSheet<int>(context,
                                  title: 'Temporary ban',
                                  child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (final n in [1, 7, 30])
                                          MenuRow(
                                              icon: CupertinoIcons.clock,
                                              title: '$n day${n == 1 ? '' : 's'}',
                                              onTap: () =>
                                                  Navigator.pop(context, n)),
                                      ]));
                              if (days == null || !context.mounted) return;
                              await _act(
                                  context,
                                  'temp_ban_${days}d',
                                  '@${u.username}',
                                  () => ref.update({
                                        'banned': true,
                                        'banReason':
                                            'Temporary ban ($days days)',
                                        'banUntil': Timestamp.fromDate(
                                            DateTime.now()
                                                .add(Duration(days: days))),
                                      }),
                                  'Banned for $days days');
                            }),
                  MenuRow(
                      icon: CupertinoIcons.speaker_slash_fill,
                      title: u.shadowMuted ? 'Remove shadow mute' : 'Shadow mute',
                      subtitle: 'Their posts are hidden from others',
                      color: const Color(0xFF9AA3C7),
                      onTap: isSelf
                          ? null
                          : () => _act(
                              context,
                              'shadow_mute',
                              '@${u.username}',
                              () => ref.update(
                                  {'shadowMuted': !u.shadowMuted}),
                              u.shadowMuted
                                  ? 'Shadow mute removed'
                                  : 'Shadow muted')),
                  MenuRow(
                      icon: CupertinoIcons.hand_raised_fill,
                      title: u.postingLimited
                          ? 'Allow posting'
                          : 'Limit posting',
                      subtitle: 'Block new posts/stories',
                      color: const Color(0xFFF59E0B),
                      onTap: isSelf
                          ? null
                          : () => _act(
                              context,
                              'posting_limit',
                              '@${u.username}',
                              () => ref.update(
                                  {'postingLimited': !u.postingLimited}),
                              u.postingLimited
                                  ? 'Posting allowed'
                                  : 'Posting limited')),
                  MenuRow(
                      icon: CupertinoIcons.star_fill,
                      title: 'Set Premium/VIP expiry',
                      subtitle: 'Choose days from today',
                      color: const Color(0xFFF5C542),
                      onTap: () async {
                        final days = await lumiSheet<int>(context,
                            title: 'Expiry in days',
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              for (final n in [7, 30, 90, 365])
                                MenuRow(
                                    icon: CupertinoIcons.calendar,
                                    title: '$n days',
                                    onTap: () => Navigator.pop(context, n)),
                            ]));
                        if (days == null || !context.mounted) return;
                        await _act(
                            context,
                            'set_expiry',
                            '@${u.username} ${days}d',
                            () => ref.update({
                                  'premiumUntil': Timestamp.fromDate(
                                      DateTime.now()
                                          .add(Duration(days: days))),
                                }),
                            'Expiry set to $days days');
                      }),
                  MenuRow(
                      icon: CupertinoIcons.list_bullet,
                      title: 'Login activity',
                      subtitle: 'Recent logins of this user',
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => LoginActivityPage(me: u)))),
                  MenuRow(
                      icon: CupertinoIcons.chart_bar_fill,
                      title: 'Activity counts',
                      subtitle: 'Posts, stories, groups, chats, mails',
                      onTap: () async {
                        Future<int> count(String col, String field) async {
                          try {
                            return await countOf(db
                                .collection(col)
                                .where(field, isEqualTo: uid));
                          } catch (_) {
                            return 0;
                          }
                        }

                        final posts = await count('posts', 'uid');
                        final stories = await count('stories', 'uid');
                        final mails = await count('mails', 'toUid');
                        final calls = await count('calls', 'callerId');
                        if (!context.mounted) return;
                        await lumiDialog<void>(context,
                            title: 'Activity counts',
                            subtitle:
                                'Posts $posts - Stories $stories - Mails received $mails - Calls made $calls',
                            child: const SizedBox.shrink());
                      }),
                  MenuRow(
                      icon: CupertinoIcons.arrow_2_circlepath,
                      title: 'Reset streaks',
                      subtitle: 'Clear chat streaks with this user',
                      onTap: () async {
                        final convs = await db
                            .collection('conversations')
                            .where('participants', arrayContains: uid)
                            .get();
                        for (final c in convs.docs) {
                          await c.reference.set({
                            'streakCount': 0,
                            'streakDate': '',
                            'streakPendingDate': '',
                            'streakPendingUsers': <String>[],
                          }, SetOptions(merge: true));
                        }
                        if (context.mounted) {
                          showToast(context, 'Streaks reset');
                        }
                      }),
                  MenuRow(
                      icon: CupertinoIcons.arrow_down_doc_fill,
                      title: 'Export user data',
                      subtitle: 'Copy profile JSON',
                      onTap: () async {
                        final data = Map<String, dynamic>.from(d)
                          ..remove('fcmToken');
                        await Clipboard.setData(ClipboardData(
                            text: const JsonEncoder.withIndent('  ').convert(
                                data.map((k, v) => MapEntry(
                                    k,
                                    v is Timestamp
                                        ? v.toDate().toIso8601String()
                                        : v)))));
                        if (context.mounted) {
                          showToast(context, 'User data copied');
                        }
                      }),
                  MenuRow(
                      icon: CupertinoIcons.checkmark_seal_fill,
                      title: 'Unverify user',
                      color: const Color(0xFF38BDF8),
                      onTap: () => _act(context, 'unverify', '@${u.username}',
                          () => ref.update({'badge': 'none'}),
                          'Badge removed')),
                  if (!isSelf)
                    MenuRow(
                        icon: CupertinoIcons.trash_fill,
                        title: 'Delete profile',
                        subtitle: 'Permanent — profile doc removed',
                        color: const Color(0xFFFF6B6B),
                        onTap: () async {
                          final ok = await lumiConfirm(
                              context,
                             'Delete @${u.username}?',
                             'This permanently deletes the profile. This cannot be undone.',
                              action: 'Delete',
                              destructive: true);
                          if (!ok || !context.mounted) return;
                          await _act(context, 'delete_user', '@${u.username}',
                              () => ref.delete(), 'Profile deleted');
                          if (context.mounted) Navigator.pop(context);
                        }),
                ]),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _chip(String s) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
            color: card2, borderRadius: BorderRadius.circular(16)),
        child: Text(s,
            style: const TextStyle(color: textDim, fontSize: 12)),
      );
}

// ---------------------------------------------------------------------------
// Content moderation: posts / stories / groups / channels / announcements
// ---------------------------------------------------------------------------

class AdminContentPage extends StatefulWidget {
  final AppUser me;
  final int tab;
  final String onlyUid;
  const AdminContentPage(
      {super.key, required this.me, this.tab = 0, this.onlyUid = ''});
  @override
  State<AdminContentPage> createState() => _AdminContentPageState();
}

class _AdminContentPageState extends State<AdminContentPage> {
  late int tab = widget.tab;
  String query = '';

  Future<void> _delete(
      BuildContext context, String what, Future<void> Function() fn) async {
    final ok = await lumiConfirm(context, 'Delete $what?',
       'This permanently deletes the $what for everyone.',
        action: 'Delete', destructive: true);
    if (!ok) return;
    try {
      await fn();
      await adminLog(widget.me, 'delete_$what', what);
      if (context.mounted) showToast(context, '${what[0].toUpperCase()}${what.substring(1)} deleted');
    } catch (e) {
      if (context.mounted) showToast(context, e.toString(), error: true);
    }
  }

  Widget _thumb(String url, {bool video = false}) {
    if (url.isEmpty || video) {
      return Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(
            color: card2, borderRadius: BorderRadius.circular(14)),
        child: Icon(
            video ? CupertinoIcons.play_fill : CupertinoIcons.photo,
            color: textDim),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Image.network(url,
          width: 54,
          height: 54,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
              width: 54,
              height: 54,
              color: card2,
              child: const Icon(CupertinoIcons.photo, color: textDim))),
    );
  }

  Widget _row(Widget leading, String title, String subtitle,
      {VoidCallback? onTap, VoidCallback? onDelete, VoidCallback? onEdit}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      child: GlowCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        onTap: onTap,
        child: Row(children: [
          leading,
          const SizedBox(width: 13),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: textMain,
                      fontWeight: FontWeight.w700,
                      fontSize: 15)),
              const SizedBox(height: 2),
              Text(subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: textDim, fontSize: 12.5)),
            ]),
          ),
          if (onEdit != null)
            IconButton(
                icon: const Icon(CupertinoIcons.pencil, color: purple),
                onPressed: onEdit),
          if (onDelete != null)
            IconButton(
                icon: const Icon(CupertinoIcons.trash_fill,
                    color: Color(0xFFFF6B6B)),
                onPressed: onDelete),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const tabs = ['Posts', 'Stories', 'Groups', 'Channels', 'Notices'];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Content moderation',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
          child: TextField(
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            style: const TextStyle(color: textMain),
            decoration:
                inputDeco('Search content', CupertinoIcons.search),
          ),
        ),
        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            children: [
              for (var i = 0; i < tabs.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () => setState(() => tab = i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 9),
                      decoration: BoxDecoration(
                        gradient: tab == i
                            ? LinearGradient(
                                colors: [accentColors.$1, accentColors.$2])
                            : null,
                        color: tab == i ? null : card,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFF2A3260)),
                      ),
                      child: Text(tabs[i],
                          style: TextStyle(
                              color: tab == i ? Colors.white : textDim,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(child: _body()),
      ]),
    );
  }

  bool _match(String s) =>
      query.isEmpty || s.toLowerCase().contains(query);

  Widget _body() {
    switch (tab) {
      case 0:
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: widget.onlyUid.isNotEmpty
              ? db
                  .collection('posts')
                  .where('uid', isEqualTo: widget.onlyUid)
                  .limit(50)
                  .snapshots()
              : postsStream(),
          builder: (context, snap) {
            var docs = [...(snap.data?.docs ?? [])];
            if (widget.onlyUid.isNotEmpty) {
              docs = docs
                 .where((d) => d.data()['uid'] == widget.onlyUid)
                 .toList();
            }
            docs = docs
               .where((d) => _match(
                   '${d.data()['caption']} ${d.data()['username']}'))
               .toList()
             ..sort((a, b) => ((b.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0)
                 .compareTo((a.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0));
            if (docs.isEmpty) {
              return const EmptyState(
                  icon: CupertinoIcons.photo,
                  title: 'No posts',
                  subtitle: 'Nothing to moderate here.');
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
              children: [
                for (final d in docs)
                  _row(
                    _thumb((d.data()['mediaUrl'] ?? '').toString(),
                        video: d.data()['type'] == 'video' ||
                            d.data()['type'] == 'reel'),
                    (d.data()['caption'] ?? 'Post').toString().isEmpty
                        ? 'Post'
                        : (d.data()['caption']).toString(),
                   '@${d.data()['username'] ?? ''} •  ${List.from(d.data()['likes'] ?? const []).length} •  ${d.data()['commentsCount'] ?? 0}',
                    onTap: () => openPostById(context, widget.me, d.id),
                    onDelete: () =>
                        _delete(context, 'post', () => d.reference.delete()),
                  ),
              ],
            );
          },
        );
      case 1:
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: storiesStream(),
          builder: (context, snap) {
            final docs = [...(snap.data?.docs ?? [])]
               .where((d) =>
                    _match('${d.data()['caption']} ${d.data()['username']}'))
               .toList()
             ..sort((a, b) => ((b.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0)
                 .compareTo((a.data()['createdAt'] as Timestamp?)
                          ?.millisecondsSinceEpoch ??
                      0));
            if (docs.isEmpty) {
              return const EmptyState(
                  icon: CupertinoIcons.circle_grid_hex,
                  title: 'No stories',
                  subtitle: 'Nothing to moderate here.');
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
              children: [
                for (final d in docs)
                  _row(
                    _thumb(
                        (d.data()['mediaUrl'] ?? d.data()['imageUrl'] ?? '')
                           .toString(),
                        video: d.data()['type'] == 'video'),
                    (d.data()['caption'] ?? 'Story').toString().isEmpty
                        ? 'Story'
                        : (d.data()['caption']).toString(),
                   '@${d.data()['username'] ?? ''} •  ${List.from(d.data()['viewers'] ?? const []).length} •  ${List.from(d.data()['likes'] ?? const []).length}',
                    onDelete: () => _delete(
                        context, 'story', () => d.reference.delete()),
                  ),
              ],
            );
          },
        );
      case 2:
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db.collection('groups').limit(50).snapshots(),
          builder: (context, snap) {
            final docs = [...(snap.data?.docs ?? [])]
               .where((d) => _match((d.data()['name'] ?? '').toString()))
               .toList();
            if (docs.isEmpty) {
              return const EmptyState(
                  icon: CupertinoIcons.person_3,
                  title: 'No groups',
                  subtitle: 'Nothing to moderate here.');
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
              children: [
                for (final d in docs)
                  _row(
                    GroupAvatar(
                        name: (d.data()['name'] ?? 'Group').toString(),
                        photoUrl: (d.data()['photoUrl'] ?? '').toString(),
                        size: 54),
                    (d.data()['name'] ?? 'Group').toString(),
                   '${List.from(d.data()['members'] ?? const []).length} members • ${(d.data()['lastMessage'] ?? '').toString()}',
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => GroupChatPage(
                                me: widget.me, groupId: d.id))),
                    onEdit: () async {
                      final t = await lumiTextDialog(context, title: 'Rename group',
                          initial: (d.data()['name'] ?? '').toString());
                      if (t == null || t.isEmpty) return;
                      await d.reference.update({'name': t});
                      await adminLog(widget.me, 'rename_group', t);
                      if (context.mounted) showToast(context, 'Group renamed');
                    },
                    onDelete: () => _delete(context, 'group',
                        () => deleteGroupWithMessages(d.id)),
                  ),
              ],
            );
          },
        );
      case 3:
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db.collection('channels').limit(50).snapshots(),
          builder: (context, snap) {
            final docs = [...(snap.data?.docs ?? [])]
               .where((d) => _match((d.data()['name'] ?? '').toString()))
               .toList();
            if (docs.isEmpty) {
              return const EmptyState(
                  icon: CupertinoIcons.speaker_2,
                  title: 'No channels',
                  subtitle: 'Nothing to moderate here.');
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
              children: [
                for (final d in docs)
                  _row(
                    GroupAvatar(
                        name: (d.data()['name'] ?? 'Channel').toString(),
                        photoUrl: (d.data()['photoUrl'] ?? '').toString(),
                        size: 54),
                    (d.data()['name'] ?? 'Channel').toString(),
                   '${List.from(d.data()['followers'] ?? const []).length} followers • ${(d.data()['description'] ?? '').toString()}',
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => ChannelPage(
                                me: widget.me, channelId: d.id))),
                    onDelete: () => _delete(context, 'channel',
                        () => deleteWithMessages(d.reference)),
                  ),
              ],
            );
          },
        );
      default:
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db.collection('announcements').limit(50).snapshots(),
          builder: (context, snap) {
            final docs = [...(snap.data?.docs ?? [])]
               .where((d) => _match((d.data()['text'] ?? '').toString()))
               .toList();
            if (docs.isEmpty) {
              return const EmptyState(
                  icon: CupertinoIcons.speaker_2,
                  title: 'No notices',
                  subtitle: 'Broadcast announcements will appear here.');
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
              children: [
                for (final d in docs)
                  _row(
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                          gradient: LinearGradient(
                              colors: [accentColors.$1, accentColors.$2]),
                          borderRadius: BorderRadius.circular(14)),
                      child: const Icon(CupertinoIcons.speaker_2_fill,
                          color: Colors.white),
                    ),
                    (d.data()['text'] ?? 'Notice').toString(),
                   'Notice • ${relativeTime(d.data()['createdAt'] as Timestamp?)}',
                    onDelete: () => _delete(context, 'notice',
                        () => d.reference.delete()),
                  ),
              ],
            );
          },
        );
    }
  }
}

// ---------------------------------------------------------------------------
// Review queues: reports / verified / appeals
// ---------------------------------------------------------------------------

class AdminQueuesPage extends StatefulWidget {
  final AppUser me;
  final int tab;
  const AdminQueuesPage({super.key, required this.me, this.tab = 0});
  @override
  State<AdminQueuesPage> createState() => _AdminQueuesPageState();
}

class _AdminQueuesPageState extends State<AdminQueuesPage> {
  late int tab = widget.tab;
  late final List<Future<int>> _queueCounts = [
    countOf(db.collection('reports').where('status', isEqualTo: 'pending')),
    countOf(db
        .collection('verifiedRequests')
        .where('status', isEqualTo: 'pending')),
    countOf(db.collection('appeals').where('status', isEqualTo: 'pending')),
  ];
  @override
  Widget build(BuildContext context) {
    const tabs = ['Reports', 'Verified', 'Appeals'];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Review queues',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: Column(children: [
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
            children: [
              for (var i = 0; i < tabs.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () => setState(() => tab = i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      decoration: BoxDecoration(
                        gradient: tab == i
                            ? LinearGradient(
                                colors: [accentColors.$1, accentColors.$2])
                            : null,
                        color: tab == i ? null : card,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFF2A3260)),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(tabs[i],
                            style: TextStyle(
                                color: tab == i ? Colors.white : textDim,
                                fontWeight: FontWeight.w700)),
                        const SizedBox(width: 7),
                        FutureBuilder<int>(
                          future: _queueCounts[i],
                          builder: (context, snap) =>
                              CountDot(count: snap.data ?? 0),
                        ),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
            children: [
              if (tab == 0) AdminReportsSection(me: widget.me),
              if (tab == 1) AdminVerifiedSection(me: widget.me),
              if (tab == 2) AdminAppealsSection(me: widget.me),
            ],
          ),
        ),
      ]),
    );
  }
}

class AdminAppealsSection extends StatelessWidget {
  final AppUser me;
  const AdminAppealsSection({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: db.collection('appeals').limit(50).snapshots(),
      builder: (context, snap) {
        final docs = snap.data?.docs ?? [];
        if (docs.isEmpty) {
          return const EmptyState(
              icon: CupertinoIcons.hand_raised,
              title: 'No ban appeals',
              subtitle: 'Appeals from banned users appear here.');
        }
        return Column(children: [
          for (final d in docs)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              child: GlowCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                         '${d.data()['name'] ?? ''} (@${d.data()['username'] ?? ''})',
                          style: const TextStyle(
                              color: textMain, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Text((d.data()['text'] ?? '').toString(),
                          style: const TextStyle(
                              color: textDim, height: 1.45)),
                      const SizedBox(height: 14),
                      Row(children: [
                        Expanded(
                          child: lumiActionBtn('Approve & unban', () async {
                            await db
                               .collection('users')
                               .doc(d.id)
                               .update({'banned': false, 'banReason': ''});
                            await d.reference.delete();
                            await adminLog(me, 'approve_appeal', d.id);
                            if (context.mounted) {
                              showToast(context, 'Appeal approved');
                            }
                          }),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: lumiActionBtn('Reject', () async {
                            await d.reference.delete();
                            await adminLog(me, 'reject_appeal', d.id);
                            if (context.mounted) {
                              showToast(context, 'Appeal rejected');
                            }
                          }, destructive: true),
                        ),
                      ]),
                    ]),
              ),
            ),
        ]);
      },
    );
  }
}

// ---------------------------------------------------------------------------
// App control: maintenance / update / feature flags / banned words / welcome
// ---------------------------------------------------------------------------

class AdminAppControl extends StatelessWidget {
  final AppUser me;
  const AdminAppControl({super.key, required this.me});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: configStream(),
      builder: (context, snap) {
        final cfg = snap.data?.data() ?? <String, dynamic>{};
        Future<void> setCfg(Map<String, dynamic> v, String log) async {
          await db
             .collection('config')
             .doc('app')
             .set(v, SetOptions(merge: true));
          await adminLog(me, log, v.toString());
        }

        Widget toggle(String label, String sub, String key,
            {bool def = false}) {
          final val = cfg[key] is bool ? cfg[key] as bool : def;
          return MenuRow(
            icon: Icons.toggle_on,
            title: label,
            subtitle: sub,
            trailing: LumiSwitch(
                value: val,
                onChanged: (v) => setCfg({key: v}, 'config_$key=$v')),
          );
        }

        final banned = List<String>.from(cfg['bannedWords'] ?? const []);
        return GlowCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Column(children: [
            MenuRow(
                icon: CupertinoIcons.info_circle_fill,
                title: 'Current version',
                subtitle: 'Lumi Chat v$realVersionName ($realVersionCode)'),
            toggle('Maintenance mode', 'Block non-admin users', 'maintenance'),
            toggle('Force update', 'Users must update to continue',
               'forceUpdate'),
            const Divider(color: Color(0xFF232B4D)),
            toggle('Stories enabled', 'Story upload & viewing', 'flagStories',
                def: true),
            toggle('Posts enabled', 'Feed posts & reels', 'flagPosts',
                def: true),
            toggle('Calls enabled', 'Audio calls', 'flagCalls', def: true),
            toggle('Signups enabled', 'New account creation', 'flagSignup',
                def: true),
            const Divider(color: Color(0xFF232B4D)),
            MenuRow(
                icon: CupertinoIcons.arrow_down_circle_fill,
                title: 'Update settings',
                subtitle:
                   'Latest ${cfg['latestVersionCode'] ?? 0} • Min ${cfg['minVersionCode'] ?? 0} • ${cfg['updatePublished'] == false ? 'Hidden' : 'Live'}',
                color: const Color(0xFF2DD4BF),
                onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => AdminUpdatePage(me: me)))),
            MenuRow(
                icon: CupertinoIcons.text_bubble_fill,
                title: 'Welcome message',
                subtitle: (cfg['welcomeMessage'] ?? 'Not set').toString(),
                color: const Color(0xFFF5C542),
                onTap: () async {
                  final t = await lumiTextDialog(context, title: 'Welcome message',
                      hint: 'Shown once to each user...',
                      initial: (cfg['welcomeMessage'] ?? '').toString(),
                      maxLines: 3);
                  if (t == null) return;
                  await setCfg({'welcomeMessage': t}, 'welcome_message');
                  if (context.mounted) showToast(context, 'Welcome saved');
                }),
            MenuRow(
                icon: CupertinoIcons.nosign,
                title: 'Banned words (${banned.length})',
                subtitle: banned.isEmpty
                    ? 'Messages with these words are blocked'
                    : banned.join(', '),
                color: const Color(0xFFFF6B6B),
                onTap: () async {
                  final t = await lumiTextDialog(context, title: 'Banned words',
                      hint: 'word1, word2, word3',
                      initial: banned.join(', '),
                      maxLines: 3);
                  if (t == null) return;
                  final words = t
                     .split(',')
                     .map((e) => e.trim().toLowerCase())
                     .where((e) => e.isNotEmpty)
                     .toList();
                  await setCfg({'bannedWords': words}, 'banned_words');
                  if (context.mounted) {
                    showToast(context, '${words.length} banned words saved');
                  }
                }),
            MenuRow(
                icon: CupertinoIcons.speaker_2_fill,
                title: 'Remove current notice',
                subtitle: 'Delete the announcement banner for everyone',
                color: const Color(0xFFFF6B6B),
                onTap: () async {
                  final ok = await lumiConfirm(context, 'Remove notice?',
                     'The announcement banner will disappear for all users.',
                      action: 'Remove', destructive: true);
                  if (!ok) return;
                  try {
                    await db.collection('announcements').doc('latest').delete();
                    await adminLog(me, 'remove_notice', 'latest');
                    if (context.mounted) showToast(context, 'Notice removed');
                  } catch (e) {
                    if (context.mounted) {
                      showToast(context, e.toString(), error: true);
                    }
                  }
                }),
          ]),
        );
      },
    );
  }

}

// ---------------------------------------------------------------------------
// Cloudflare R2 storage manager (Worker admin endpoints, ID-token auth)
// ---------------------------------------------------------------------------

class AdminStoragePage extends StatefulWidget {
  final AppUser me;
  const AdminStoragePage({super.key, required this.me});
  @override
  State<AdminStoragePage> createState() => _AdminStoragePageState();
}

class _AdminStoragePageState extends State<AdminStoragePage> {
  List<Map<String, dynamic>> objects = [];
  String? cursor;
  bool loading = true;
  bool loadingMore = false;
  String error = '';
  String prefix = 'uploads/';

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  Future<Map<String, String>> _headers() async {
    final token = await auth.currentUser?.getIdToken();
    return {'authorization': 'Bearer ${token ?? ''}'};
  }

  Future<void> _load({bool reset = false}) async {
    setState(() {
      if (reset) {
        loading = true;
        objects = [];
        cursor = null;
      } else {
        loadingMore = true;
      }
      error = '';
    });
    try {
      final uri = Uri.parse('$r2UploadEndpoint/admin/storage/list').replace(
          queryParameters: {
           'prefix': prefix,
            if (!reset && cursor != null) 'cursor': cursor!,
          });
      final res = await http
         .get(uri, headers: await _headers())
         .timeout(const Duration(seconds: 30));
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        throw Exception(
            (data['error'] ?? 'Storage error ${res.statusCode}').toString());
      }
      final list = (data['objects'] as List? ?? const [])
         .map((e) => Map<String, dynamic>.from(e as Map))
         .toList();
      setState(() {
        objects = reset ? list : [...objects,...list];
        cursor = data['cursor']?.toString();
        if (data['truncated'] != true) cursor = null;
      });
    } catch (e) {
      setState(() => error = friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
          loadingMore = false;
        });
      }
    }
  }

  Future<void> _deleteObject(Map<String, dynamic> o) async {
    final key = (o['key'] ?? '').toString();
    final ok = await lumiConfirm(context, 'Delete file?',
       '$key\n\nThis permanently deletes the file from Cloudflare storage.',
        action: 'Delete', destructive: true);
    if (!ok) return;
    try {
      final res = await http
         .post(Uri.parse('$r2UploadEndpoint/admin/storage/delete'),
              headers: {
               ...(await _headers()),
               'content-type': 'application/json'
              },
              body: jsonEncode({'key': key}))
         .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        throw Exception((data['error'] ?? 'Delete failed').toString());
      }
      await adminLog(widget.me, 'storage_delete', key);
      setState(() => objects.removeWhere((x) => x['key'] == key));
      if (mounted) showToast(context, 'File deleted');
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalBytes = objects.fold<num>(
        0, (s, o) => s + ((o['size'] as num?) ?? 0));
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Cloudflare storage',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
        actions: [
          IconButton(
              icon: const Icon(CupertinoIcons.refresh, color: textMain),
              onPressed: () => _load(reset: true)),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator(color: purple))
          : error.isNotEmpty
              ? EmptyState(
                  icon: CupertinoIcons.cloud,
                  title: 'Storage unavailable',
                  subtitle:
                     '$error\n\nDeploy the updated Worker code, then tap refresh.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 26),
                  children: [
                    Row(children: [
                      Expanded(
                          child: StatCard(
                              label: 'Files shown',
                              value: fmtCount(objects.length),
                              icon: CupertinoIcons.doc_fill,
                              color: const Color(0xFFF59E0B))),
                      const SizedBox(width: 12),
                      Expanded(
                          child: StatCard(
                              label: 'Size shown',
                              value: fmtBytes(totalBytes),
                              icon: CupertinoIcons.chart_bar_fill,
                              color: const Color(0xFF2DD4BF))),
                    ]),
                    const SizedBox(height: 14),
                    Row(children: [
                      for (final p in const ['uploads/', ''])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () {
                              prefix = p;
                              _load(reset: true);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 15, vertical: 9),
                              decoration: BoxDecoration(
                                gradient: prefix == p
                                    ? LinearGradient(colors: [
                                        accentColors.$1,
                                        accentColors.$2
                                      ])
                                    : null,
                                color: prefix == p ? null : card,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                    color: const Color(0xFF2A3260)),
                              ),
                              child: Text(p.isEmpty ? 'All files' : 'Uploads',
                                  style: TextStyle(
                                      color: prefix == p
                                          ? Colors.white
                                          : textDim,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13)),
                            ),
                          ),
                        ),
                    ]),
                    const SizedBox(height: 14),
                    if (objects.isEmpty)
                      const EmptyState(
                          icon: CupertinoIcons.cloud,
                          title: 'No files',
                          subtitle: 'Uploaded media will appear here.'),
                    for (final o in objects)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: GlowCard(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          onTap: () => launchUrl(
                              Uri.parse('$r2PublicBase/${o['key']}'),
                              mode: LaunchMode.externalApplication),
                          child: Row(children: [
                            _storageThumb(o),
                            const SizedBox(width: 13),
                            Expanded(
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text((o['key'] ?? '').toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: textMain,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13.5)),
                                    const SizedBox(height: 2),
                                    Text(
                                       '${fmtBytes((o['size'] as num?) ?? 0)} • ${(o['contentType'] ?? '').toString()}',
                                        style: const TextStyle(
                                            color: textDim, fontSize: 12)),
                                  ]),
                            ),
                            IconButton(
                                icon: const Icon(CupertinoIcons.trash_fill,
                                    color: Color(0xFFFF6B6B)),
                                onPressed: () => _deleteObject(o)),
                          ]),
                        ),
                      ),
                    if (cursor != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: GradientButton(
                            label: loadingMore
                                ? 'Loading...'
                                : 'Load more files',
                            onTap:
                                loadingMore ? () {} : () => _load()),
                      ),
                  ],
                ),
    );
  }

  Widget _storageThumb(Map<String, dynamic> o) {
    final type = (o['contentType'] ?? '').toString();
    final key = (o['key'] ?? '').toString();
    if (type.startsWith('image/')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.network('$r2PublicBase/$key',
            width: 54,
            height: 54,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(
                width: 54,
                height: 54,
                color: card2,
                child: const Icon(CupertinoIcons.photo, color: textDim))),
      );
    }
    return Container(
      width: 54,
      height: 54,
      decoration:
          BoxDecoration(color: card2, borderRadius: BorderRadius.circular(14)),
      child: Icon(
          type.startsWith('video/')
              ? CupertinoIcons.play_fill
              : type.startsWith('audio/')
                  ? CupertinoIcons.music_note_2
                  : CupertinoIcons.doc_fill,
          color: textDim),
    );
  }
}

// ---------------------------------------------------------------------------
// Admin activity log
// ---------------------------------------------------------------------------

class AdminLogPage extends StatelessWidget {
  final AppUser me;
  const AdminLogPage({super.key, required this.me});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(CupertinoIcons.back, color: textMain),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Activity log',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: db
            .collection('adminLogs')
            .orderBy('createdAt', descending: true)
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
                icon: CupertinoIcons.list_bullet,
                title: 'No activity yet',
                subtitle: 'Admin actions will be recorded here.');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
            children: [
              for (final d in docs)
                Container(
                  margin: const EdgeInsets.only(bottom: 9),
                  child: GlowCard(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 15, vertical: 12),
                    child: Row(children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                            color: purple.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(12)),
                        child: const Icon(CupertinoIcons.shield_fill,
                            color: purple, size: 19),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((d.data()['action'] ?? '').toString(),
                                  style: const TextStyle(
                                      color: textMain,
                                      fontWeight: FontWeight.w800)),
                              Text(
                                 '${d.data()['adminName'] ?? ''} • ${d.data()['target'] ?? ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: textDim, fontSize: 12.5)),
                            ]),
                      ),
                      Text(
                          relativeTime(
                              d.data()['createdAt'] as Timestamp?),
                          style: const TextStyle(
                              color: textDim, fontSize: 12)),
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
