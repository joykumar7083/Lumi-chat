part of 'main.dart';

// ---------------------------------------------------------------------------
// Premium UI layer: custom glass/gradient dialogs & sheets (no iOS dialogs),
// local preferences (accent, font size, privacy/notification toggles that
// are actually read by chat/presence code), shared premium widgets.
// ---------------------------------------------------------------------------

final ValueNotifier<Map<String, dynamic>> appPrefs =
    ValueNotifier<Map<String, dynamic>>(<String, dynamic>{});

Future<File> _prefsFile() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/lumi_prefs.json');
}

Future<void> loadAppPrefs() async {
  try {
    final f = await _prefsFile();
    if (await f.exists()) {
      final d = jsonDecode(await f.readAsString());
      if (d is Map) {
        appPrefs.value = Map<String, dynamic>.from(d);
      }
    }
  } catch (_) {}
}

Future<void> setPref(String key, dynamic value) async {
  final next = Map<String, dynamic>.from(appPrefs.value)..[key] = value;
  appPrefs.value = next;
  try {
    final f = await _prefsFile();
    await f.writeAsString(jsonEncode(next));
  } catch (_) {}
}

bool prefBool(String key, {bool def = true}) =>
    appPrefs.value[key] is bool ? appPrefs.value[key] as bool : def;
String prefString(String key, {String def = ''}) =>
    (appPrefs.value[key] ?? def).toString();
int prefInt(String key, {int def = 0}) =>
    (appPrefs.value[key] as num?)?.toInt() ?? def;
double prefDouble(String key, {double def = 1}) =>
    (appPrefs.value[key] as num?)?.toDouble() ?? def;
List<String> prefStringList(String key) =>
    List<String>.from((appPrefs.value[key] as List?) ?? const []);

const List<(String, Color, Color)> accentOptions = [
  ('Violet', Color(0xFF8B5CF6), Color(0xFF6D28D9)),
  ('Pink', Color(0xFFEC4899), Color(0xFFBE185D)),
  ('Gold', Color(0xFFF5C542), Color(0xFFD97706)),
  ('Teal', Color(0xFF2DD4BF), Color(0xFF0F766E)),
  ('Blue', Color(0xFF38BDF8), Color(0xFF2563EB)),
  ('Red', Color(0xFFFF6B6B), Color(0xFFDC2626)),
];

(Color, Color) get accentColors {
  final name = prefString('accent', def: 'Violet');
  for (final o in accentOptions) {
    if (o.$1 == name) return (o.$2, o.$3);
  }
  return (purple, purple2);
}

/// Premium glass dialog shell used by every custom dialog in the app.
Future<T?> lumiDialog<T>(BuildContext context,
    {required String title,
    String? subtitle,
    required Widget child,
    List<Widget> actions = const []}) {
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: title,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    transitionDuration: const Duration(milliseconds: 240),
    transitionBuilder: (_, anim, __, c) => FadeTransition(
      opacity: anim,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.92, end: 1).animate(
            CurvedAnimation(parent: anim, curve: Curves.easeOutBack)),
        child: c,
      ),
    ),
    pageBuilder: (ctx, _, __) => Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22),
        child: Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 460),
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF1E2547), Color(0xFF12172E)],
              ),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                  color: accentColors.$1.withValues(alpha: 0.35)),
              boxShadow: [
                BoxShadow(
                    color: accentColors.$1.withValues(alpha: 0.28),
                    blurRadius: 34,
                    offset: const Offset(0, 14)),
              ],
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                            colors: [accentColors.$1, accentColors.$2]),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(CupertinoIcons.sparkles,
                          color: Colors.white, size: 19),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(title,
                          style: const TextStyle(
                              color: textMain,
                              fontSize: 19,
                              fontWeight: FontWeight.w900)),
                    ),
                  ]),
                  if (subtitle != null && subtitle.isNotEmpty)...[
                    const SizedBox(height: 8),
                    Text(subtitle,
                        style: const TextStyle(
                            color: textDim, height: 1.45, fontSize: 13.5)),
                  ],
                  const SizedBox(height: 16),
                  child,
                  if (actions.isNotEmpty)...[
                    const SizedBox(height: 20),
                    Row(children: [
                      for (var i = 0; i < actions.length; i++)...[
                        if (i > 0) const SizedBox(width: 10),
                        Expanded(child: actions[i]),
                      ],
                    ]),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Widget lumiCancelBtn(BuildContext context, {String label = 'Cancel'}) =>
    GestureDetector(
      onTap: () => Navigator.pop(context, false),
      child: Container(
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: card2, borderRadius: BorderRadius.circular(16)),
        child: Text(label,
            style: const TextStyle(
                color: textMain, fontWeight: FontWeight.w700)),
      ),
    );

