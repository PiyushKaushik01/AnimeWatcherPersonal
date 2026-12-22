import 'package:material_ui/material_ui.dart';

import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';
import '../services/watch_party_service.dart';
import '../theme/app_theme.dart';

String partyCode(String code) => code.toUpperCase();

String partyCountdown(Duration remaining) {
  if (remaining <= Duration.zero) return 'Starting soon';
  final days = remaining.inDays;
  final hours = remaining.inHours.remainder(24);
  final minutes = remaining.inMinutes.remainder(60);
  final seconds = remaining.inSeconds.remainder(60);
  if (days > 0) {
    return '${days}d ${hours.toString().padLeft(2, '0')}h';
  }
  if (hours > 0) {
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}';
}

String partyClock(DateTime date) =>
    '${date.hour.toString().padLeft(2, '0')}:'
    '${date.minute.toString().padLeft(2, '0')}';

String partyStartLabel(DateTime date) {
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final now = DateTime.now();
  final day = DateTime(date.year, date.month, date.day);
  final today = DateTime(now.year, now.month, now.day);
  final prefix = switch (day.difference(today).inDays) {
    0 => 'Today',
    1 => 'Tomorrow',
    _ => '${weekdays[date.weekday - 1]}, ${date.day} ${months[date.month - 1]}',
  };
  return '$prefix · ${partyClock(date)}';
}

String partyMessageTime(DateTime date) {
  final now = DateTime.now();
  final elapsed = now.difference(date);
  if (elapsed.inSeconds < 45) return 'now';
  if (elapsed.inMinutes < 60) return '${elapsed.inMinutes}m';
  if (elapsed.inHours < 24) return '${elapsed.inHours}h';
  return partyClock(date);
}

/// Warns that the profile already hosts an active room and that creating a new
/// room ends that one first. Returns true when the person chooses to continue.
Future<bool> confirmNewRoomEndsPrevious(
  BuildContext context,
  PartyRoom previous,
) async {
  const title = 'You already have an active room';
  final message =
      'You are hosting "${previous.name}" (${partyCode(previous.code)}). '
      'Creating a new room will end that room for everyone. Its chat and '
      'reactions will be deleted.';
  if (MobileUi.enabled) {
    final result = await showMobileSheet<bool>(
      context,
      builder: (sheetContext) {
        final p = sheetContext.animePalette;
        return MobileSheetShell(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: p.text,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                style: TextStyle(
                  color: p.textSecondary,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetContext, false),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, true),
                        style: FilledButton.styleFrom(
                          backgroundColor: p.danger,
                        ),
                        child: const Text('End & continue'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    return result == true;
  }
  final result = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.66),
    builder: (dialogContext) {
      final p = dialogContext.animePalette;
      return AlertDialog(
        backgroundColor: p.surface1,
        title: const Text(title),
        content: Text(message),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: p.danger),
            child: const Text('End & continue'),
          ),
        ],
      );
    },
  );
  return result == true;
}

class PartyGlassCard extends StatelessWidget {
  const PartyGlassCard({
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color,
    this.radius = 18,
    this.borderColor,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? p.surface1,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? p.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x24000000),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: child,
    );
  }
}

