import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../chat/irc_client.dart';
import '../../chat/safe_chat_content.dart';
import '../../core/result.dart';
import '../../state/app_controller.dart';
import '../theme.dart';
import 'glass_panel.dart';
import 'chat_message_view.dart';

final class ChatPanel extends StatefulWidget {
  const ChatPanel({super.key, required this.controller});
  final AppController controller;

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

final class _ChatPanelState extends State<ChatPanel> {
  final TextEditingController _entry = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final EmoteCache _emoteCache = EmoteCache();
  ChatLayout _layout = ChatLayout.cards;
  bool _emotes = false;
  bool _sending = false;
  bool _scrollScheduled = false;
  bool _draftTouched = false;
  int _displayEpoch = 0;
  int _sendEpoch = 0;
  String? _draftChannel;
  String? _lastMessageId;
  Future<void> _displayWriteQueue = Future<void>.value();
  late ChatDraftValidation _draft;

  @override
  void initState() {
    super.initState();
    _draftChannel = widget.controller.selected?.channel;
    _lastMessageId = widget.controller.chat.lastOrNull?.id;
    _draft = validateChatDraft('');
    _entry.addListener(_handleDraftChanged);
    _loadDisplay();
    widget.controller.chatRevision.addListener(_handleChatUpdate);
  }

  void _handleDraftChanged() {
    final next = validateChatDraft(_entry.text);
    if (next.text == _draft.text &&
        next.characterCount == _draft.characterCount &&
        next.error == _draft.error) {
      return;
    }
    _draft = next;
    _draftTouched = _entry.text.isNotEmpty;
    if (mounted) setState(() {});
  }

