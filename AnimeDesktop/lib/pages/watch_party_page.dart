import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../models/profile.dart';
import '../services/profile_store.dart';
import '../services/watch_party_service.dart';
import '../theme/app_theme.dart';
import '../widgets/party_create_sheet.dart';
import '../widgets/party_ui.dart';

class WatchPartyPage extends StatefulWidget {
  const WatchPartyPage({super.key});

  @override
  State<WatchPartyPage> createState() => _WatchPartyPageState();
}

class _WatchPartyPageState extends State<WatchPartyPage> {
  static const _tabs = ['Live', 'Ended', 'My rooms'];

  int _tab = 0;
  bool _busy = false;
  String? _actionError;
  PartyLobby? _lobby;
  bool _loading = true;
  bool _loadingLobby = false;
  String? _loadError;
  String _lastEnded = '';
  Timer? _refreshTimer;
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    final party = watchPartyService;
    _lastEnded = party.endedRoom.isNotEmpty
        ? party.endedRoom
        : party.removedRoom;
    party.addListener(_onPartyChanged);
    unawaited(_loadLobby());
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_loadLobby()),
    );
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    watchPartyService.removeListener(_onPartyChanged);
    _refreshTimer?.cancel();
    _tickTimer?.cancel();
    super.dispose();
  }

  void _onPartyChanged() {
    if (!mounted) return;
    final party = watchPartyService;
    final ended = party.endedRoom;
    if (ended.isNotEmpty && ended != _lastEnded) {
      _lastEnded = ended;
      unawaited(_loadLobby());
    }
    final removed = party.removedRoom;
    if (removed.isNotEmpty && removed != _lastEnded) {
      _lastEnded = removed;
      unawaited(_loadLobby());
    }
    setState(() {});
  }

  Future<void> _loadLobby() async {
    final profile = ProfileStore.instance.active;
    if (profile == null || !watchPartyService.configured) {
      if (mounted) {
        setState(() {
          _loading = false;
          _lobby = null;
        });
      }
      return;
    }
    if (_loadingLobby) return;
    _loadingLobby = true;
    try {
      final lobby = await watchPartyService.fetchLobby(profile: profile);
      if (!mounted) return;
      setState(() {
        _lobby = lobby;
        _loading = false;
        _loadError = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = WatchPartyService.friendlyError(error);
      });
    } finally {
      _loadingLobby = false;
    }
  }

  Future<void> _join(String raw) async {
    if (_busy) return;
    final code = WatchPartyService.cleanRoomCode(raw);
    if (code.length < 3) {
      setState(() => _actionError = 'Enter the room code your friend shared.');
      return;
    }
    final profile = ProfileStore.instance.active;
    if (profile == null) {
      setState(
        () => _actionError =
            'Create a profile in Settings before joining a room.',
      );
      return;
    }
    final party = watchPartyService;
    if (party.joined && party.isHost && party.room != code) {
      setState(
        () =>
            _actionError = 'End your current room before joining another one.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
    });
    final avatarBytes = await ProfileStore.instance.avatarBytes(profile);
    if (!mounted) return;
    final error = await watchPartyService.join(
      room: code,
      profile: profile,
      avatarBytes: avatarBytes,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) {
      setState(() => _actionError = error);
      return;
    }
    context.go('/party/room/${watchPartyService.room}');
  }

  Future<void> _create() async {
    if (_busy) return;
    final profile = ProfileStore.instance.active;
    if (profile == null) {
      setState(
        () => _actionError = 'Create a profile in Settings before hosting.',
      );
      return;
    }
    final setup = await showPartyCreateSheet(context);
    if (setup == null || !mounted) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    final avatarBytes = await ProfileStore.instance.avatarBytes(profile);
    if (!mounted) return;
    final error = await watchPartyService.createRoom(
      profile: profile,
      media: setup.media,
      name: setup.name,
      publicRoom: setup.publicRoom,
      episode: setup.episode,
      episodeTotal: setup.episodeTotal,
      startAt: setup.startAt,
      avatarBytes: avatarBytes,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) {
      setState(() => _actionError = error);
      return;
    }
    final code = watchPartyService.room;
    await Clipboard.setData(ClipboardData(text: partyInviteLink(code)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Room created. Invite link copied · code ${partyCode(code)}',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
    unawaited(_loadLobby());
    if (!mounted) return;
    context.go('/party/room/$code');
  }

  Future<void> _showJoinDialog() async {
    final code = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => const _JoinCodeDialog(),
    );
    if (code == null || !mounted) return;
    await _join(code);
  }

  Future<void> _leaveActive() async {
    final party = watchPartyService;
    final info = party.info;
    if (info == null) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    if (party.isHost) {
      final confirmed = await _confirmEnd(context, info.name);
      if (!mounted) return;
      if (!confirmed) {
        setState(() => _busy = false);
        return;
      }
      final error = await party.endRoom();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = error;
      });
    } else {
      await party.leave();
      if (!mounted) return;
      setState(() => _busy = false);
    }
    unawaited(_loadLobby());
  }

  Future<void> _openRoom(PartyRoom room) async {
    if (room.isEnded) return;
    final party = watchPartyService;
    if (party.joined && party.room == room.code) {
      context.go('/party/room/${room.code}');
      return;
    }
    if (party.joined && party.isHost) {
      setState(
        () =>
            _actionError = 'End your current room before joining another one.',
      );
      return;
    }
    await _join(room.code);
  }

  List<PartyRoom> get _shown {
    final lobby = _lobby;
    if (lobby == null) return const [];
    return switch (_tab) {
      0 => lobby.publicLive,
      1 => lobby.publicEnded,
      _ => lobby.mine,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final party = watchPartyService;
    final profile = ProfileStore.instance.active;
    final lobby = _lobby;
    final counts = [
      lobby?.publicLive.length ?? 0,
      lobby?.publicEnded.length ?? 0,
      lobby?.mine.length ?? 0,
    ];
    final shown = _shown;
    final actionError = _actionError;
    // The load-failure card already explains an unreachable setup; don't
    // repeat the same sentence in a banner above it.
    final showActionBanner =
        actionError != null && !(lobby == null && _loadError == actionError);

    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.maxWidth > 1360
            ? (constraints.maxWidth - 1280) / 2
            : 36.0;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, 36, side, 64),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: _header(p, profile: profile, lobby: lobby),
                  ),
                  if (!party.configured)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 22),
                        child: PartyNotice(
                          icon: Icons.cloud_off_outlined,
                          title: 'Watch party is unavailable',
                          body:
                              'This build could not reach its backend. Check '
                              'your internet connection, then reopen this page.',
                          actionLabel: 'Back home',
                          onAction: () => context.go('/'),
                        ),
                      ),
                    )
                  else if (profile == null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 22),
                        child: PartyNotice(
                          icon: Icons.person_outline_rounded,
                          title: 'Create a profile first',
                          body:
                              'A room shows your profile name and picture. '
                              'Create or pick a profile in Settings, then come '
                              'back to join a party.',
                          actionLabel: 'Open Settings',
                          onAction: () => context.go('/settings'),
                        ),
                      ),
                    )
                  else ...[
                    if (party.joined && party.info != null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 20),
                          child: _ResumeCard(
                            palette: p,
                            room: party.info!,
                            isHost: party.isHost,
                            viewers:
                                lobby?.viewersOf(party.room) ??
                                max(party.onlineCount, 1),
                            busy: _busy,
                            onEnter: () =>
                                context.go('/party/room/${party.room}'),
                            onLeave: _leaveActive,
                          ),
                        ),
                      ),
                    if ((_lastEnded.isNotEmpty ||
                            party.removedRoom.isNotEmpty) &&
                        !party.joined)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: _InfoBanner(
                            palette: p,
                            text: party.removedRoom.isNotEmpty
                                ? 'You were removed from room '
                                      '${partyCode(party.removedRoom)}.'
                                : 'Room ${partyCode(_lastEnded)} has ended.',
                          ),
                        ),
                      ),
                    if (showActionBanner)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: _ErrorBanner(
                            palette: p,
                            text: actionError,
                            onDismiss: () =>
                                setState(() => _actionError = null),
                          ),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: _tabsRow(p, counts),
                      ),
                    ),
                    if (_loadError != null && lobby == null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: PartyNotice(
                            icon: Icons.cloud_off_outlined,
                            title: 'Could not load watch parties',
                            body: _loadError!,
                            danger: true,
                            actionLabel: 'Try again',
                            onAction: () => unawaited(_loadLobby()),
                          ),
                        ),
                      )
                    else if (_loading && lobby == null)
                      _skeletonGrid(p)
                    else if (_loadError != null && lobby != null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: _ErrorBanner(
                            palette: p,
                            text: _loadError!,
                            onRetry: () => unawaited(_loadLobby()),
                          ),
                        ),
                      )
                    else if (shown.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: _emptyState(p),
                        ),
                      )
                    else ...[
                      const SliverToBoxAdapter(child: SizedBox(height: 14)),
                      _roomGrid(p, lobby!, shown),
                    ],
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _header(
    AnimePalette p, {
    required AppProfile? profile,
    required PartyLobby? lobby,
  }) {
    final party = watchPartyService;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canAct = profile != null && party.configured;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Watch party',
                    style: TextStyle(
                      color: isDark ? const Color(0xFFFAFAFA) : p.text,
                      fontSize: 34,
                      height: 1.05,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Watch the same anime together: the host controls '
                    'playback, everyone follows and chats.',
                    style: TextStyle(
                      color: p.textSecondary,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            OutlinedButton.icon(
              onPressed: canAct && !_busy ? _showJoinDialog : null,
              icon: const Icon(Icons.tag_rounded, size: 17),
              label: const Text('Join with code'),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: canAct && !_busy ? _create : null,
              icon: _busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_rounded, size: 18),
              label: const Text('Create room'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tabsRow(AnimePalette p, List<int> counts) {
    return Wrap(
      spacing: 12,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        PartySegmented<int>(
          value: _tab,
          onChanged: (value) => setState(() => _tab = value),
          segments: [
            for (var index = 0; index < _tabs.length; index++)
              PartySegment(
                value: index,
                label: _tabs[index],
                count: counts[index],
              ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: _loadError == null ? const Color(0xFF6EE7A8) : p.danger,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              _loadError == null ? 'Live updates on' : 'Refresh paused',
              style: TextStyle(color: p.textMuted, fontSize: 11.5),
            ),
            const SizedBox(width: 4),
            IconButton(
              onPressed: _loadingLobby ? null : () => unawaited(_loadLobby()),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              tooltip: 'Refresh rooms',
              style: IconButton.styleFrom(
                foregroundColor: p.textMuted,
                minimumSize: const Size(28, 28),
                padding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _emptyState(AnimePalette p) {
    switch (_tab) {
      case 0:
        return PartyEmptyState(
          icon: Icons.live_tv_outlined,
          title: 'No public rooms are live right now',
          body:
              'Create a room and choose Public to list it here, or join a '
              'private room with its code.',
          actionLabel: 'Create room',
          onAction: _create,
        );
      case 1:
        return const PartyEmptyState(
          icon: Icons.event_busy_outlined,
          title: 'No ended public rooms',
          body:
              'When a public host ends a room it stays here for 7 days, then '
              'it is cleaned up automatically.',
        );
      default:
        return PartyEmptyState(
          icon: Icons.bookmark_border_rounded,
          title: 'You have not joined a room yet',
          body:
              'Rooms you host or join show up here, including ones that have '
              'ended.',
          actionLabel: 'Join with code',
          onAction: _showJoinDialog,
        );
    }
  }

  Widget _skeletonGrid(AnimePalette p) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final layout = _gridLayout(constraints.crossAxisExtent);
      return SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: layout.columns,
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
          mainAxisExtent: layout.extent,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => _SkeletonCard(palette: p),
          childCount: layout.columns * 2,
        ),
      );
    },
  );

  Widget _roomGrid(AnimePalette p, PartyLobby lobby, List<PartyRoom> rooms) =>
      SliverLayoutBuilder(
        builder: (context, constraints) {
          final layout = _gridLayout(constraints.crossAxisExtent);
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: layout.columns,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              mainAxisExtent: layout.extent,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final room = rooms[index];
              return _RoomCard(
                palette: p,
                room: room,
                viewers: lobby.viewersOf(room.code),
                now: DateTime.now(),
                busy: _busy,
                onTap: room.isEnded ? null : () => _openRoom(room),
              );
            }, childCount: rooms.length),
          );
        },
      );

  _GridLayout _gridLayout(double width) {
    final columns = width >= 1120
        ? 4
        : width >= 820
        ? 3
        : width >= 540
        ? 2
        : 1;
    const spacing = 14.0;
    final cardWidth = (width - spacing * (columns - 1)) / columns;
    final coverHeight = cardWidth * 9 / 16;
    return _GridLayout(columns, coverHeight + 118);
  }
}

class _GridLayout {
  const _GridLayout(this.columns, this.extent);

  final int columns;
  final double extent;
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({
    required this.palette,
    required this.room,
    required this.viewers,
    required this.now,
    required this.busy,
    required this.onTap,
  });

  final AnimePalette palette;
  final PartyRoom room;
  final int viewers;
  final DateTime now;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Material(
      color: p.surface1,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (room.coverUrl.isEmpty)
                      ColoredBox(color: p.surface3)
                    else
                      Image.network(
                        room.coverUrl,
                        fit: BoxFit.cover,
                        opacity: room.isEnded
                            ? const AlwaysStoppedAnimation(0.55)
                            : null,
                        errorBuilder: (_, _, _) =>
                            ColoredBox(color: p.surface3),
                      ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x66000000),
                            Color(0x00000000),
                            Color(0x55000000),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 10,
                      top: 10,
                      child: PartyStatusBadge(
                        room: room,
                        now: now,
                        compact: true,
                      ),
                    ),
                    if (!room.publicRoom)
                      Positioned(
                        right: 10,
                        top: 10,
                        child: PartyTag(
                          text: 'Private',
                          tone: p.star,
                          compact: true,
                        ),
                      ),
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 8,
                      child: Row(
                        children: [
                          Icon(
                            Icons.visibility_outlined,
                            size: 13,
                            color: Colors.white.withValues(alpha: 0.86),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '$viewers ${room.isEnded ? 'joined' : 'watching'}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.9),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const Spacer(),
                          if (room.isScheduled && room.startAt != null)
                            Text(
                              partyStartLabel(room.startAt!),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.86),
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 118,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(13, 11, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              room.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: room.isEnded ? p.textSecondary : p.text,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            room.isEnded
                                ? Icons.lock_clock_outlined
                                : Icons.arrow_forward_rounded,
                            size: 16,
                            color: room.isEnded ? p.textMuted : p.accent,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${room.animeTitle} · Episode ${room.episode}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                      if (room.episodeTotal != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Episode ${room.episode} of ${room.episodeTotal}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.textMuted, fontSize: 11),
                        ),
                      ],
                      const Spacer(),
                      Row(
                        children: [
                          PartyAvatar(name: room.hostName, size: 18),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              room.isEnded
                                  ? 'Hosted by ${room.hostName}'
                                  : 'Host · ${room.hostName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (room.isScheduled && room.startAt != null)
                            Icon(
                              Icons.schedule_rounded,
                              size: 14,
                              color: p.star,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({required this.palette});

  final AnimePalette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: p.surface3,
        borderRadius: BorderRadius.circular(4),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: p.surface2,
              child: Center(
                child: Icon(Icons.movie_outlined, size: 26, color: p.surface3),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 13, 13, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                bar(150, 11),
                const SizedBox(height: 9),
                bar(110, 9),
                const SizedBox(height: 16),
                bar(90, 8),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard({
    required this.palette,
    required this.room,
    required this.isHost,
    required this.viewers,
    required this.busy,
    required this.onEnter,
    required this.onLeave,
  });

  final AnimePalette palette;
  final PartyRoom room;
  final bool isHost;
  final int viewers;
  final bool busy;
  final VoidCallback onEnter;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return PartyGlassCard(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: SizedBox(
              width: 46,
              height: 62,
              child: room.coverUrl.isEmpty
                  ? ColoredBox(color: p.surface3)
                  : Image.network(
                      room.coverUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => ColoredBox(color: p.surface3),
                    ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        room.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PartyStatusBadge(room: room, compact: true),
                    if (isHost) ...[
                      const SizedBox(width: 6),
                      PartyTag(text: 'Host', tone: p.accent, compact: true),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${room.animeTitle} · Episode ${room.episode} · '
                  '$viewers watching',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textSecondary, fontSize: 12),
                ),
                const SizedBox(height: 2),
                Text(
                  'Code ${partyCode(room.code)} · still joined',
                  style: TextStyle(color: p.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: busy ? null : onEnter,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('Enter room'),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: busy ? null : onLeave,
            child: Text(isHost ? 'End room' : 'Leave'),
          ),
        ],
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.palette, required this.text});

  final AnimePalette palette;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
    decoration: BoxDecoration(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: palette.border),
    ),
    child: Row(
      children: [
        Icon(Icons.info_outline_rounded, size: 17, color: palette.textMuted),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: palette.textSecondary, fontSize: 12.5),
          ),
        ),
      ],
    ),
  );
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.palette,
    required this.text,
    this.onDismiss,
    this.onRetry,
  });

  final AnimePalette palette;
  final String text;
  final VoidCallback? onDismiss;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.danger.withValues(alpha: 0.24)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 17, color: p.danger),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: p.danger, fontSize: 12.5, height: 1.4),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: p.danger,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Try again'),
            ),
          if (onDismiss != null)
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close_rounded, size: 15),
              tooltip: 'Dismiss',
              style: IconButton.styleFrom(
                foregroundColor: p.danger,
                minimumSize: const Size(28, 28),
                padding: EdgeInsets.zero,
              ),
            ),
        ],
      ),
    );
  }
}

