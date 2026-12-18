import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../services/profile_store.dart';
import '../services/watch_party_service.dart';
import '../state/fullscreen_state.dart';
import '../theme/app_theme.dart';
import '../widgets/party_chat_panel.dart';
import '../widgets/party_ui.dart';
import 'player_page.dart';

const _reactions = ['❤️', '😂', '😮', '😢', '🔥', '👏'];

/// A watch party room. Until the host starts the stream everyone sees a
/// blurred pre-show stage with the room's details, host controls and chat.
/// Once started the room reuses the regular player layout (stage, controls,
/// episodes drawer and theatre mode), with chat beside it.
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
    final viewers = max(party.onlineCount, 1);
    final reactions = _ReactionBar(onReact: _react);

    if (!info.hasStarted) {
      // Pre-show: the same top bar, blurred 16:9 stage, anime details, and
      // chat beside with the reactions hovering over its message box.
      return Stack(
        children: [
          Positioned.fill(
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 22, 24, 48),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 2400),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _BackButton(palette: p, onTap: _backToLobby),
                            const SizedBox(height: 14),
                            _WaitingStage(
                              palette: p,
                              room: info,
                              isHost: isHost,
                              now: DateTime.now(),
                              floats: _floats,
                              onFloatDone: _removeFloat,
                            ),
                            const SizedBox(height: 20),
                            _DetailsCard(
                              palette: p,
                              room: info,
                              viewers: viewers,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 340,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 22, 24, 24),
                    child: PartyChatPanel(reactions: reactions),
                  ),
                ),
              ],
            ),
          ),
          if (isHost) _hostOverlay(p),
        ],
      );
    }

    // The stream is live: the regular player design, chat beside it, the
    // reaction bar inside the anime details, and host controls floating.
    return Stack(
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
          ),
        ),
        if (isHost) _hostOverlay(p),
      ],
    );
  }

  /// Floating host controls: one button that opens a small panel with every
  /// host setting (start stream, episode, visibility, invite, end room).
  Widget _hostOverlay(AnimePalette p) => Positioned.fill(
    child: ValueListenableBuilder<bool>(
      valueListenable: appFullscreen,
      builder: (context, fullscreen, _) {
        final info = watchPartyService.info;
        if (fullscreen || info == null) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned(
              right: 364,
              bottom: 20,
              child: _HostFab(
                palette: p,
                open: _hostPanelOpen,
                onTap: () => setState(() => _hostPanelOpen = !_hostPanelOpen),
              ),
            ),
            if (_hostPanelOpen)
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
                    () =>
                        watchPartyService.setVisibility(publicRoom: publicRoom),
                  ),
                  onCopyInvite: () => copyPartyInvite(context, info.code),
                  onEnd: _endRoom,
                ),
              ),
          ],
        );
      },
    ),
  );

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

class _BackButton extends StatelessWidget {
  const _BackButton({required this.palette, required this.onTap});

