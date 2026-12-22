import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';
import '../models/anime_media.dart';
import '../services/anilist_service.dart';
import '../theme/app_theme.dart';
import 'app_select.dart';
import 'party_ui.dart';

/// What the lobby needs to open a room.
class PartySetup {
  const PartySetup({
    required this.media,
    required this.name,
    required this.publicRoom,
    this.episode = 1,
    this.episodeTotal,
    this.startAt,
  });

  final AnimeMedia media;
  final String name;
  final bool publicRoom;
  final int episode;
  final int? episodeTotal;
  final DateTime? startAt;
}

Future<PartySetup?> showPartyCreateSheet(BuildContext context) {
  if (MobileUi.enabled) {
    return showMobileSheet<PartySetup>(
      context,
      builder: (_) => const _PartyCreateSheet(),
    );
  }
  return showDialog<PartySetup>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.66),
    builder: (_) => const _PartyCreateSheet(),
  );
}

class _PartyCreateSheet extends StatefulWidget {
  const _PartyCreateSheet();

  @override
  State<_PartyCreateSheet> createState() => _PartyCreateSheetState();
}

class _PartyCreateSheetState extends State<_PartyCreateSheet> {
  final _search = TextEditingController();
  final _name = TextEditingController();
  Timer? _debounce;
  List<AnimeMedia> _results = const [];
  AnimeMedia? _chosen;
  List<AnimeSeason> _seasons = const [];
  AnimeSeason? _season;
  int _episode = 1;
  int _searchToken = 0;
  int _seasonToken = 0;
  bool _loading = true;
  bool _loadingSeasons = false;
  bool _publicRoom = true;
  bool _nameEdited = false;
  bool _schedule = false;
  DateTime? _startDate;
  TimeOfDay? _startTime;
  String? _error;

