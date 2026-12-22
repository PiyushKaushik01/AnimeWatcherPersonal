import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';
import '../services/watch_party_service.dart';
import '../theme/app_theme.dart';
import 'party_ui.dart';

enum _PanelTab { chat, watching }

enum _MemberAction { makeHost, remove }

/// Chat and viewers beside the player. Every room member sees the same list;
/// messages delete themselves 24 hours after they are sent.
class PartyChatPanel extends StatefulWidget {
  const PartyChatPanel({this.reactions, super.key});

  /// Optional reaction controls shown directly above the message box.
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
    // The list is reversed, so the newest message sits at minScrollExtent.
    final atBottom =
        _scroll.position.pixels - _scroll.position.minScrollExtent < 48;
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
    final target = _scroll.position.minScrollExtent;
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
    final mobile = MobileUi.enabled;
    final party = watchPartyService;
    final messages = party.messages;
    final members = party.members;
    final typing = _typingLabel;
    // A lifted, translucent shell that stays quiet over the page background.
    final fill = Color.alphaBlend(
      p.text.withValues(alpha: 0.035),
      p.surface1.withValues(alpha: 0.88),
    );

    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(mobile ? 18 : 22),
        border: mobile ? Border.all(color: p.border) : null,
        boxShadow: mobile
            ? const [
                BoxShadow(
                  color: Color(0x1F000000),
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x26000000),
                  blurRadius: 30,
                  offset: Offset(0, 14),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              mobile ? 10 : 12,
              mobile ? 10 : 12,
              mobile ? 14 : 16,
              mobile ? 9 : 8,
            ),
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
                if (_tab == _PanelTab.chat && party.onlineCount > 0 && !mobile)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: mobile ? 6.5 : 5.5,
                        height: mobile ? 6.5 : 5.5,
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
                          fontSize: mobile ? 12 : 11.5,
                          fontWeight: mobile
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Expanded(
            child: _tab == _PanelTab.chat
                ? _buildChat(context, p, messages, typing)
                : _buildWatching(p, party, members),
          ),
        ],
      ),
    );
  }

  Widget _buildChat(
    BuildContext context,
    AnimePalette p,
    List<PartyMessage> messages,
    String typing,
  ) {
    final reactionBar = widget.reactions;
    if (MobileUi.enabled) {
      return Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: p.text.withValues(alpha: 0.05),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.forum_outlined,
                              size: 18,
                              color: p.textMuted,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'No messages yet.\nSay hello below.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 12.8,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                    itemCount: messages.length,
                    itemBuilder: (context, index) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _MessageRow(
                        palette: p,
                        message: messages[messages.length - 1 - index],
                      ),
                    ),
                  ),
          ),
          if (typing.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '$typing…',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          if (_unread > 0 && !_atBottom)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _SoftActionChip(
                icon: Icons.arrow_downward_rounded,
                label: '$_unread new message${_unread == 1 ? '' : 's'}',
                onTap: () => _scrollToBottom(animate: true),
              ),
            ),
          // Docked composer tray: reactions sit directly over the input inside
          // one bottom surface so the chat reads as a single panel.
          Container(
            decoration: BoxDecoration(
              color: p.surface2.withValues(alpha: 0.55),
              border: Border(top: BorderSide(color: p.border)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (reactionBar != null) ...[
                  Center(child: reactionBar),
                  const SizedBox(height: 8),
                ],
                _buildComposer(p, mobile: true),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        Expanded(
          child: messages.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: p.text.withValues(alpha: 0.05),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.forum_outlined,
                            size: 19,
                            color: p.textMuted,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No messages yet.\nSay hello.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: p.textMuted,
                            fontSize: 12.5,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  itemCount: messages.length,
                  itemBuilder: (context, index) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _MessageRow(
                      palette: p,
                      message: messages[messages.length - 1 - index],
                    ),
                  ),
                ),
        ),
        if (typing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '$typing…',
                style: TextStyle(
                  color: p.textMuted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        if (_unread > 0 && !_atBottom)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _SoftActionChip(
              icon: Icons.arrow_downward_rounded,
              label: '$_unread new message${_unread == 1 ? '' : 's'}',
              onTap: () => _scrollToBottom(animate: true),
            ),
          ),
        if (reactionBar != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
            child: Center(child: reactionBar),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: _buildComposer(p, mobile: false),
        ),
      ],
    );
  }

  /// Message box and send action. Mobile uses a slightly larger field inside
  /// the docked tray; desktop keeps the original inline composer.
  Widget _buildComposer(AnimePalette p, {required bool mobile}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: p.text.withValues(alpha: mobile ? 0.06 : 0.055),
                  borderRadius: BorderRadius.circular(22),
                  border: mobile ? Border.all(color: p.border) : null,
                ),
                child: TextField(
                  controller: _message,
                  maxLength: 1000,
                  textInputAction: TextInputAction.send,
                  style: TextStyle(
                    color: p.text,
                    fontSize: mobile ? 14 : 13,
                    height: 1.3,
                  ),
                  cursorColor: p.accent,
                  decoration: InputDecoration(
                    hintText: 'Write a message…',
                    hintStyle: TextStyle(
                      color: p.textMuted,
                      fontSize: mobile ? 14 : 13,
                    ),
                    counterText: '',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      vertical: mobile ? 12 : 11,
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
            SizedBox(width: mobile ? 10 : 8),
            _SendButton(
              palette: p,
              controller: _message,
              sending: _sending,
              onSend: _send,
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 7),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              _error!,
              style: TextStyle(color: p.danger, fontSize: mobile ? 12.5 : 11.5),
            ),
          ),
        ],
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
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      itemCount: members.length,
      itemBuilder: (context, index) {
        final member = members[index];
        final canManage = party.isHost && !member.isHost && !member.isSelf;
        return _MemberRow(
          palette: p,
          member: member,
          canManage: canManage,
          onAction: (action) => _memberAction(member, action),
        );
      },
    );
  }
}