  final AnimePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(9),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 12, 0),
        child: SizedBox(
          height: 36,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chevron_left_rounded,
                size: 19,
                color: palette.textSecondary,
              ),
              const SizedBox(width: 4),
              Text(
                'Back',
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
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
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final emoji in _reactions)
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              onTap: () => onReact(emoji),
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 40,
                height: 38,
                child: Center(
                  child: Text(emoji, style: const TextStyle(fontSize: 19)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The blurred pre-show stage shown to everyone until the host starts the
/// stream. Live rooms wait for "Start stream"; scheduled rooms show a
/// countdown and a "Start now" bypass.
class _WaitingStage extends StatelessWidget {
  const _WaitingStage({
    required this.palette,
    required this.room,
    required this.isHost,
    required this.now,
    required this.floats,
    required this.onFloatDone,
  });

  final AnimePalette palette;
  final PartyRoom room;
  final bool isHost;
  final DateTime now;
  final List<_FloatEmoji> floats;
  final ValueChanged<int> onFloatDone;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final scheduled = room.isScheduled;
    final start = room.startAt;
    final remaining = scheduled && start != null ? start.difference(now) : null;
    final passed = remaining != null && remaining <= Duration.zero;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ColoredBox(
          color: const Color(0xFF070A10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (room.coverUrl.isNotEmpty)
                ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: 24,
                    sigmaY: 24,
                    tileMode: TileMode.clamp,
                  ),
                  child: Transform.scale(
                    scale: 1.18,
                    child: Image.network(
                      room.coverUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const ColoredBox(color: Color(0xFF070A10)),
                    ),
                  ),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xAA05070C),
                      Color(0x8C05070C),
                      Color(0xE605070C),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    PartyTag(
                      text: scheduled ? 'Scheduled stream' : 'Waiting for host',
                      tone: scheduled ? p.star : p.accent,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      room.animeTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Episode ${room.episode}'
                      '${room.episodeTotal != null ? ' of ${room.episodeTotal}' : ''}'
                      ' · Hosted by ${room.hostName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (start != null && remaining != null && !passed) ...[
                      const SizedBox(height: 18),
                      Text(
                        partyCountdown(remaining),
                        style: TextStyle(
                          color: p.star,
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Starts ${partyStartLabel(start)}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.66),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      scheduled && passed
                          ? 'The host is about to start the stream. It stays '
                                'blurred until they do.'
                          : 'The stream stays blurred until the host starts '
                                'it.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 13.5,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      isHost
                          ? 'Open Host controls to start the stream when '
                                'everyone is ready.'
                          : 'Playback starts when ${room.hostName} starts the '
                                'stream.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.66),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              IgnorePointer(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final float in floats)
                      Align(
                        alignment: Alignment(float.dx, 0.55),
                        child: _FloatingEmoji(
                          key: ValueKey('float-${float.id}'),
                          emoji: float.emoji,
                          onDone: () => onFloatDone(float.id),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({
    required this.palette,
    required this.room,
    required this.viewers,
  });

  final AnimePalette palette;
  final PartyRoom room;
  final int viewers;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final episodeTotal = room.episodeTotal;
    final waiting = room.isLive && !room.hasStarted;
    final startLabel = room.isEnded
        ? 'Ended'
        : room.isScheduled && room.startAt != null
        ? partyStartLabel(room.startAt!)
        : room.hasStarted
        ? 'Live now'
        : 'Waiting for host';
    final statusTag = room.isEnded
        ? 'Ended'
        : room.isScheduled
        ? 'Scheduled'
        : room.hasStarted
        ? 'Live'
        : 'Waiting';
    final statusTone = room.isEnded
        ? p.textMuted
        : room.isScheduled
        ? p.star
        : room.hasStarted
        ? const Color(0xFF6EE7A8)
        : p.accent;
    return PartyGlassCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PartyFieldLabel('Room details'),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 92,
                  height: 130,
                  child: room.coverUrl.isEmpty
                      ? ColoredBox(color: p.surface3)
                      : Image.network(
                          room.coverUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              ColoredBox(color: p.surface3),
                        ),
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      room.animeTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      room.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 12.5),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      children: [
                        PartyTag(
                          text: room.publicRoom ? 'Public' : 'Private',
                          tone: room.publicRoom ? p.accent : p.star,
                        ),
                        PartyTag(text: statusTag, tone: statusTone),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Code ${partyCode(room.code)}',
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 15),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 13),
          Wrap(
            spacing: 24,
            runSpacing: 13,
            children: [
              _DetailFact(
                palette: p,
                label: 'Episode',
                value: episodeTotal == null
                    ? 'Episode ${room.episode}'
                    : 'Episode ${room.episode} of $episodeTotal',
              ),
              _DetailFact(
                palette: p,
                label: 'Visibility',
                value: room.publicRoom
                    ? 'Public · listed in Live'
                    : 'Private · invite only',
              ),
              _DetailFact(palette: p, label: 'Host', value: room.hostName),
              _DetailFact(
                palette: p,
                label: 'Viewers',
                value: '$viewers watching now',
              ),
              _DetailFact(
                palette: p,
                label: room.isScheduled ? 'Scheduled start' : 'Stream status',
                value: startLabel,
              ),
            ],
          ),
          if (waiting) ...[
            const SizedBox(height: 13),
            Text(
              'The stage stays blurred for everyone until the host starts the '
              'stream.',
              style: TextStyle(color: p.textMuted, fontSize: 12.5, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }
}

class _DetailFact extends StatelessWidget {
  const _DetailFact({
    required this.palette,
    required this.label,
    required this.value,
  });

  final AnimePalette palette;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 120),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        PartyFieldLabel(label),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            color: palette.text,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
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
    required this.onCopyInvite,
    required this.onEnd,
  });

  final AnimePalette palette;
  final PartyRoom room;
  final bool busy;
  final VoidCallback onClose;
  final VoidCallback onGoLive;
  final ValueChanged<int> onEpisode;
  final ValueChanged<bool> onVisibility;
  final VoidCallback onCopyInvite;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final total = room.episodeTotal;
    final canPrev = room.episode > 1;
    final canNext = total == null || room.episode < total;
    return Container(
      constraints: const BoxConstraints(maxHeight: 500),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.borderStrong),
        boxShadow: const [
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 42,
            offset: Offset(0, 18),
          ),
        ],
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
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
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.link_rounded, size: 17, color: p.accent),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const PartyFieldLabel('Invite code'),
                        const SizedBox(height: 2),
                        Text(
                          partyCode(room.code),
                          style: TextStyle(
                            color: p.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  _SquareButton(
                    palette: p,
                    color: p.surface3,
                    icon: Icons.copy_rounded,
                    tooltip: 'Copy invite link',
                    onTap: onCopyInvite,
                  ),
                ],
              ),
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
