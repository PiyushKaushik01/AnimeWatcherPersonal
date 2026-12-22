import 'dart:async';
import 'dart:math';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/profile_store.dart';
import '../../services/watch_party_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/party_create_sheet.dart';
import '../../widgets/party_ui.dart';
import '../widgets/mobile_common.dart';
import '../widgets/mobile_sheet.dart';

/// Mobile Watch party lobby: Live / Ended / My rooms with real Supabase
/// lobby data, room creation, join-by-code and resume for an active room.
class MobileWatchPartyPage extends StatefulWidget {
  const MobileWatchPartyPage({super.key});

  @override
  State<MobileWatchPartyPage> createState() => _MobileWatchPartyPageState();
}

class _MobileWatchPartyPageState extends State<MobileWatchPartyPage> {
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
    PartyRoom? previousRoom;
    try {
      previousRoom = await watchPartyService.fetchActiveHostedRoom(
        profile: profile,
      );
    } on Object {
      if (mounted) {
        setState(
          () => _actionError =
              'Could not verify your active room. Try again before creating another.',
        );
      }
      return;
    }
    if (!mounted) return;
    if (previousRoom != null) {
      final proceed = await confirmNewRoomEndsPrevious(context, previousRoom);
      if (!proceed || !mounted) return;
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Watch party room created.'),
        duration: const Duration(seconds: 3),
      ),
    );
    unawaited(_loadLobby());
    if (!mounted) return;
    context.go('/party/room/$code');
  }

  Future<void> _showJoinSheet() async {
    final code = await showMobileSheet<String>(
      context,
      builder: (_) => const _MobileJoinCodeSheet(),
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
    final showActionBanner =
        actionError != null && !(lobby == null && _loadError == actionError);
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final canAct = profile != null && party.configured;

    return Scaffold(
      backgroundColor: p.background,
      body: RefreshIndicator(
        color: p.accent,
        backgroundColor: p.surface1,
        onRefresh: _loadLobby,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: MobilePageTitle(
                title: 'Watch party',
                subtitle:
                    'Watch the same anime together. The host controls '
                    'playback, everyone follows and chats.',
                trailing: MobileCircleButton(
                  icon: Icons.refresh_rounded,
                  tooltip: 'Refresh rooms',
                  onTap: _loadingLobby ? () {} : () => unawaited(_loadLobby()),
                ),
              ),
            ),
            if (!party.configured)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                sliver: SliverToBoxAdapter(
                  child: PartyNotice(
                    icon: Icons.cloud_off_outlined,
                    title: 'Watch party is unavailable',
                    body:
                        'This build could not reach its backend. Check your '
                        'internet connection, then reopen this page.',
                    actionLabel: 'Back home',
                    onAction: () => context.go('/'),
                  ),
                ),
              )
            else if (profile == null)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                sliver: SliverToBoxAdapter(
                  child: PartyNotice(
                    icon: Icons.person_outline_rounded,
                    title: 'Create a profile first',
                    body:
                        'A room shows your profile name and picture. Create '
                        'or pick a profile in Settings, then come back to '
                        'join a party.',
                    actionLabel: 'Open Settings',
                    onAction: () => context.go('/settings'),
                  ),
                ),
              )
            else ...[
              if (party.joined && party.info != null)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 16),
                  sliver: SliverToBoxAdapter(
                    child: _MobileResumeCard(
                      room: party.info!,
                      isHost: party.isHost,
                      busy: _busy,
                      onEnter: () => context.go('/party/room/${party.room}'),
                      onLeave: _leaveActive,
                    ),
                  ),
                ),
              if ((_lastEnded.isNotEmpty || party.removedRoom.isNotEmpty) &&
                  !party.joined)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
                  sliver: SliverToBoxAdapter(
                    child: _MobileInfoBanner(
                      text: party.removedRoom.isNotEmpty
                          ? 'You were removed from room '
                                '${partyCode(party.removedRoom)}.'
                          : 'Room ${partyCode(_lastEnded)} has ended.',
                    ),
                  ),
                ),
              if (showActionBanner)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
                  sliver: SliverToBoxAdapter(
                    child: _MobileErrorBanner(
                      text: actionError,
                      onDismiss: () => setState(() => _actionError = null),
                    ),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 50,
                              child: OutlinedButton.icon(
                                onPressed: canAct && !_busy
                                    ? _showJoinSheet
                                    : null,
                                icon: const Icon(Icons.tag_rounded, size: 17),
                                label: const Text('Join with code'),
                                style: OutlinedButton.styleFrom(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SizedBox(
                              height: 50,
                              child: FilledButton.icon(
                                onPressed: canAct && !_busy ? _create : null,
                                icon: _busy
                                    ? const SizedBox(
                                        width: 15,
                                        height: 15,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.add_rounded, size: 19),
                                label: const Text('Create room'),
                                style: FilledButton.styleFrom(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var index = 0; index < _tabs.length; index++)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: _PartyTabPill(
                                  label: _tabs[index],
                                  count: counts[index],
                                  selected: index == _tab,
                                  onTap: () => setState(() => _tab = index),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: _loadError == null
                                  ? const Color(0xFF6EE7A8)
                                  : p.danger,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            _loadError == null
                                ? 'Live updates on · refreshes every 5s'
                                : 'Refresh paused',
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 14)),
              if (lobby == null && _loadError != null)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  sliver: SliverToBoxAdapter(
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
              else if (lobby == null && _loading)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  sliver: SliverLayoutBuilder(
                    builder: (context, constraints) =>
                        _skeletonSliver(p, constraints.crossAxisExtent),
                  ),
                )
              else ...[
                if (lobby != null && _loadError != null)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
                    sliver: SliverToBoxAdapter(
                      child: _MobileErrorBanner(
                        text: _loadError!,
                        onRetry: () => unawaited(_loadLobby()),
                      ),
                    ),
                  ),
                if (shown.isEmpty)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    sliver: SliverToBoxAdapter(child: _emptyState()),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    sliver: SliverLayoutBuilder(
                      builder: (context, constraints) {
                        final cross = constraints.crossAxisExtent;
                        final columns = cross >= 1040
                            ? 3
                            : cross >= 600
                            ? 2
                            : 1;
                        const spacing = 14.0;
                        final cardWidth =
                            (cross - spacing * (columns - 1)) / columns;
                        return SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                crossAxisSpacing: spacing,
                                mainAxisSpacing: spacing,
                                mainAxisExtent: cardWidth * 9 / 16 + 122,
                              ),
                          delegate: SliverChildBuilderDelegate((context, i) {
                            final room = shown[i];
                            return _MobileRoomCard(
                              room: room,
                              viewers: lobby!.viewersOf(room.code),
                              now: DateTime.now(),
                              busy: _busy,
                              onTap: room.isEnded
                                  ? null
                                  : () => _openRoom(room),
                            );
                          }, childCount: shown.length),
                        );
                      },
                    ),
                  ),
              ],
            ],
            SliverToBoxAdapter(
              child: SizedBox(height: mobileBottomInset(context)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState() {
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
          onAction: _showJoinSheet,
        );
    }
  }

  Widget _skeletonSliver(AnimePalette p, double cross) {
    final columns = cross >= 1040
        ? 3
        : cross >= 600
        ? 2
        : 1;
    const spacing = 14.0;
    final cardWidth = (cross - spacing * (columns - 1)) / columns;
    return SliverGrid(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing,
        mainAxisExtent: cardWidth * 9 / 16 + 122,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, index) => _MobileSkeletonCard(palette: p),
        childCount: columns * 2,
      ),
    );
  }
}