Widget lumiActionBtn(String label, VoidCallback onTap,
        {bool destructive = false}) =>
    GestureDetector(
      onTap: onTap,
      child: Container(
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: destructive
              ? const LinearGradient(
                  colors: [Color(0xFFFF6B6B), Color(0xFFDC2626)])
              : LinearGradient(colors: [accentColors.$1, accentColors.$2]),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
                color: (destructive
                        ? const Color(0xFFFF6B6B)
                        : accentColors.$1)
                   .withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 6)),
          ],
        ),
        child: Text(label,
            style: const TextStyle(
                color: Colors.white, fontWeight: FontWeight.w800)),
      ),
    );

/// Custom premium confirm dialog (replaces iOS-style dialogs everywhere
/// confirmDialog is used).
Future<bool> lumiConfirm(BuildContext context, String title, String body,
    {String action = 'OK', bool destructive = false}) async {
  final r = await lumiDialog<bool>(context,
      title: title,
      subtitle: body,
      child: const SizedBox.shrink(),
      actions: [
        lumiCancelBtn(context),
        lumiActionBtn(action, () => Navigator.pop(context, true),
            destructive: destructive),
      ]);
  return r ?? false;
}

/// Custom premium text-input dialog. Returns entered text or null.
Future<String?> lumiTextDialog(BuildContext context,
    {required String title,
    String hint = '',
    String initial = '',
    String action = 'Save',
    int maxLines = 1,
    TextInputType? keyboardType}) async {
  final c = TextEditingController(text: initial);
  final r = await lumiDialog<String>(context,
      title: title,
      child: TextField(
        controller: c,
        maxLines: maxLines,
        keyboardType: keyboardType,
        autofocus: true,
        style: const TextStyle(color: textMain),
        decoration: inputDeco(hint.isEmpty ? title : hint,
            CupertinoIcons.pencil),
      ),
      actions: [
        GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Container(
            height: 50,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: card2, borderRadius: BorderRadius.circular(16)),
            child: const Text('Cancel',
                style: TextStyle(
                    color: textMain, fontWeight: FontWeight.w700)),
          ),
        ),
        lumiActionBtn(action, () => Navigator.pop(context, c.text.trim())),
      ]);
  return r;
}

/// Custom premium bottom sheet shell.
Future<T?> lumiSheet<T>(BuildContext context,
    {required String title, required Widget child}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Container(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.88),
      padding: EdgeInsets.fromLTRB(
          22, 14, 22, MediaQuery.of(ctx).viewInsets.bottom + 22),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1E2547), Color(0xFF10142A)],
        ),
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 46,
                height: 5,
                decoration: BoxDecoration(
                    color: textDim.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(4)),
              ),
            ),
            const SizedBox(height: 18),
            Text(title,
                style: const TextStyle(
                    color: textMain,
                    fontSize: 21,
                    fontWeight: FontWeight.w900)),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    ),
  );
}

/// Glowing premium card.
class GlowCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  const GlowCard(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(18),
      this.onTap});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1B2140), Color(0xFF131830)],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF2A3260)),
          boxShadow: [
            BoxShadow(
                color: accentColors.$1.withValues(alpha: 0.13),
                blurRadius: 22,
                offset: const Offset(0, 10)),
          ],
        ),
        child: child,
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  const SectionTitle(this.title, {super.key, this.subtitle});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 4,
              height: 20,
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                      colors: [accentColors.$1, accentColors.$2]),
                  borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(width: 10),
            Text(title,
                style: const TextStyle(
                    color: textMain,
                    fontSize: 18,
                    fontWeight: FontWeight.w900)),
          ]),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 3),
              child: Text(subtitle!,
                  style: const TextStyle(color: textDim, fontSize: 12.5)),
            ),
        ]),
      );
}

/// Animated gradient stat card for the admin dashboard.
class StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  final int badgeCount;
  const StatCard(
      {super.key,
      required this.label,
      required this.value,
      required this.icon,
      required this.color,
      this.onTap,
      this.badgeCount = 0});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              color.withValues(alpha: 0.30),
              const Color(0xFF141936),
            ],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: color.withValues(alpha: 0.45)),
          boxShadow: [
            BoxShadow(
                color: color.withValues(alpha: 0.25),
                blurRadius: 20,
                offset: const Offset(0, 10)),
          ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: color, size: 20),
            ),
            const Spacer(),
            CountDot(count: badgeCount),
            if (badgeCount > 0) const SizedBox(width: 6),
            if (onTap != null)
              const Icon(CupertinoIcons.chevron_right,
                  color: textDim, size: 16),
          ]),
          const SizedBox(height: 14),
          Text(value,
              style: const TextStyle(
                  color: textMain,
                  fontSize: 27,
                  fontWeight: FontWeight.w900)),
          const SizedBox(height: 2),
          Text(label,
              style: const TextStyle(color: textDim, fontSize: 12.5)),
        ]),
      ),
    );
  }
}