  void _handleChatUpdate() {
    final channel = widget.controller.selected?.channel;
    if (_draftChannel != channel) {
      _draftChannel = channel;
      _sendEpoch++;
      _sending = false;
      _entry.clear();
      _draftTouched = false;
    }
    final lastId = widget.controller.chat.lastOrNull?.id;
    final wasNearBottom =
        !_scroll.hasClients ||
        _scroll.position.maxScrollExtent - _scroll.position.pixels < 140;
    final shouldScroll =
        lastId != _lastMessageId && lastId != null && wasNearBottom;
    _lastMessageId = lastId;
    if (mounted) setState(() {});
    if (!shouldScroll || _scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void didUpdateWidget(covariant ChatPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.chatRevision.removeListener(_handleChatUpdate);
    widget.controller.chatRevision.addListener(_handleChatUpdate);
    _draftChannel = widget.controller.selected?.channel;
    _lastMessageId = widget.controller.chat.lastOrNull?.id;
    _sendEpoch++;
    _sending = false;
    _entry.clear();
    _draftTouched = false;
    _layout = ChatLayout.cards;
    _emotes = false;
    _loadDisplay();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final messages = controller.chat;
    final tokens = freedomTokens(context);
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
            child: Row(
              children: <Widget>[
                const Icon(Icons.forum_rounded, size: 20),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Chat',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: controller.chatConnected
                        ? tokens.good
                        : Theme.of(context).colorScheme.outline,
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    controller.chatStatus,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButton<ChatLayout>(
                    value: _layout,
                    isExpanded: true,
                    underline: const SizedBox.shrink(),
                    items: ChatLayout.values
                        .map(
                          (layout) => DropdownMenuItem(
                            value: layout,
                            child: Text(
                              '${layout.name[0].toUpperCase()}${layout.name.substring(1)} layout',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _layout = value);
                        _saveDisplay();
                      }
                    },
                  ),
                ),
                IconButton(
                  tooltip: _emotes
                      ? 'Hide emotes'
                      : 'Load emotes from Twitch CDN',
                  isSelected: _emotes,
                  onPressed: () {
                    setState(() => _emotes = !_emotes);
                    _saveDisplay();
                  },
                  icon: const Icon(Icons.emoji_emotions_outlined),
                ),
              ],
            ),
          ),
          const NeonDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Row(
              children: <Widget>[
                FilledButton.tonalIcon(
                  onPressed: controller.chatConnected
                      ? null
                      : controller.connectChat,
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('Connect'),
                ),
                const SizedBox(width: 7),
                IconButton.filledTonal(
                  tooltip: 'Disconnect chat',
                  onPressed: controller.chatConnected
                      ? controller.disconnectChat
                      : null,
                  icon: const Icon(Icons.link_off_rounded, size: 18),
                ),
                const Spacer(),
                IconButton.filledTonal(
                  tooltip: 'Open official Twitch chat popout',
                  onPressed: controller.selected == null
                      ? null
                      : () => launchUrl(
                          Uri.https(
                            'www.twitch.tv',
                            '/popout/${controller.selected!.channel}/chat',
                            <String, String>{'popout': ''},
                          ),
                          mode: LaunchMode.externalApplication,
                        ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                ),
              ],
            ),
          ),
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            controller.chatConnected
                                ? Icons.mark_chat_unread_outlined
                                : Icons.forum_outlined,
                            color: controller.chatConnected
                                ? tokens.good
                                : Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            controller.selected == null
                                ? 'Select a channel to prepare chat.'
                                : controller.chatConnected
                                ? 'Connected to #${controller.selected!.channel}.\nWaiting for live messages…'
                                : controller.chatStatus.startsWith('Joining')
                                ? controller.chatStatus
                                : 'Authorize Twitch in Control Center, then connect.\nNo synthetic messages or demo chat are inserted.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  )
                : Scrollbar(
                    controller: _scroll,
                    child: RepaintBoundary(
                      child: ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        itemCount: messages.length,
                        itemBuilder: (BuildContext context, int index) {
                          final message = messages[index];
                          return RepaintBoundary(
                            child: ChatMessageView(
                              message: message,
                              cache: _emoteCache,
                              layout: _layout,
                              emotes: _emotes,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _entry,
                        maxLines: 3,
                        minLines: 1,
                        textInputAction: TextInputAction.send,
                        decoration: InputDecoration(
                          hintText: controller.chatConnected
                              ? 'Send a chat message…'
                              : 'Connect to chat before sending…',
                          errorText: _draftTouched && !_draft.valid
                              ? _draft.error
                              : null,
                        ),
                        onSubmitted: (_) {
                          if (_canSend(controller)) _send();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: controller.chatConnected
                          ? 'Send through Twitch'
                          : 'Connect to Twitch chat first',
                      onPressed: _canSend(controller) ? _send : null,
                      icon: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, right: 5),
                  child: Text(
                    '${_draft.characterCount}/500',
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: _draft.characterCount > 500
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadDisplay() async {
    final controller = widget.controller;
    final epoch = ++_displayEpoch;
    if (!controller.vault.isUnlocked) return;
    try {
      final value = await controller.vault.getJson('chat_display', 'main');
      if (!mounted ||
          controller != widget.controller ||
          epoch != _displayEpoch ||
          !controller.vault.isUnlocked ||
          value == null)
        return;
      setState(() {
        _layout = ChatLayout.values.firstWhere(
          (layout) => layout.name == value['layout'],
          orElse: () => ChatLayout.cards,
        );
        _emotes = value['emotes'] == true;
      });
    } catch (_) {
      // Defaults remain usable when the vault locks during hydration.
    }
  }

  Future<void> _saveDisplay() {
    final controller = widget.controller;
    final epoch = ++_displayEpoch;
    final value = <String, Object?>{'layout': _layout.name, 'emotes': _emotes};
    _displayWriteQueue = _displayWriteQueue.then((_) async {
      if (!mounted ||
          controller != widget.controller ||
          !controller.vault.isUnlocked)
        return;
      try {
        await controller.vault.putJson('chat_display', 'main', value);
      } catch (_) {
        if (mounted &&
            controller == widget.controller &&
            epoch == _displayEpoch) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Chat display preferences could not be saved.'),
            ),
          );
        }
      }
    });
    return _displayWriteQueue;
  }

  bool _canSend(AppController controller) =>
      !_sending && controller.chatConnected && _draft.valid;

  Future<void> _send() async {
    final controller = widget.controller;
    final submitted = _entry.text;
    final validation = validateChatDraft(submitted);
    if (!validation.valid || _sending || !widget.controller.chatConnected) {
      _draftTouched = true;
      if (mounted) setState(() {});
      return;
    }
    final epoch = ++_sendEpoch;
    setState(() => _sending = true);
    try {
      final result = await controller.sendChat(
        validation.text,
        isContextCurrent: () =>
            mounted && controller == widget.controller && epoch == _sendEpoch,
      );
      if (!mounted || controller != widget.controller || epoch != _sendEpoch)
        return;
      if (result is AppSuccess<void>) {
        if (_entry.text == submitted) _entry.clear();
      } else if (result is AppError<void>) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(result.error.message)));
      }
    } catch (_) {
      if (mounted && controller == widget.controller && epoch == _sendEpoch) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Chat could not be sent. Check the connection and unlocked workspace.',
            ),
          ),
        );
      }
    } finally {
      if (mounted && controller == widget.controller && epoch == _sendEpoch) {
        setState(() => _sending = false);
      }
    }
  }

  @override
  void dispose() {
    widget.controller.chatRevision.removeListener(_handleChatUpdate);
    _entry.removeListener(_handleDraftChanged);
    _entry.dispose();
    _scroll.dispose();
    _emoteCache.close();
    super.dispose();
  }
}