class _SoftActionChip extends StatelessWidget {
  const _SoftActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: p.accent.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: p.accent),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: p.accent,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.palette,
    required this.controller,
    required this.sending,
    required this.onSend,
  });

  final AnimePalette palette;
  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final onAccent = Theme.of(context).colorScheme.onPrimary;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final ready = !sending && value.text.trim().isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: ready ? p.accent : p.text.withValues(alpha: 0.06),
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: ready ? onSend : null,
              child: Center(
                child: sending
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: p.accent,
                        ),
                      )
                    : Icon(
                        Icons.arrow_upward_rounded,
                        size: 18,
                        color: ready
                            ? onAccent
                            : p.textMuted.withValues(alpha: 0.55),
                      ),
              ),
            ),
          ),
        );
      },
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
    final mobile = MobileUi.enabled;
    if (message.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          message.body,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: p.textMuted,
            fontSize: mobile ? 12 : 11.5,
            height: 1.35,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }
    final mine = message.isSelf;
    final avatar = PartyAvatar(
      name: message.name,
      url: message.avatarUrl,
      size: mobile ? 26 : 24,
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
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        mine ? 'You' : message.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: mobile ? 12.3 : 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      partyMessageTime(message.createdAt),
                      style: TextStyle(
                        color: p.textMuted,
                        fontSize: mobile ? 11 : 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: mine
                      ? p.accent.withValues(alpha: 0.16)
                      : p.text.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(16),
                    topRight: const Radius.circular(16),
                    bottomLeft: Radius.circular(mine ? 16 : 6),
                    bottomRight: Radius.circular(mine ? 6 : 16),
                  ),
                ),
                child: Text(
                  message.body,
                  style: TextStyle(
                    color: p.text,
                    fontSize: mobile ? 13.4 : 12.8,
                    height: 1.42,
                  ),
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
    final mobile = MobileUi.enabled;
    final online = member.isOnline;
    final dot = online ? const Color(0xFF6EE7A8) : p.textMuted;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 6, vertical: mobile ? 8 : 6),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              PartyAvatar(
                name: member.name,
                url: member.avatarUrl,
                size: mobile ? 32 : 30,
                highlighted: member.isSelf,
              ),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 9.5,
                  height: 9.5,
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
                          fontSize: mobile ? 13.5 : 12.8,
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
                    fontSize: mobile ? 12 : 11,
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
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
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
            ),
        ],
      ),
    );
  }
}

Future<bool> _confirmRemove(BuildContext context, String name) async {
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
                'Remove this viewer?',
                style: TextStyle(
                  color: p.text,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '$name will leave the room and will not be able to chat or '
                'follow playback until they join again with the code.',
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
                        child: const Text('Remove'),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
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
