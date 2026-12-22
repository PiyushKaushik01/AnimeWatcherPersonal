import 'dart:async';
import 'dart:math';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';
import '../services/profile_store.dart';
import '../services/watch_party_service.dart';
import '../state/fullscreen_state.dart';
import '../theme/app_theme.dart';
import '../widgets/party_ui.dart';
import 'player_page.dart';

const _reactions = ['❤️', '😂', '😮', '😢', '🔥', '👏'];

/// A watch party room. The room always uses the regular player layout (top
/// bar, anime details and chat beside it). Until the host starts the stream,
/// the player's stage shows a softly blurred cover with a minimal waiting
/// state; once live, the same stage becomes the shared stream.
class PartyRoomPage extends StatefulWidget {
  const PartyRoomPage({required this.code, super.key});

  final String code;

  @override
  State<PartyRoomPage> createState() => _PartyRoomPageState();
}

class _PartyRoomPageState extends State<PartyRoomPage> {
  bool _busy = true;
  bool _actionBusy = false;
  bool _hostPanelOpen = false;
  String? _error;
  Timer? _ticker;
  int _lastReactionId = 0;
  final List<_FloatEmoji> _floats = [];

  String get _code => WatchPartyService.cleanRoomCode(widget.code);

  @override
  void initState() {
    super.initState();
    watchPartyService.addListener(_onPartyChanged);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final info = watchPartyService.info;
      if (info != null && info.isScheduled) setState(() {});
    });
    unawaited(_ensure());
  }

  @override
  void dispose() {
    watchPartyService.removeListener(_onPartyChanged);
    _ticker?.cancel();
    super.dispose();
  }

  void _onPartyChanged() {
    if (!mounted) return;
    final party = watchPartyService;
    if (party.room == _code ||
        party.endedRoom == _code ||
        party.removedRoom == _code) {
      _syncReactions();
      setState(() {});
    }
  }

  void _syncReactions() {
    final reactions = watchPartyService.reactions;
    var changed = false;
    for (final reaction in reactions) {
      if (reaction.id <= _lastReactionId) continue;
      _lastReactionId = reaction.id;
      _floats.add(
        _FloatEmoji(
          id: reaction.id,
          emoji: reaction.emoji,
          dx: ((reaction.id * 37) % 120 - 60) / 100,
        ),
      );
      changed = true;
    }
    if (changed && _floats.length > 24) {
      _floats.removeRange(0, _floats.length - 24);
    }
  }

  void _removeFloat(int id) {
    if (!mounted) return;
    setState(() => _floats.removeWhere((float) => float.id == id));
  }

  Future<void> _ensure() async {
    final party = watchPartyService;
    if (party.joined && party.room == _code) {
      _lastReactionId = party.reactions.isEmpty
          ? 0
          : party.reactions.map((reaction) => reaction.id).reduce(max);
      if (mounted) {
        setState(() {
          _busy = false;
          _error = null;
        });
      }
      return;
    }
    final profile = ProfileStore.instance.active;
    if (profile == null) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error =
            'A watch party needs a profile. Create or pick one in Settings, '
            'then join the room again.';
      });
      return;
    }
    if (mounted) {
      setState(() {
        _busy = true;
        _error = null;
      });
    }
    final avatarBytes = await ProfileStore.instance.avatarBytes(profile);
    if (!mounted) return;
    final error = await party.join(
      room: _code,
      profile: profile,
      avatarBytes: avatarBytes,
    );
    if (!mounted) return;
    if (error == null) {
      _lastReactionId = party.reactions.isEmpty
          ? 0
          : party.reactions.map((reaction) => reaction.id).reduce(max);
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _run(Future<String?> Function() action) async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    final error = await action();
    if (!mounted) return;
    setState(() => _actionBusy = false);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), duration: const Duration(seconds: 3)),
      );
    }
  }

  /// Host action: confirm, then end the room for everyone. The service marks
  /// the room ended locally, so this page switches to its ended screen.
  Future<void> _endRoom() async {
    final party = watchPartyService;
    final info = party.info;
    if (info == null) return;
    final confirmed = await _confirmEndRoom(context, info.name);
    if (!mounted || !confirmed) return;
    await _run(party.endRoom);
  }

  /// Host action: start the shared stream, then tuck the panel away so the
  /// player is unobstructed.
  Future<void> _startStream() async {
    await _run(watchPartyService.goLive);
    if (!mounted) return;
    if (watchPartyService.info?.hasStarted == true) {
      setState(() => _hostPanelOpen = false);
    }
  }

  Future<void> _react(String emoji) async {
    final error = await watchPartyService.sendReaction(emoji);
    if (!mounted || error == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(error), duration: const Duration(seconds: 3)),
    );
  }

  void _backToLobby() => context.go('/party');

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final party = watchPartyService;
    final info = party.info;

    if (_busy) {
      return _CenteredState(
        child: _StateCard(
          palette: p,
          icon: const SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(strokeWidth: 2.2),
          ),
          title: 'Joining room ${partyCode(_code)}…',
          body: 'Checking the room and your profile.',
          actions: [
            OutlinedButton(
              onPressed: _backToLobby,
              child: const Text('Back to watch party'),
            ),
          ],
        ),
      );
    }

    if (_error != null && !party.joined) {
      final profile = ProfileStore.instance.active;
      return _CenteredState(
        child: _StateCard(
          palette: p,
          icon: Icon(Icons.link_off_rounded, size: 26, color: p.textMuted),
          title: 'Could not join this room',
          body: _error!,
          actions: [
            if (profile == null)
              FilledButton(
                onPressed: () => context.go('/settings'),
                child: const Text('Open Settings'),
              ),
            OutlinedButton(onPressed: _ensure, child: const Text('Try again')),
            FilledButton(
              onPressed: _backToLobby,
              child: const Text('Watch party'),
            ),
          ],
        ),
      );
    }

    if (party.removed && party.removedRoom == _code) {
      return _CenteredState(
        child: _StateCard(
          palette: p,
          icon: Icon(Icons.person_remove_outlined, size: 26, color: p.danger),
          title: 'You were removed from this room',
          body:
              'The host removed you from room ${partyCode(_code)}. Ask them '
              'for a fresh invite, or join another party.',
          actions: [
            FilledButton(
              onPressed: _backToLobby,
              child: const Text('Back to watch party'),
            ),
          ],
        ),
      );
    }

    if ((party.ended && party.endedRoom == _code) ||
        (info != null && info.isEnded)) {
      final endedInfo = info;
      final missing = endedInfo == null;
      return _CenteredState(
        child: _StateCard(
          palette: p,
          icon: Icon(Icons.group_off_rounded, size: 26, color: p.textMuted),
          title: missing
              ? 'This room is no longer available'
              : 'This watch party has ended',
          body: missing
              ? 'Room ${partyCode(_code)} was removed. Ask the host for a '
                    'fresh room or start your own.'
              : 'The host ended "${endedInfo.name}". Its chat and reactions '
                    'were deleted, and the room stays in Ended for 7 days.',
          extra: endedInfo == null
              ? null
              : _EndedSummary(palette: p, room: endedInfo),
          actions: [
            FilledButton.icon(
              onPressed: _backToLobby,
              icon: const Icon(Icons.arrow_back_rounded, size: 17),
              label: const Text('Back to watch party'),
            ),
          ],
        ),
      );
    }

    if (!party.joined || info == null || party.room != _code) {
      return _CenteredState(
        child: _StateCard(
          palette: p,
          icon: Icon(Icons.link_off_rounded, size: 26, color: p.textMuted),
          title: 'This room is not open on this profile',
          body:
              'Room ${partyCode(_code)} may have expired, or you left it on '
              'another profile. Join again with its code.',
          actions: [
            OutlinedButton(onPressed: _ensure, child: const Text('Try again')),
            FilledButton(
              onPressed: _backToLobby,
              child: const Text('Watch party'),
            ),
          ],
        ),
      );
    }

    final isHost = party.isHost;
    final reactions = _ReactionBar(onReact: _react);

    // The room always reuses the regular player page: chat sits beside it,
    // reactions above the composer, and host controls float on top. Before
    // the host goes live, the player swaps only its stage for the waiting
    // view, so the page around it stays identical between both states.
    // On phones and tablets the player stacks details and chat vertically and
    // the host controls open as a keyboard-safe bottom sheet.
    final room = Stack(
      children: [
        Positioned.fill(
          child: PlayerPage(
            key: ValueKey('party-${info.code}'),
            mediaId: '${info.animeId}',
            startEpisode: info.episode,
            partyCode: info.code,
            partyRoom: info,
            partyReactions: reactions,
            partyOverlay: _floatsOverlay(),
            onHostControls: isHost ? _openHostControlsSheet : null,
            onStartStream: isHost ? () => unawaited(_startStream()) : null,
          ),
        ),
        if (isHost) _hostOverlay(p),
      ],
    );
    if (!MobileUi.enabled) return room;
    return Scaffold(backgroundColor: p.background, body: room);
  }

  /// Host settings as a bottom sheet on touch devices.
  Future<void> _openHostControlsSheet() async {
    final info = watchPartyService.info;
    if (info == null) return;
    setState(() => _hostPanelOpen = true);
    await showMobileSheet<void>(
      context,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final live = watchPartyService.info ?? info;
            Future<void> runSheet(Future<String?> Function() action) async {
              await _run(action);
              if (mounted && sheetContext.mounted) setSheetState(() {});
            }

            return MobileSheetShell(
              maxHeightFactor: 0.88,
              child: _HostControlsPanel(
                palette: sheetContext.animePalette,
                room: live,
                busy: _actionBusy,
                embedded: true,
                onClose: () => Navigator.of(sheetContext).pop(),
                onGoLive: () async {
                  await _startStream();
                  if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                },
                onEpisode: (episode) =>
                    runSheet(() => watchPartyService.setEpisode(episode)),
                onVisibility: (publicRoom) => runSheet(
                  () => watchPartyService.setVisibility(publicRoom: publicRoom),
                ),
                onEnd: () async {
                  Navigator.of(sheetContext).pop();
                  await _endRoom();
                },
              ),
            );
          },
        );
      },
    );
    if (mounted) setState(() => _hostPanelOpen = false);
  }

  /// Floating host controls on every platform: one button in the bottom-right
  /// corner that opens a small panel on desktop and a keyboard-safe bottom
  /// sheet on phones/tablets. The player page never embeds host controls in its
  /// header, so nothing overlaps the anime details.
  Widget _hostOverlay(AnimePalette p) {
    final mobile = MobileUi.enabled;
    final insets = MediaQuery.of(context);
    final bottomInset =
        insets.padding.bottom + (mobile ? insets.viewInsets.bottom : 0);
    return Positioned.fill(
      child: ValueListenableBuilder<bool>(
        valueListenable: appFullscreen,
        builder: (context, fullscreen, _) {
          final info = watchPartyService.info;
          if (fullscreen || info == null) return const SizedBox.shrink();
          return Stack(
            children: [
              Positioned(
                right: mobile ? 16 : 364,
                bottom: mobile ? 16 + bottomInset : 20,
                child: _HostFab(
                  palette: p,
                  open: mobile ? false : _hostPanelOpen,
                  onTap: mobile
                      ? _openHostControlsSheet
                      : () => setState(() => _hostPanelOpen = !_hostPanelOpen),
                ),
              ),
              if (_hostPanelOpen && !mobile)
                Positioned(
                  right: 364,
                  bottom: 74,
                  width: 340,
                  child: _HostControlsPanel(
                    palette: p,
                    room: info,
                    busy: _actionBusy,
                    onClose: () => setState(() => _hostPanelOpen = false),
                    onGoLive: _startStream,
                    onEpisode: (episode) =>
                        _run(() => watchPartyService.setEpisode(episode)),
                    onVisibility: (publicRoom) => _run(
                      () => watchPartyService.setVisibility(
                        publicRoom: publicRoom,
                      ),
                    ),
                    onEnd: _endRoom,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _floatsOverlay() => Stack(
    fit: StackFit.expand,
    children: [
      for (final float in _floats)
        Align(
          alignment: Alignment(float.dx, 0.55),
          child: _FloatingEmoji(
            key: ValueKey('float-${float.id}'),
            emoji: float.emoji,
            onDone: () => _removeFloat(float.id),
          ),
        ),
    ],
  );
}

class _FloatEmoji {
  const _FloatEmoji({required this.id, required this.emoji, required this.dx});

  final int id;
  final String emoji;
  final double dx;
}

class _FloatingEmoji extends StatefulWidget {
  const _FloatingEmoji({required this.emoji, required this.onDone, super.key});

  final String emoji;
  final VoidCallback onDone;

  @override
  State<_FloatingEmoji> createState() => _FloatingEmojiState();
}

class _FloatingEmojiState extends State<_FloatingEmoji>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1900),
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onDone();
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = Curves.easeOut.transform(_controller.value);
        final fade = _controller.value > 0.7
            ? 1 - ((_controller.value - 0.7) / 0.3).clamp(0.0, 1.0)
            : 1.0;
        return Opacity(
          opacity: fade,
          child: Transform.translate(
            offset: Offset(sin(t * 4) * 10, -96 * t),
            child: Transform.scale(scale: 0.75 + 0.45 * t, child: child),
          ),
        );
      },
      child: Text(
        widget.emoji,
        style: const TextStyle(
          fontSize: 30,
          shadows: [
            Shadow(blurRadius: 10, color: Color(0xAA000000)),
            Shadow(blurRadius: 3, color: Color(0x99000000)),
          ],
        ),
      ),
    );
  }
}

class _ReactionBar extends StatelessWidget {
  const _ReactionBar({required this.onReact});

  final ValueChanged<String> onReact;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final touch = MobileUi.enabled;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: p.text.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final emoji in _reactions)
            Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onReact(emoji),
                child: SizedBox(
                  width: touch ? 41 : 36,
                  height: touch ? 40 : 30,
                  child: Center(
                    child: Text(
                      emoji,
                      style: TextStyle(fontSize: touch ? 19 : 17.5),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Floating button that opens the host's room controls.
class _HostFab extends StatelessWidget {
  const _HostFab({
    required this.palette,
    required this.open,
    required this.onTap,
  });

  final AnimePalette palette;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Material(
      color: p.accent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 24,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                open ? Icons.close_rounded : Icons.tune_rounded,
                size: 18,
                color: const Color(0xFF0A0A12),
              ),
              const SizedBox(width: 8),
              Text(
                open ? 'Close controls' : 'Host controls',
                style: const TextStyle(
                  color: Color(0xFF0A0A12),
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Every host setting in one small panel: start stream, episode, visibility,
/// invite link and ending the room. Anchors above the host button.
class _HostControlsPanel extends StatelessWidget {
  const _HostControlsPanel({
    required this.palette,
    required this.room,
    required this.busy,
    required this.onClose,
    required this.onGoLive,
    required this.onEpisode,
    required this.onVisibility,
    required this.onEnd,
    this.embedded = false,
  });

  final AnimePalette palette;
  final PartyRoom room;
  final bool busy;
  final VoidCallback onClose;
  final VoidCallback onGoLive;
  final ValueChanged<int> onEpisode;
  final ValueChanged<bool> onVisibility;
  final VoidCallback onEnd;

  /// True when shown inside [MobileSheetShell], which already supplies the
  /// surface, radius and drag handle.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final total = room.episodeTotal;
    final canPrev = room.episode > 1;
    final canNext = total == null || room.episode < total;
    return Container(
      constraints: embedded ? null : const BoxConstraints(maxHeight: 500),
      decoration: embedded
          ? null
          : BoxDecoration(
              color: p.surface1,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: p.border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x80000000),
                  blurRadius: 42,
                  offset: Offset(0, 18),
                ),
              ],
            ),
      child: SingleChildScrollView(
        padding: embedded
            ? const EdgeInsets.fromLTRB(18, 0, 18, 24)
            : const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, size: 17, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Host controls',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _SquareButton(
                  palette: p,
                  icon: Icons.close_rounded,
                  tooltip: 'Close host controls',
                  onTap: onClose,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              room.hasStarted
                  ? 'Guests follow your player. Episode and visibility apply '
                        'to everyone.'
                  : room.isScheduled && room.startAt != null
                  ? 'Scheduled for ${partyStartLabel(room.startAt!)}. Guests '
                        'see the countdown and a blurred stage until you '
                        'start the stream.'
                  : 'Guests see a blurred stage until you start the stream.',
              style: TextStyle(
                color: p.textMuted,
                fontSize: 12.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 14),
            if (!room.hasStarted)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: busy ? null : onGoLive,
                  icon: const Icon(Icons.sensors_rounded, size: 18),
                  label: Text(room.isScheduled ? 'Start now' : 'Start stream'),
                ),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x146EE7A8),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.sensors_rounded,
                      size: 17,
                      color: Color(0xFF6EE7A8),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        'Live now. Guests are watching with you.',
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            const PartyFieldLabel('Episode'),
            const SizedBox(height: 6),
            Row(
              children: [
                _SquareButton(
                  palette: p,
                  icon: Icons.skip_previous_rounded,
                  tooltip: 'Previous episode',
                  onTap: canPrev && !busy
                      ? () => onEpisode(room.episode - 1)
                      : null,
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      total == null
                          ? 'Episode ${room.episode}'
                          : 'Episode ${room.episode} of $total',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                _SquareButton(
                  palette: p,
                  icon: Icons.skip_next_rounded,
                  tooltip: 'Next episode',
                  onTap: canNext && !busy
                      ? () => onEpisode(room.episode + 1)
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 16),
            const PartyFieldLabel('Visibility'),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  room.publicRoom
                      ? Icons.public_rounded
                      : Icons.lock_outline_rounded,
                  size: 17,
                  color: room.publicRoom ? p.accent : p.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    room.publicRoom
                        ? 'Public · listed in Live'
                        : 'Private · invite only',
                    style: TextStyle(
                      color: p.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Switch(
                  value: room.publicRoom,
                  onChanged: busy ? null : onVisibility,
                ),
              ],
            ),
            const SizedBox(height: 14),
            Divider(height: 1, color: p.border),
            const SizedBox(height: 11),
            Text(
              "Ending sends everyone back to Watch party and deletes the "
              "room's chat and reactions. The room stays in Ended for 7 "
              'days.',
              style: TextStyle(color: p.textMuted, fontSize: 12, height: 1.45),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: busy ? null : onEnd,
                icon: const Icon(Icons.power_settings_new_rounded, size: 17),
                label: const Text('End room'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.danger,
                  backgroundColor: p.danger.withValues(alpha: 0.06),
                  side: BorderSide(color: p.danger.withValues(alpha: 0.32)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SquareButton extends StatelessWidget {
  const _SquareButton({
    required this.palette,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  final AnimePalette palette;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: color ?? palette.surface2,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: SizedBox(
            width: 36,
            height: 34,
            child: Icon(
              icon,
              size: 19,
              color: enabled
                  ? palette.text
                  : palette.textMuted.withValues(alpha: 0.45),
            ),
          ),
        ),
      ),
    );
  }
}

class _EndedSummary extends StatelessWidget {
  const _EndedSummary({required this.palette, required this.room});

  final AnimePalette palette;
  final PartyRoom room;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 38,
              height: 52,
              child: room.coverUrl.isEmpty
                  ? ColoredBox(color: p.surface3)
                  : Image.network(
                      room.coverUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => ColoredBox(color: p.surface3),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  room.animeTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Episode ${room.episode}'
                  '${room.episodeTotal != null ? ' of ${room.episodeTotal}' : ''}'
                  ' · Hosted by ${room.hostName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CenteredState extends StatelessWidget {
  const _CenteredState({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(24, 34, 24, 34),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: child,
      ),
    ),
  );
}

class _StateCard extends StatelessWidget {
  const _StateCard({
    required this.palette,
    required this.icon,
    required this.title,
    required this.body,
    this.extra,
    this.actions = const [],
  });

  final AnimePalette palette;
  final Widget icon;
  final String title;
  final String body;
  final Widget? extra;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Container(
      padding: const EdgeInsets.fromLTRB(28, 27, 28, 27),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: p.text,
              fontSize: 19,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: p.textSecondary,
              fontSize: 13,
              height: 1.55,
            ),
          ),
          if (extra != null) ...[const SizedBox(height: 16), extra!],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 22),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}

Future<bool> _confirmEndRoom(BuildContext context, String name) async {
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
                'End this room for everyone?',
                style: TextStyle(
                  color: p.text,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Everyone in "$name" will be sent back to Watch party, the '
                'room moves to Ended, and its chat and reactions are deleted '
                'right away. This cannot be undone.',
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
                        child: const Text('End room'),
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
        title: const Text('End this room for everyone?'),
        content: Text(
          'Everyone in "$name" will be sent back to Watch party, the room '
          'moves to Ended, and its chat and reactions are deleted right away. '
          'This cannot be undone.',
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: p.danger),
            child: const Text('End room'),
          ),
        ],
      );
    },
  );
  return result == true;
}
