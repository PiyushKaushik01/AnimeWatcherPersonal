import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/watch_party_service.dart';
import '../theme/app_theme.dart';
import 'party_ui.dart';

enum _PanelTab { chat, watching }

enum _MemberAction { makeHost, remove }

/// Chat and viewers beside the player. Every room member sees the same list;
/// messages delete themselves 24 hours after they are sent.
class PartyChatPanel extends StatefulWidget {
  const PartyChatPanel({this.reactions, super.key});

  /// Optional reaction controls floated directly above the message box.
  final Widget? reactions;

  @override
  State<PartyChatPanel> createState() => _PartyChatPanelState();
}

class _PartyChatPanelState extends State<PartyChatPanel> {
  final _message = TextEditingController();
  final _scroll = ScrollController();
  Timer? _typingTimer;
  _PanelTab _tab = _PanelTab.chat;
  bool _sending = false;
  bool _atBottom = true;
  int _lastCount = 0;
  int _unread = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    watchPartyService.addListener(_onPartyChanged);
    _lastCount = watchPartyService.messages.length;
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  @override
  void dispose() {
    watchPartyService.removeListener(_onPartyChanged);
    _typingTimer?.cancel();
    _typingTimer = null;
    if (watchPartyService.typing) watchPartyService.setTyping(false);
    _message.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final atBottom =
        _scroll.position.maxScrollExtent - _scroll.position.pixels < 90;
    if (atBottom != _atBottom) {
      _atBottom = atBottom;
    }
    if (atBottom && _unread > 0 && _tab == _PanelTab.chat) {
      setState(() => _unread = 0);
    }
  }

