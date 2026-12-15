import 'dart:math';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/profile.dart';
import '../services/profile_store.dart';
import '../services/watch_party_service.dart';
import '../state/app_preferences.dart';
import '../theme/app_theme.dart';
import '../widgets/profile_avatar.dart';

class WatchPartyPage extends StatefulWidget {
  const WatchPartyPage({super.key});

  @override
  State<WatchPartyPage> createState() => _WatchPartyPageState();
}

class _WatchPartyPageState extends State<WatchPartyPage> {
  final _room = TextEditingController();
  final _message = TextEditingController();
  final _chatScroll = ScrollController();
  bool _sending = false;
  String? _joinError;
  int _lastMessageCount = 0;

  @override
  void initState() {
    super.initState();
    watchPartyService.addListener(_onPartyChanged);
    final prefs = context.read<AppPreferences>();
    if (prefs.supabaseUrl.isNotEmpty && prefs.supabaseAnonKey.isNotEmpty) {
      watchPartyService.configure(
        url: prefs.supabaseUrl,
        key: prefs.supabaseAnonKey,
      );
    }
  }

  @override
  void dispose() {
    watchPartyService.removeListener(_onPartyChanged);
    _room.dispose();
    _message.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  void _onPartyChanged() {
    if (!mounted) return;
    final count = watchPartyService.messages.length;
    if (count != _lastMessageCount) {
      _lastMessageCount = count;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_chatScroll.hasClients) return;
        _chatScroll.animateTo(
          _chatScroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      });
    }
    setState(() {});
  }

  Future<void> _join() async {
    final profile = ProfileStore.instance.active;
    if (profile == null) return;
    setState(() => _joinError = null);
    final avatarBytes = await ProfileStore.instance.avatarBytes(profile);
    if (!mounted) return;
    final error = await watchPartyService.join(
      room: _room.text,
      profile: profile,
      avatarBytes: avatarBytes,
    );
    if (!mounted) return;
    setState(() => _joinError = error);
  }

  Future<void> _createRoom() async {
    const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
    final random = Random.secure();
    final code = List.generate(
      6,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join();
    _room.text = code;
    await _join();
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final error = await watchPartyService.send(text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (error == null) _message.clear();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final party = watchPartyService;
    final profile = ProfileStore.instance.active;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(53, 50, 53, 72),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Watch party',
                        style: TextStyle(
                          color: isDark ? const Color(0xFFFAFAFA) : p.text,
                          fontSize: 52,
                          height: 1.05,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -2.1,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'A room shows who is here and a live chat. Messages '
                        'disappear 24 hours after they are sent.',
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 13.5,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                if (party.joined)
                  _Pill(
                    palette: p,
                    color: const Color(0xFF6EE7A8),
                    label: 'ROOM ${party.room.toUpperCase()}',
                  ),
              ],
            ),
            const SizedBox(height: 28),
            if (!party.configured)
              _NoticeCard(
                palette: p,
                icon: Icons.cloud_off_outlined,
                title: 'Watch party is not configured',
                body:
                    'Add your Supabase project URL and anon key in Settings. '
                    'The setup SQL is in supabase/watch_party.sql.',
                actionLabel: 'Open settings',
                onAction: () => context.go('/settings'),
              )
            else if (profile == null)
              _NoticeCard(
                palette: p,
                icon: Icons.person_outline_rounded,
                title: 'Create a profile first',
                body:
                    'A room shows your profile picture and name, so the app '
                    'needs a profile before you can join one.',
                actionLabel: 'Create profile',
                onAction: () => context.go('/'),
              )
            else if (!party.joined) ...[
              _JoinCard(
                palette: p,
                controller: _room,
                profile: profile,
                joining: party.joining,
                error: _joinError,
                onJoin: _join,
                onCreate: _createRoom,
              ),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 300,
                    child: _MembersPanel(palette: p, party: party),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: _ChatPanel(
                      palette: p,
                      party: party,
                      message: _message,
                      scroll: _chatScroll,
                      sending: _sending,
                      onSend: _send,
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

class _JoinCard extends StatelessWidget {
  const _JoinCard({
    required this.palette,
    required this.controller,
    required this.profile,
    required this.joining,
    required this.error,
    required this.onJoin,
    required this.onCreate,
  });

  final AnimePalette palette;
  final TextEditingController controller;
  final AppProfile profile;
  final bool joining;
  final String? error;
  final VoidCallback onJoin;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(26, 24, 26, 26),
    decoration: BoxDecoration(
      color: palette.glass,
      border: Border.all(color: palette.glassBorder),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ProfileAvatar(profile: profile, size: 42, palette: palette),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  profile.name,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  profile.label,
                  style: TextStyle(color: palette.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text(
          'Room code',
          style: TextStyle(
            color: palette.textMuted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  textCapitalization: TextCapitalization.none,
                  decoration: const InputDecoration(
                    hintText: 'six letters, e.g. k3m9xp',
                  ),
                  onSubmitted: (_) => onJoin(),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: joining ? null : onJoin,
                icon: joining
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.login_rounded, size: 17),
                label: Text(joining ? 'Joining…' : 'Join room'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Share the code with a friend. Everyone who enters it sees the same '
          'room. There is no playback sync.',
          style: TextStyle(
            color: palette.textMuted,
            fontSize: 11.5,
            height: 1.5,
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 14),
          Text(
            error!,
            style: TextStyle(color: palette.danger, fontSize: 12, height: 1.5),
          ),
        ],
        const SizedBox(height: 18),
        OutlinedButton.icon(
          onPressed: joining ? null : onCreate,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Create a new room'),
        ),
      ],
    ),
  );
}

class _MembersPanel extends StatelessWidget {
  const _MembersPanel({required this.palette, required this.party});

  final AnimePalette palette;
  final WatchPartyService party;

  @override
  Widget build(BuildContext context) {
    final members = party.members;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
      decoration: BoxDecoration(
        color: palette.glass,
        border: Border.all(color: palette.glassBorder),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.groups_outlined, size: 17, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'In this room · ${members.length}',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (final member in members) ...[
            _MemberRow(palette: palette, member: member),
            const SizedBox(height: 10),
          ],
          const Divider(height: 22),
          _MemberAction(
            palette: palette,
            label: 'Copy room code',
            icon: Icons.copy_rounded,
            onTap: () {
              Clipboard.setData(ClipboardData(text: party.room));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Room code ${party.room} copied.')),
              );
            },
          ),
          _MemberAction(
            palette: palette,
            label: 'Leave room',
            icon: Icons.logout_rounded,
            danger: true,
            onTap: party.leave,
          ),
          if (party.error != null) ...[
            const SizedBox(height: 10),
            Text(
              party.error!,
              style: TextStyle(
                color: palette.danger,
                fontSize: 11,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({required this.palette, required this.member});

  final AnimePalette palette;
  final PartyMember member;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      _RemoteAvatar(
        palette: palette,
        name: member.name,
        url: member.avatarUrl,
        size: 32,
        ring: member.isSelf,
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          member.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.text,
            fontSize: 12.5,
            fontWeight: member.isSelf ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
      if (member.isSelf)
        Text(
          'YOU',
          style: TextStyle(
            color: palette.accent,
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1,
          ),
        ),
    ],
  );
}

class _MemberAction extends StatelessWidget {
  const _MemberAction({
    required this.palette,
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final AnimePalette palette;
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(9),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      hoverColor: palette.accentSoft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            Icon(
              icon,
              size: 16,
              color: danger ? palette.danger : palette.textMuted,
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                color: danger ? palette.danger : palette.textSecondary,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ChatPanel extends StatelessWidget {
  const _ChatPanel({
    required this.palette,
    required this.party,
    required this.message,
    required this.scroll,
    required this.sending,
    required this.onSend,
  });

  final AnimePalette palette;
  final WatchPartyService party;
  final TextEditingController message;
  final ScrollController scroll;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final messages = party.messages;
    return Container(
      height: 560,
      decoration: BoxDecoration(
        color: palette.glass,
        border: Border.all(color: palette.glassBorder),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Row(
              children: [
                Icon(Icons.forum_outlined, size: 17, color: palette.accent),
                const SizedBox(width: 8),
                Text(
                  'Live chat',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Text(
                  'kept for 24 h',
                  style: TextStyle(color: palette.textMuted, fontSize: 10.5),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.border),
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Text(
                      'No messages yet. Say hello.',
                      style: TextStyle(
                        color: palette.textMuted,
                        fontSize: 12.5,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                    itemCount: messages.length,
                    itemBuilder: (context, index) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _Bubble(
                        palette: palette,
                        message: messages[index],
                      ),
                    ),
                  ),
          ),
          Divider(height: 1, color: palette.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 14, 14),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: message,
                    maxLength: 1000,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      hintText: 'Write a message…',
                      counterText: '',
                    ),
                    onSubmitted: (_) => onSend(),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: sending ? null : onSend,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 15,
                    ),
                  ),
                  child: sending
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_rounded, size: 17),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.palette, required this.message});

  final AnimePalette palette;
  final PartyMessage message;

  @override
  Widget build(BuildContext context) {
    final mine = message.isSelf;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!mine) ...[
          _RemoteAvatar(
            palette: palette,
            name: message.name,
            url: message.avatarUrl,
            size: 28,
          ),
          const SizedBox(width: 9),
        ],
        Flexible(
          child: Column(
            crossAxisAlignment: mine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Text(
                mine ? 'You' : message.name,
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.fromLTRB(13, 9, 13, 10),
                decoration: BoxDecoration(
                  color: mine ? palette.accentSoft : palette.surface2,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: mine
                        ? palette.accent.withValues(alpha: 0.35)
                        : palette.border,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.body,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _time(message.createdAt),
                      style: TextStyle(color: palette.textMuted, fontSize: 9),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (mine) const SizedBox(width: 30),
      ],
    );
  }

  static String _time(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
}

class _RemoteAvatar extends StatelessWidget {
  const _RemoteAvatar({
    required this.palette,
    required this.name,
    required this.url,
    required this.size,
    this.ring = false,
  });

  final AnimePalette palette;
  final String name;
  final String url;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: palette.accentSoft,
        border: Border.all(color: ring ? palette.accent : palette.borderStrong),
      ),
      clipBehavior: Clip.antiAlias,
      child: url.isEmpty
          ? Center(
              child: Text(
                initial,
                style: TextStyle(
                  color: palette.accent,
                  fontSize: size * 0.4,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : Image.network(
              url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Center(
                child: Text(
                  initial,
                  style: TextStyle(
                    color: palette.accent,
                    fontSize: size * 0.4,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.palette,
    required this.icon,
    required this.title,
    required this.body,
    required this.actionLabel,
    required this.onAction,
  });

  final AnimePalette palette;
  final IconData icon;
  final String title;
  final String body;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(26, 24, 26, 26),
    decoration: BoxDecoration(
      color: palette.glass,
      border: Border.all(color: palette.glassBorder),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 20, color: palette.accent),
            const SizedBox(width: 10),
            Text(
              title,
              style: TextStyle(
                color: palette.text,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          body,
          style: TextStyle(
            color: palette.textSecondary,
            fontSize: 12.5,
            height: 1.55,
          ),
        ),
        const SizedBox(height: 18),
        FilledButton(onPressed: onAction, child: Text(actionLabel)),
      ],
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.palette,
    required this.color,
    required this.label,
  });

  final AnimePalette palette;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: color.withValues(alpha: 0.4)),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: color,
        fontSize: 9.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.2,
      ),
    ),
  );
}