class PartyFieldLabel extends StatelessWidget {
  const PartyFieldLabel(this.text, {this.color, super.key});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Text(
      text,
      style: TextStyle(
        color: color ?? p.textSecondary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class PartySegment<T> {
  const PartySegment({required this.value, required this.label, this.count});

  final T value;
  final String label;
  final int? count;
}

class PartySegmented<T> extends StatelessWidget {
  const PartySegmented({
    required this.value,
    required this.segments,
    required this.onChanged,
    super.key,
  });

  final T value;
  final List<PartySegment<T>> segments;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < segments.length; index++) ...[
          if (index > 0) const SizedBox(width: 3),
          _segment(context, p, segments[index], segments[index].value == value),
        ],
      ],
    );
  }

  Widget _segment(
    BuildContext context,
    AnimePalette p,
    PartySegment<T> segment,
    bool selected,
  ) {
    return Material(
      color: selected ? p.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: () => onChanged(segment.value),
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                segment.label,
                style: TextStyle(
                  color: selected ? p.accent : p.textSecondary,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              if (segment.count != null) ...[
                const SizedBox(width: 5),
                Text(
                  '${segment.count}',
                  style: TextStyle(
                    color: selected
                        ? p.accent.withValues(alpha: 0.8)
                        : p.textMuted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class PartyStatusBadge extends StatefulWidget {
  const PartyStatusBadge({
    required this.room,
    this.now,
    this.compact = false,
    super.key,
  });

  final PartyRoom room;
  final DateTime? now;
  final bool compact;

  @override
  State<PartyStatusBadge> createState() => _PartyStatusBadgeState();
}

class _PartyStatusBadgeState extends State<PartyStatusBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (_isLiveStarted) _pulse.repeat(reverse: true);
  }

  bool get _isLiveStarted => widget.room.isLive && widget.room.hasStarted;

  @override
  void didUpdateWidget(covariant PartyStatusBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isLiveStarted && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!_isLiveStarted && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final room = widget.room;
    final liveStarted = room.isLive && room.hasStarted;
    final (label, tone) = switch (room.status) {
      PartyRoomStatus.live =>
        liveStarted ? ('Live', const Color(0xFF6EE7A8)) : ('Waiting', p.accent),
      PartyRoomStatus.scheduled => ('Scheduled', p.star),
      PartyRoomStatus.ended => ('Ended', p.textMuted),
    };
    final schedule = room.startAt;
    final remaining = schedule?.difference(widget.now ?? DateTime.now());
    final text = room.isScheduled && schedule != null
        ? (remaining != null && remaining > Duration.zero
              ? 'Starts in ${partyCountdown(remaining)}'
              : 'Starting soon')
        : label;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 8 : 10,
        vertical: widget.compact ? 3 : 4.5,
      ),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (liveStarted)
            FadeTransition(
              opacity: Tween<double>(begin: 0.35, end: 1).animate(_pulse),
              child: Container(
                width: 5.5,
                height: 5.5,
                decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
              ),
            )
          else
            Container(
              width: 5.5,
              height: 5.5,
              decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
            ),
          const SizedBox(width: 5.5),
          Text(
            text,
            style: TextStyle(
              color: tone,
              fontSize: widget.compact ? 10.5 : 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }
}

class PartyTag extends StatelessWidget {
  const PartyTag({
    required this.text,
    required this.tone,
    this.compact = false,
    super.key,
  });

  final String text;
  final Color tone;
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: compact ? 8 : 10,
      vertical: compact ? 3 : 4,
    ),
    decoration: BoxDecoration(
      color: tone.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: tone,
        fontSize: compact ? 10.5 : 11,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class PartyAvatar extends StatelessWidget {
  const PartyAvatar({
    required this.name,
    this.url = '',
    this.size = 32,
    this.highlighted = false,
    super.key,
  });

  final String name;
  final String url;
  final double size;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final initial = name.trim().isEmpty
        ? '?'
        : name.trim().characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: p.accentSoft,
        border: Border.all(
          color: highlighted ? p.accent : p.border,
          width: highlighted ? 1.4 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: url.isEmpty
          ? _initial(p, initial)
          : Image.network(
              url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _initial(p, initial),
            ),
    );
  }

  Widget _initial(AnimePalette p, String initial) => Center(
    child: Text(
      initial,
      style: TextStyle(
        color: p.accent,
        fontSize: size * 0.42,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class PartyEmptyState extends StatelessWidget {
  const PartyEmptyState({
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 26, color: p.textMuted),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: p.text,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.5),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 18),
            OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    );
  }
}

class PartyNotice extends StatelessWidget {
  const PartyNotice({
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
    this.danger = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final tone = danger ? p.danger : p.accent;
    return PartyGlassCard(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: tone),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.5),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            FilledButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    );
  }
}