  @override
  void initState() {
    super.initState();
    _search.addListener(_onSearchChanged);
    unawaited(_load(''));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search
      ..removeListener(_onSearchChanged)
      ..dispose();
    _name.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_load(_search.text));
    });
    setState(() {});
  }

  Future<void> _load(String query) async {
    final token = ++_searchToken;
    if (mounted) setState(() => _loading = true);
    try {
      final trimmed = query.trim();
      final items = trimmed.isEmpty
          ? await aniListService.fetchTrending(perPage: 8)
          : await aniListService.searchMedia(trimmed, perPage: 10);
      if (!mounted || token != _searchToken) return;
      setState(() {
        _results = items;
        _loading = false;
        _error = null;
      });
    } on Object {
      if (!mounted || token != _searchToken) return;
      setState(() {
        _loading = false;
        _error = 'Could not search AniList. Check your connection.';
      });
    }
  }

  Future<void> _choose(AnimeMedia media) async {
    final token = ++_seasonToken;
    setState(() {
      _chosen = media;
      _seasons = const [];
      _season = null;
      _episode = 1;
      _loadingSeasons = true;
      _error = null;
      if (!_nameEdited) _name.text = media.title;
    });
    List<AnimeSeason> seasons;
    try {
      seasons = await aniListService.fetchSeasons(media.id);
    } on Object {
      seasons = const [];
    }
    if (seasons.isEmpty) {
      seasons = [
        AnimeSeason(media: media, episodeCount: max(1, media.episodes ?? 1)),
      ];
    }
    if (!mounted || token != _seasonToken) return;
    AnimeSeason selected = seasons.first;
    for (final season in seasons) {
      if (season.media.id == media.id) {
        selected = season;
        break;
      }
    }
    setState(() {
      _seasons = seasons;
      _season = selected;
      _episode = 1;
      _loadingSeasons = false;
    });
  }

  void _selectSeason(AnimeSeason season) {
    setState(() {
      _season = season;
      _episode = 1;
      _error = null;
      if (!_nameEdited) _name.text = season.media.title;
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final base = _startDate ?? now.add(const Duration(days: 1));
    final picked = await showDatePicker(
      context: context,
      initialDate: base.isBefore(now) ? now : base,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _startDate = picked;
      _startTime ??= const TimeOfDay(hour: 20, minute: 0);
      _error = null;
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _startTime ?? const TimeOfDay(hour: 20, minute: 0),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _startTime = picked;
      _startDate ??= DateTime.now().add(const Duration(days: 1));
      _error = null;
    });
  }

  void _toggleSchedule(bool value) {
    setState(() {
      _schedule = value;
      _error = null;
      if (value) {
        _startDate ??= DateTime.now().add(const Duration(days: 1));
        _startTime ??= const TimeOfDay(hour: 20, minute: 0);
      }
    });
  }

  DateTime? _chosenStart() {
    if (!_schedule) return null;
    final date = _startDate;
    final time = _startTime;
    if (date == null || time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  void _start() {
    final media = _chosen;
    final season = _season;
    if (media == null) {
      setState(() => _error = 'Choose the anime you want to watch.');
      return;
    }
    if (season == null || _loadingSeasons) {
      setState(() => _error = 'Wait for the seasons to finish loading.');
      return;
    }
    final startAt = _chosenStart();
    if (_schedule) {
      if (startAt == null) {
        setState(
          () => _error = 'Pick a date and time, or turn scheduling off.',
        );
        return;
      }
      if (!startAt.isAfter(DateTime.now())) {
        setState(() => _error = 'Pick a start time in the future.');
        return;
      }
    }
    final rawName = _name.text.trim();
    final name = rawName.isEmpty ? season.media.title : rawName;
    Navigator.pop(
      context,
      PartySetup(
        media: season.media,
        name: name,
        publicRoom: _publicRoom,
        episode: _episode,
        episodeTotal: season.episodeCount,
        startAt: startAt,
      ),
    );
  }

  String get _dateLabel {
    final date = _startDate;
    if (date == null) return 'Choose date';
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
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final screen = MediaQuery.sizeOf(context);
    final chosen = _chosen;
    final season = _season;
    final episodeCount = max(1, season?.episodeCount ?? 1);
    final canCreate =
        chosen != null && season != null && !_loadingSeasons && !_loading;

    final body = SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Create a watch party',
                              style: TextStyle(
                                color: p.text,
                                fontSize: 24,
                                height: 1.1,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.6,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Pick the anime and episode, choose who can '
                              'find it, then invite people with the code.',
                              style: TextStyle(
                                color: p.textSecondary,
                                fontSize: 13,
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded, size: 18),
                        tooltip: 'Close',
                        style: IconButton.styleFrom(
                          foregroundColor: p.textMuted,
                          backgroundColor: p.surface2,
                          minimumSize: const Size(32, 32),
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                            side: BorderSide(color: p.border),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const PartyFieldLabel('Anime'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _search,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search AniList for an anime',
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear',
                              onPressed: _search.clear,
                              icon: const Icon(Icons.close_rounded, size: 16),
                            ),
                    ),
                    onSubmitted: (value) => _load(value),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 214,
                    decoration: BoxDecoration(
                      color: p.surface2,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: p.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _resultsPane(p),
                  ),
                  if (chosen != null) ...[
                    const SizedBox(height: 16),
                    _ChosenPanel(
                      palette: p,
                      media: chosen,
                      loadingSeasons: _loadingSeasons,
                      seasons: _seasons,
                      season: season,
                      episode: _episode,
                      episodeCount: episodeCount,
                      onSeason: _selectSeason,
                      onEpisode: (value) => setState(() => _episode = value),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextField(
                    controller: _name,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'Room name',
                      hintText: 'Friday night watch party',
                      counterText: '',
                    ),
                    onChanged: (_) => _nameEdited = true,
                  ),
                  const SizedBox(height: 16),
                  const PartyFieldLabel('Who can join'),
                  const SizedBox(height: 9),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PartySegmented<bool>(
                      value: _publicRoom,
                      onChanged: (value) => setState(() => _publicRoom = value),
                      segments: const [
                        PartySegment(value: true, label: 'Public'),
                        PartySegment(value: false, label: 'Private'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _publicRoom
                        ? 'Listed in Live for everyone. Anyone can join.'
                        : 'Hidden from Live. Only people with the invite '
                              'code or link can join.',
                    style: TextStyle(
                      color: p.textMuted,
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 12, 11),
                    decoration: BoxDecoration(
                      color: p.surface2,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.border),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.schedule_rounded,
                              size: 17,
                              color: _schedule ? p.accent : p.textMuted,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Schedule for later',
                                    style: TextStyle(
                                      color: p.text,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _schedule
                                        ? 'The room waits for your Start now '
                                              'button.'
                                        : 'Start live now, or show a '
                                              'countdown first.',
                                    style: TextStyle(
                                      color: p.textMuted,
                                      fontSize: 11.5,
                                      height: 1.45,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: _schedule,
                              onChanged: _toggleSchedule,
                            ),
                          ],
                        ),
                        if (_schedule) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: _PickerButton(
                                  palette: p,
                                  icon: Icons.calendar_today_rounded,
                                  label: _dateLabel,
                                  onTap: _pickDate,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _PickerButton(
                                  palette: p,
                                  icon: Icons.access_time_rounded,
                                  label: _startTime == null
                                      ? 'Choose time'
                                      : _startTime!.format(context),
                                  onTap: _pickTime,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(color: p.danger, fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 20),
                  Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      Text(
                        'You control playback. Everyone else follows and '
                        'can chat.',
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 12,
                          height: 1.45,
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                      FilledButton.icon(
                        onPressed: canCreate ? _start : null,
                        icon: Icon(
                          _schedule
                              ? Icons.event_available_rounded
                              : Icons.play_arrow_rounded,
                          size: 18,
                        ),
                        label: Text(
                          _schedule ? 'Schedule room' : 'Create room',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
    if (MobileUi.enabled) {
      return MobileSheetShell(
        maxWidth: 720,
        maxHeightFactor: 0.95,
        child: body,
      );
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 640,
          maxHeight: screen.height - 44,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x99000000),
                blurRadius: 48,
                offset: Offset(0, 22),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: body,
          ),
        ),
      ),
    );
  }

  Widget _resultsPane(AnimePalette p) {
    if (_loading && _results.isEmpty) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_results.isEmpty) {
      return Center(
        child: Text(
          _loading ? 'Searching…' : 'No anime matched that search.',
          style: TextStyle(color: p.textMuted, fontSize: 12.5),
        ),
      );
    }
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: _results.length,
          itemBuilder: (context, index) {
            final media = _results[index];
            final selected = _chosen?.id == media.id;
            final meta = [
              if (media.year != null) '${media.year}',
              if (media.format.isNotEmpty) media.format,
              if (media.episodes != null) '${media.episodes} eps',
            ].join(' · ');
            return Material(
              color: selected ? p.accentSoft : Colors.transparent,
              child: InkWell(
                onTap: () => _choose(media),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(
                          width: 38,
                          height: 52,
                          child: media.coverImage.isEmpty
                              ? ColoredBox(color: p.surface3)
                              : Image.network(
                                  media.coverImage,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) =>
                                      ColoredBox(color: p.surface3),
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              media.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.text,
                                fontSize: 13,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              meta.isEmpty ? 'Anime' : meta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (selected)
                        Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: p.accent,
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        if (_loading)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
  }
}

class _ChosenPanel extends StatelessWidget {
  const _ChosenPanel({
    required this.palette,
    required this.media,
    required this.loadingSeasons,
    required this.seasons,
    required this.season,
    required this.episode,
    required this.episodeCount,
    required this.onSeason,
    required this.onEpisode,
  });

  final AnimePalette palette;
  final AnimeMedia media;
  final bool loadingSeasons;
  final List<AnimeSeason> seasons;
  final AnimeSeason? season;
  final int episode;
  final int episodeCount;
  final ValueChanged<AnimeSeason> onSeason;
  final ValueChanged<int> onEpisode;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 13),
      decoration: BoxDecoration(
        color: palette.surface2,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(
                  width: 42,
                  height: 58,
                  child: media.coverImage.isEmpty
                      ? ColoredBox(color: palette.surface3)
                      : Image.network(
                          media.coverImage,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              ColoredBox(color: palette.surface3),
                        ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Selected',
                      style: TextStyle(
                        color: palette.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      media.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      season == null
                          ? 'Loading seasons…'
                          : 'Episode $episode of $episodeCount',
                      style: TextStyle(
                        color: palette.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const PartyFieldLabel('Season'),
                    const SizedBox(height: 6),
                    if (loadingSeasons || season == null)
                      const _SelectLoading(label: 'Loading seasons…')
                    else
                      AppSelect<AnimeSeason>(
                        value: season,
                        items: [
                          for (var index = 0; index < seasons.length; index++)
                            AppSelectItem(
                              value: seasons[index],
                              label: _seasonLabel(
                                seasons[index],
                                index,
                                seasons[index].episodeCount,
                              ),
                            ),
                        ],
                        onChanged: onSeason,
                        triggerBuilder: (context, isOpen, toggle) =>
                            _SelectTrigger(
                              palette: palette,
                              label: _seasonLabel(
                                season!,
                                seasons.indexOf(season!),
                                season!.episodeCount,
                              ),
                              open: isOpen,
                              onTap: toggle,
                            ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 132,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const PartyFieldLabel('Episode'),
                    const SizedBox(height: 6),
                    AppSelect<int>(
                      value: episode,
                      items: [
                        for (var number = 1; number <= episodeCount; number++)
                          AppSelectItem(
                            value: number,
                            label: 'Episode $number',
                          ),
                      ],
                      onChanged: onEpisode,
                      triggerBuilder: (context, isOpen, toggle) =>
                          _SelectTrigger(
                            palette: palette,
                            label: 'Episode $episode',
                            open: isOpen,
                            onTap: toggle,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _seasonLabel(AnimeSeason season, int index, int episodes) {
    final media = season.media;
    final year = media.year == null ? '' : ' · ${media.year}';
    return 'Season ${index + 1} · ${media.title}$year';
  }
}

class _SelectLoading extends StatelessWidget {
  const _SelectLoading({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 11),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 1.8),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.textMuted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectTrigger extends StatelessWidget {
  const _SelectTrigger({
    required this.palette,
    required this.label,
    required this.open,
    required this.onTap,
  });

  final AnimePalette palette;
  final String label;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.surface1,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: open ? palette.accent : palette.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              size: 18,
              color: palette.textMuted,
            ),
          ],
        ),
      ),
    ),
  );
}

class _PickerButton extends StatelessWidget {
  const _PickerButton({
    required this.palette,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final AnimePalette palette;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.surface1,
    borderRadius: BorderRadius.circular(9),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: palette.border),
        ),
        child: Row(
          children: [
            Icon(icon, size: 15, color: palette.accent),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