  void _onPartyChanged() {
    if (!mounted) return;
    final count = watchPartyService.messages.length;
    final added = count - _lastCount;
    if (added > 0) {
      if (_tab == _PanelTab.chat) {
        final stick = _atBottom || _lastCount == 0;
        if (stick) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scrollToBottom(animate: true);
          });
        } else {
          _unread += added;
        }
      } else {
        _unread += added;
      }
    } else if (count < _lastCount && _tab != _PanelTab.chat) {
      _unread = 0;
    }
    _lastCount = count;
    setState(() {});
  }

  void _scrollToBottom({bool animate = false}) {
    if (!_scroll.hasClients) return;
    final target = _scroll.position.maxScrollExtent;
    if (animate) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    } else {
      _scroll.jumpTo(target);
    }
    _atBottom = true;
  }

  void _switchTab(_PanelTab tab) {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      if (tab == _PanelTab.chat) {
        _unread = 0;
        _lastCount = watchPartyService.messages.length;
      }
    });
    if (tab == _PanelTab.chat) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToBottom();
      });
    }
  }

  void _onChanged(String value) {
    _typingTimer?.cancel();
    if (value.trim().isEmpty) {
      watchPartyService.setTyping(false);
      return;
    }
    watchPartyService.setTyping(true);
    _typingTimer = Timer(const Duration(milliseconds: 1800), () {
      watchPartyService.setTyping(false);
    });
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    if (text.isEmpty || _sending) return;
    _typingTimer?.cancel();
    watchPartyService.setTyping(false);
    setState(() {
      _sending = true;
      _error = null;
    });
    final error = await watchPartyService.send(text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (error == null) {
      _message.clear();
    } else {
      setState(() => _error = error);
    }
  }

  Future<void> _memberAction(PartyMember member, _MemberAction action) async {
    if (action == _MemberAction.remove) {
      final confirmed = await _confirmRemove(context, member.name);
      if (!mounted || !confirmed) return;
    }
    final error = switch (action) {
      _MemberAction.makeHost => await watchPartyService.transferHost(
        member.profileId,
      ),
      _MemberAction.remove => await watchPartyService.removeMember(
        member.profileId,
      ),
    };
    if (!mounted) return;
    final message =
        error ??
        (action == _MemberAction.makeHost
            ? '${member.name} is now the host.'
            : '${member.name} was removed from the room.');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  String get _typingLabel {
    final names = watchPartyService.typingNames;
    if (names.isEmpty) return '';
    if (names.length == 1) return '${names.first} is typing';
    if (names.length == 2) return '${names[0]} and ${names[1]} are typing';
    return 'Several people are typing';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final party = watchPartyService;
    final messages = party.messages;
    final members = party.members;
    final typing = _typingLabel;

    return Container(
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
            child: Row(
              children: [
                PartySegmented<_PanelTab>(
                  value: _tab,
                  onChanged: _switchTab,
                  segments: [
                    PartySegment(
                      value: _PanelTab.chat,
                      label: 'Chat',
                      count: _tab == _PanelTab.chat
                          ? null
                          : (_unread > 0 ? _unread : null),
                    ),
                    PartySegment(
                      value: _PanelTab.watching,
                      label: 'Watching',
                      count: members.length,
                    ),
                  ],
                ),
                const Spacer(),
                if (_tab == _PanelTab.chat && party.onlineCount > 0)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: Color(0xFF6EE7A8),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${party.onlineCount} watching',
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: p.border),
          Expanded(
            child: _tab == _PanelTab.chat
                ? _buildChat(p, party, messages, typing)
                : _buildWatching(p, party, members),
          ),
        ],
      ),
    );
  }

  Widget _buildChat(
    AnimePalette p,
    WatchPartyService party,
    List<PartyMessage> messages,
    String typing,
  ) {
    final reactionBar = widget.reactions;
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: messages.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.forum_outlined,
                                size: 24,
                                color: p.textMuted,
                              ),
                              const SizedBox(height: 9),
                              Text(
                                'No messages yet. Say hello.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: p.textMuted,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          reactionBar == null ? 8 : 64,
                        ),
                        itemCount: messages.length,
                        itemBuilder: (context, index) => Padding(
                          padding: const EdgeInsets.only(bottom: 9),
                          child: _MessageRow(
                            palette: p,
                            message: messages[index],
                          ),
                        ),
                      ),
              ),
              // Reactions float just above the message box, fading over the
              // bottom of the conversation.
              if (reactionBar != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          p.surface1.withValues(alpha: 0),
                          p.surface1.withValues(alpha: 0.94),
                          p.surface1,
                        ],
                        stops: const [0, 0.6, 1],
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 18, bottom: 2),
                      child: Center(child: reactionBar),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (typing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Text(
              '$typing…',
              style: TextStyle(
                color: p.accent,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        if (_unread > 0 && !_atBottom && _tab == _PanelTab.chat)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: TextButton.icon(
              onPressed: () => _scrollToBottom(animate: true),
              icon: const Icon(Icons.arrow_downward_rounded, size: 14),
              label: Text('$_unread new message${_unread == 1 ? '' : 's'}'),
              style: TextButton.styleFrom(
                foregroundColor: p.accent,
                textStyle: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
                minimumSize: const Size(0, 28),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
            ),
          ),
        Divider(height: 1, color: p.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: p.border),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: TextField(
                        controller: _message,
                        maxLength: 1000,
                        textInputAction: TextInputAction.send,
                        style: TextStyle(color: p.text, fontSize: 13),
                        cursorColor: p.accent,
                        decoration: InputDecoration(
                          hintText: 'Write a message…',
                          hintStyle: TextStyle(
                            color: p.textMuted,
                            fontSize: 13,
                          ),
                          counterText: '',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 11,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                        onChanged: _onChanged,
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _message,
                    builder: (context, value, _) {
                      final ready = !_sending && value.text.trim().isNotEmpty;
                      return FilledButton(
                        onPressed: ready ? _send : null,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(42, 42),
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        child: _sending
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.send_rounded, size: 17),
                      );
                    },
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 7),
                Text(_error!, style: TextStyle(color: p.danger, fontSize: 12)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWatching(
    AnimePalette p,
    WatchPartyService party,
    List<PartyMember> members,
  ) {
    if (members.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            'Waiting for viewers…',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textMuted, fontSize: 12.5),
          ),
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            itemCount: members.length,
            itemBuilder: (context, index) {
              final member = members[index];
              final canManage =
                  party.isHost && !member.isHost && !member.isSelf;
              return _MemberRow(
                palette: p,
                member: member,
                canManage: canManage,
                onAction: (action) => _memberAction(member, action),
              );
            },
          ),
        ),
        Divider(height: 1, color: p.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
          child: Row(
            children: [
              Icon(Icons.shield_outlined, size: 15, color: p.textMuted),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  party.isHost
                      ? 'As host you can make another viewer host or remove '
                            'them.'
                      : 'Only the host controls playback and can promote or '
                            'remove viewers.',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 11.5,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({required this.palette, required this.message});

  final AnimePalette palette;
  final PartyMessage message;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    if (message.system) {
      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: p.surface2,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: p.border),
          ),
          child: Text(
            message.body,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: p.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      );
    }
    final mine = message.isSelf;
    final avatar = PartyAvatar(
      name: message.name,
      url: message.avatarUrl,
      size: 26,
      highlighted: mine,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      children: [
        if (!mine) ...[avatar, const SizedBox(width: 8)],
        Flexible(
          child: Column(
            crossAxisAlignment: mine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      mine ? 'You' : message.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    partyMessageTime(message.createdAt),
                    style: TextStyle(color: p.textMuted, fontSize: 11),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: mine ? p.accentSoft : p.surface2,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: mine ? p.accent.withValues(alpha: 0.28) : p.border,
                  ),
                ),
                child: Text(
                  message.body,
                  style: TextStyle(color: p.text, fontSize: 13, height: 1.4),
                ),
              ),
            ],
          ),
        ),
        if (mine) ...[const SizedBox(width: 8), avatar],
      ],
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.palette,
    required this.member,
    required this.canManage,
    required this.onAction,
  });

  final AnimePalette palette;
  final PartyMember member;
  final bool canManage;
  final ValueChanged<_MemberAction> onAction;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final online = member.isOnline;
    final dot = online ? const Color(0xFF6EE7A8) : p.textMuted;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              PartyAvatar(
                name: member.name,
                url: member.avatarUrl,
                size: 32,
                highlighted: member.isSelf,
              ),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: dot,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.surface1, width: 2),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        member.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (member.isHost) ...[
                      const SizedBox(width: 6),
                      PartyTag(text: 'Host', tone: p.accent, compact: true),
                    ],
                    if (member.isSelf) ...[
                      const SizedBox(width: 6),
                      PartyTag(
                        text: 'You',
                        tone: p.textSecondary,
                        compact: true,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  member.isTyping && !member.isSelf
                      ? 'typing…'
                      : online
                      ? 'Online'
                      : 'Away',
                  style: TextStyle(
                    color: member.isTyping && !member.isSelf
                        ? p.accent
                        : p.textMuted,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          if (canManage)
            PopupMenuButton<_MemberAction>(
              tooltip: 'Viewer options',
              color: p.surface1,
              elevation: 10,
              icon: Icon(
                Icons.more_horiz_rounded,
                size: 18,
                color: p.textMuted,
              ),
              padding: EdgeInsets.zero,
              onSelected: onAction,
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: _MemberAction.makeHost,
                  height: 38,
                  child: Row(
                    children: [
                      Icon(
                        Icons.star_outline_rounded,
                        size: 17,
                        color: p.accent,
                      ),
                      const SizedBox(width: 9),
                      Text(
                        'Make host',
                        style: TextStyle(color: p.text, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: _MemberAction.remove,
                  height: 38,
                  child: Row(
                    children: [
                      Icon(
                        Icons.person_remove_outlined,
                        size: 17,
                        color: p.danger,
                      ),
                      const SizedBox(width: 9),
                      Text(
                        'Remove viewer',
                        style: TextStyle(color: p.danger, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            )
          else
            const SizedBox(width: 30),
        ],
      ),
    );
  }
}

Future<bool> _confirmRemove(BuildContext context, String name) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.66),
    builder: (dialogContext) {
      final p = dialogContext.animePalette;
      return AlertDialog(
        backgroundColor: p.surface1,
        title: const Text('Remove this viewer?'),
        content: Text(
          '$name will leave the room and will not be able to chat or follow '
          'playback until they join again with the code.',
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: p.danger),
            child: const Text('Remove'),
          ),
        ],
      );
    },
  );
  return result == true;
}