/// Small pink count badge used for unread indicators everywhere.
class CountDot extends StatelessWidget {
  final int count;
  const CountDot({super.key, required this.count});
  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
          color: const Color(0xFFFF3B30),
          borderRadius: BorderRadius.circular(12)),
      child: Text(count > 99 ? '99+' : '$count',
          style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w800)),
    );
  }
}

/// Notification types that belong to Settings (security / account), NOT
/// general social activity. Like/comment/follow/friend/story/call/message
/// notifications must never light the Settings or Profile-tab dot — those
/// live on the bell only.
bool isSettingsNotification(String type) {
  final t = type.toLowerCase();
  // 'mail' excluded: unread mail is counted from the mails collection.
  return t == 'login_alert' ||
      t.contains('security') ||
      t.contains('password') ||
      t.contains('device') ||
      t.contains('verified') ||
      t.contains('appeal') ||
      t.contains('ban') ||
      t.contains('update');
}

/// Red dot for Settings entry + Profile tab: unread settings-related
/// notifications + unread mail + 1 when an app update is available.
class SettingsCountDot extends StatelessWidget {
  final String uid;
  const SettingsCountDot({super.key, required this.uid});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: notificationsStream(uid),
      builder: (context, ns) {
        final settingsUnread = (ns.data?.docs ?? [])
            .where((d) =>
                d.data()['read'] != true &&
                isSettingsNotification((d.data()['type'] ?? '').toString()))
            .length;
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: mailsStream(uid),
          builder: (context, ms) {
            final mailUnread = (ms.data?.docs ?? [])
                .where((d) =>
                    d.data()['read'] != true && d.data()['trashed'] != true)
                .length;
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: configStream(),
              builder: (context, cs) {
                final cfg = cs.data?.data() ?? const <String, dynamic>{};
                final update = updateAvailable(cfg) ? 1 : 0;
                return CountDot(count: settingsUnread + mailUnread + update);
              },
            );
          },
        );
      },
    );
  }
}

/// Trailing red dot for a specific settings row: counts only unread
/// notifications whose type matches [types] (substring match), so the
/// dot path Profile tab -> Settings -> this row can be followed.
/// Reuses the shared notifications stream (no extra listener/read).
class SettingsRowDot extends StatelessWidget {
  final String uid;
  final List<String> types;
  const SettingsRowDot({super.key, required this.uid, required this.types});
  @override
  Widget build(BuildContext context) =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: notificationsStream(uid),
        builder: (context, snap) {
          final n = (snap.data?.docs ?? []).where((d) {
            if (d.data()['read'] == true) return false;
            final t = (d.data()['type'] ?? '').toString().toLowerCase();
            return types.any(t.contains);
          }).length;
          return Row(mainAxisSize: MainAxisSize.min, children: [
            CountDot(count: n),
            if (n > 0) const SizedBox(width: 8),
            const Icon(CupertinoIcons.chevron_right,
                color: textDim, size: 17),
          ]);
        },
      );
}

/// Trailing red dot on the About row when an app update is available.
class UpdateRowDot extends StatelessWidget {
  const UpdateRowDot({super.key});
  @override
  Widget build(BuildContext context) =>
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: configStream(),
        builder: (context, snap) {
          final n =
              updateAvailable(snap.data?.data() ?? const {}) ? 1 : 0;
          return Row(mainAxisSize: MainAxisSize.min, children: [
            CountDot(count: n),
            if (n > 0) const SizedBox(width: 8),
            const Icon(CupertinoIcons.chevron_right,
                color: textDim, size: 17),
          ]);
        },
      );
}

/// Premium settings/action row.
class MenuRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Color color;
  final Widget? trailing;
  final VoidCallback? onTap;
  final int badgeCount;
  const MenuRow(
      {super.key,
      required this.icon,
      required this.title,
      this.subtitle,
      this.color = purple,
      this.trailing,
      this.onTap,
      this.badgeCount = 0});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                color.withValues(alpha: 0.32),
                color.withValues(alpha: 0.14)
              ]),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: textMain,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700)),
                  if (subtitle != null)
                    Text(subtitle!,
                        style: const TextStyle(
                            color: textDim, fontSize: 12.5, height: 1.35)),
                ]),
          ),
          if (badgeCount > 0) ...[
            CountDot(count: badgeCount),
            const SizedBox(width: 8),
          ],
          trailing ??
              (onTap != null
                  ? const Icon(CupertinoIcons.chevron_right,
                      color: textDim, size: 17)
                  : const SizedBox.shrink()),
        ]),
      ),
    );
  }
}

class LumiSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const LumiSwitch({super.key, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => Switch(
        value: value,
        onChanged: onChanged,
        activeThumbColor: Colors.white,
        activeTrackColor: accentColors.$1,
        inactiveThumbColor: textDim,
        inactiveTrackColor: card2,
      );
}

String fmtBytes(num bytes) {
  if (bytes < 1024) return '${bytes.toInt()} B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String fmtCount(num n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
  return '${n.toInt()}';
}