class _JoinCodeDialog extends StatefulWidget {
  const _JoinCodeDialog();

  @override
  State<_JoinCodeDialog> createState() => _JoinCodeDialogState();
}

class _JoinCodeDialogState extends State<_JoinCodeDialog> {
  final _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final clean = WatchPartyService.cleanRoomCode(_code.text);
    if (clean.length < 3) {
      setState(() => _error = 'Enter a room code or paste an invite link.');
      return;
    }
    Navigator.pop(context, clean);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.fromLTRB(26, 22, 26, 22),
          decoration: BoxDecoration(
            color: p.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x99000000),
                blurRadius: 42,
                offset: Offset(0, 18),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Join with a code',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    tooltip: 'Close',
                    style: IconButton.styleFrom(
                      foregroundColor: p.textMuted,
                      backgroundColor: p.surface2,
                      minimumSize: const Size(32, 32),
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Type the code your friend shared, or paste the whole '
                'animewatcher:// invite link.',
                style: TextStyle(
                  color: p.textSecondary,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _code,
                autofocus: true,
                maxLength: 120,
                textInputAction: TextInputAction.go,
                decoration: const InputDecoration(
                  hintText: 'k3m9xp or animewatcher://party/K3M9XP',
                  counterText: '',
                  prefixIcon: Icon(Icons.tag_rounded, size: 18),
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: p.danger, fontSize: 12)),
              ],
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _submit,
                    icon: const Icon(Icons.login_rounded, size: 17),
                    label: const Text('Join room'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool> _confirmEnd(BuildContext context, String roomName) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.66),
    builder: (dialogContext) {
      final p = dialogContext.animePalette;
      return AlertDialog(
        backgroundColor: p.surface1,
        title: const Text('End this room?'),
        content: Text(
          'Everyone in "$roomName" will be sent back to Watch party, the room '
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