class _PartyTabPill extends StatelessWidget {
  const _PartyTabPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: selected ? p.accent : p.surface1,
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: selected ? const Color(0xFF0A1020) : p.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '$count',
                style: TextStyle(
                  color: selected
                      ? const Color(0xFF0A1020).withValues(alpha: 0.7)
                      : p.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileRoomCard extends StatelessWidget {
  const _MobileRoomCard({
    required this.room,
    required this.viewers,
    required this.now,
    required this.busy,
    required this.onTap,
  });

  final PartyRoom room;
  final int viewers;
  final DateTime now;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: p.surface1,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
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
                            Color(0x77000000),
                            Color(0x00000000),
                            Color(0x66000000),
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
                      left: 12,
                      right: 12,
                      bottom: 9,
                      child: Row(
                        children: [
                          Icon(
                            Icons.visibility_outlined,
                            size: 14,
                            color: Colors.white.withValues(alpha: 0.9),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '$viewers ${room.isEnded ? 'joined' : 'watching'}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.92),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const Spacer(),
                          if (room.isScheduled && room.startAt != null)
                            Text(
                              partyStartLabel(room.startAt!),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.9),
                                fontSize: 11.5,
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
                height: 122,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 11),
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
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            room.isEnded
                                ? Icons.lock_clock_outlined
                                : Icons.arrow_forward_rounded,
                            size: 18,
                            color: room.isEnded ? p.textMuted : p.accent,
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${room.animeTitle} · Episode ${room.episode}'
                        '${room.episodeTotal != null ? ' of ${room.episodeTotal}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.textSecondary, fontSize: 12),
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          PartyAvatar(name: room.hostName, size: 22),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              room.isEnded
                                  ? 'Hosted by ${room.hostName}'
                                  : 'Host · ${room.hostName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Text(
                            'Code ${partyCode(room.code)}',
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                            ),
                          ),
                          if (room.isScheduled && room.startAt != null) ...[
                            const SizedBox(width: 8),
                            Icon(
                              Icons.schedule_rounded,
                              size: 14,
                              color: p.star,
                            ),
                          ],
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

class _MobileResumeCard extends StatelessWidget {
  const _MobileResumeCard({
    required this.room,
    required this.isHost,
    required this.busy,
    required this.onEnter,
    required this.onLeave,
  });

  final PartyRoom room;
  final bool isHost;
  final bool busy;
  final VoidCallback onEnter;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return PartyGlassCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      borderColor: p.accent.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 46,
                  height: 62,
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
              const SizedBox(width: 13),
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
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (isHost) ...[
                          const SizedBox(width: 6),
                          PartyTag(text: 'Host', tone: p.accent, compact: true),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${room.animeTitle} · Episode ${room.episode}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 12),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Code ${partyCode(room.code)} · still joined',
                      style: TextStyle(color: p.textMuted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: busy ? null : onEnter,
                    icon: const Icon(Icons.play_arrow_rounded, size: 19),
                    label: const Text('Enter room'),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: busy ? null : onLeave,
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(isHost ? 'End room' : 'Leave'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MobileInfoBanner extends StatelessWidget {
  const _MobileInfoBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: p.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: p.textSecondary, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileErrorBanner extends StatelessWidget {
  const _MobileErrorBanner({required this.text, this.onDismiss, this.onRetry});

  final String text;
  final VoidCallback? onDismiss;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(13, 8, 8, 8),
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.danger.withValues(alpha: 0.24)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: p.danger),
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
                minimumSize: const Size(48, 44),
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
              icon: const Icon(Icons.close_rounded, size: 17),
              tooltip: 'Dismiss',
              style: IconButton.styleFrom(
                foregroundColor: p.danger,
                minimumSize: const Size(44, 44),
              ),
            ),
        ],
      ),
    );
  }
}

