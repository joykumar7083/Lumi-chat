part of 'main.dart';

// Premium UI helpers: friendly errors, upload progress, shimmer.

/// Map raw Firebase / network errors to a short, friendly message.
String friendlyError(Object e) {
  final s = e.toString();
  if (s.contains('permission-denied') || s.contains('PERMISSION_DENIED')) {
    return 'Permission denied — publish the latest Firestore rules in Firebase Console, then try again.';
  }
  if (s.contains('unavailable') || s.contains('network') ||
      s.contains('SocketException')) {
    return 'Network problem. Check your connection and try again.';
  }
  if (s.contains('already-exists')) return 'That already exists.';
  if (s.contains('not-found')) return 'Not found. It may have been deleted.';
  return s.replaceFirst('Exception: ', '');
}

/// Run [task] showing a premium upload progress dialog (percentage bar)
/// as soon as the task reports progress. Picker/crop run before the
/// dialog appears, so cancelling them shows nothing.
Future<T> runWithUploadProgress<T>(
  BuildContext context,
  String label,
  Future<T> Function(void Function(double progress) report) task,
) async {
  final progress = ValueNotifier<double>(0);
  var shown = false;
  void report(double p) {
    progress.value = p.clamp(0, 1);
    if (!shown && context.mounted) {
      shown = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          backgroundColor: card,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          content: ValueListenableBuilder<double>(
            valueListenable: progress,
            builder: (_, v, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                          colors: [purple, Color(0xFFEC4899)]),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(CupertinoIcons.cloud_upload_fill,
                        color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(label,
                        style: const TextStyle(
                            color: textMain,
                            fontSize: 16,
                            fontWeight: FontWeight.w800)),
                  ),
                  Text('${(v * 100).round()}%',
                      style: const TextStyle(
                          color: purple,
                          fontSize: 16,
                          fontWeight: FontWeight.w800)),
                ]),
                const SizedBox(height: 18),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: v <= 0 ? null : v,
                    minHeight: 9,
                    backgroundColor: card2,
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(purple),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                    v >= 1
                        ? 'Processing...'
                        : 'Uploading... keep the app open',
                    style: const TextStyle(color: textDim, fontSize: 12.5)),
              ],
            ),
          ),
        ),
      );
    }
  }

  try {
    return await task(report);
  } finally {
    if (shown && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    Future<void>.delayed(const Duration(milliseconds: 350), progress.dispose);
  }
}

/// Shimmer placeholder block for loading states.
class ShimmerBox extends StatefulWidget {
  final double height;
  final double radius;
  const ShimmerBox({super.key, this.height = 90, this.radius = 20});
  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200))
    ..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Container(
        height: widget.height,
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          gradient: LinearGradient(
            begin: Alignment(-1 - _c.value * 2, 0),
            end: Alignment(1 - _c.value * 2, 0),
            colors: const [card, card2, card],
          ),
        ),
      ),
    );
  }
}


/// Instagram-style profile share card (QR-like) with copy action.
void showProfileShareCard(BuildContext context, AppUser me) {
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [purple2, Color(0xFFEC4899), Color(0xFFF5C542)],
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(children: [
            Avatar(user: me, size: 84),
            const SizedBox(height: 12),
            Text(me.name,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w900)),
            Text('@${me.username} on Lumi Chat',
                style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 14),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text('lumichat://@${me.username}',
                  style: const TextStyle(
                      color: Color(0xFF1B1040),
                      fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
        const SizedBox(height: 18),
        GradientButton(
          label: 'Copy profile link',
          onTap: () async {
            await Clipboard.setData(
                ClipboardData(text: '@${me.username} on Lumi Chat'));
            if (ctx.mounted) Navigator.pop(ctx);
            if (context.mounted) {
              showToast(context, 'Profile copied — share it anywhere');
            }
          },
        ),
      ]),
    ),
  );
}