class _MobileSkeletonCard extends StatelessWidget {
  const _MobileSkeletonCard({required this.palette});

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
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ColoredBox(
              color: p.surface2,
              child: Center(
                child: Icon(Icons.movie_outlined, size: 28, color: p.surface3),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                bar(150, 12),
                const SizedBox(height: 9),
                bar(110, 9),
                const SizedBox(height: 18),
                bar(90, 8),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileJoinCodeSheet extends StatefulWidget {
  const _MobileJoinCodeSheet();

  @override
  State<_MobileJoinCodeSheet> createState() => _MobileJoinCodeSheetState();
}

class _MobileJoinCodeSheetState extends State<_MobileJoinCodeSheet> {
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
    return MobileSheetShell(
      padding: const EdgeInsets.only(bottom: 20),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Join with a code',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                  MobileCircleButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Close',
                    onTap: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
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
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.go,
              style: TextStyle(color: p.text, fontSize: 15),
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
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 50,
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 50,
                    child: FilledButton.icon(
                      onPressed: _submit,
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text('Join room'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> _confirmEnd(BuildContext context, String roomName) async {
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
              'End this room?',
              style: TextStyle(
                color: p.text,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Everyone in "$roomName" will be sent back to Watch party, the '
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
                      style: FilledButton.styleFrom(backgroundColor: p.danger),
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
