import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../chat/safe_chat_content.dart';
import '../../core/models.dart';

enum ChatLayout { cards, compact, overlay }

final class ChatMessageView extends StatelessWidget {
  const ChatMessageView({
    super.key,
    required this.message,
    required this.cache,
    this.layout = ChatLayout.cards,
    this.emotes = false,
  });
  final ChatMessage message;
  final EmoteCache cache;
  final ChatLayout layout;
  final bool emotes;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fragments = emotes
        ? chatFragments(message.text, message.tags['emotes'] ?? '')
        : [ChatFragment(plainChatText(message.text))];
    final body = Text.rich(
      TextSpan(
        children: [
          if (message.isModerator)
            WidgetSpan(
              child: Icon(
                Icons.verified_user_outlined,
                size: 14,
                color: scheme.primary,
              ),
            ),
          TextSpan(
            text: '${plainChatText(message.user, maximum: 32)}  ',
            style: TextStyle(
              color: scheme.primary,
              fontWeight: FontWeight.w800,
            ),
          ),
          for (final fragment in fragments)
            if (fragment.emoteId == null)
              TextSpan(text: fragment.text)
            else
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: _Emote(
                  id: fragment.emoteId!,
                  fallback: fragment.text,
                  cache: cache,
                ),
              ),
        ],
      ),
      style: TextStyle(
        fontSize: layout == ChatLayout.compact ? 13 : 15,
        height: 1.45,
      ),
    );
    return Semantics(
      label: 'Chat from ${plainChatText(message.user)}',
      child: Container(
        margin: EdgeInsets.only(bottom: layout == ChatLayout.compact ? 3 : 8),
        padding: EdgeInsets.all(layout == ChatLayout.compact ? 4 : 12),
        decoration: BoxDecoration(
          color: layout == ChatLayout.overlay
              ? Colors.black.withValues(alpha: .65)
              : layout == ChatLayout.cards
              ? scheme.surfaceContainerHigh.withValues(alpha: .65)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: layout == ChatLayout.cards
              ? Border.all(color: scheme.outlineVariant.withValues(alpha: .35))
              : null,
        ),
        child: body,
      ),
    );
  }
}

final class _Emote extends StatefulWidget {
  const _Emote({required this.id, required this.fallback, required this.cache});
  final String id;
  final String fallback;
  final EmoteCache cache;
  @override
  State<_Emote> createState() => _EmoteState();
}

final class _EmoteState extends State<_Emote> {
  late Future<Uint8List?> _bytes;
  @override
  void initState() {
    super.initState();
    _bytes = widget.cache.load(widget.id);
  }

  @override
  void didUpdateWidget(covariant _Emote oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.cache != widget.cache)
      _bytes = widget.cache.load(widget.id);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _bytes,
    builder: (context, snapshot) =>
        snapshot.connectionState != ConnectionState.done ||
            snapshot.data == null
        ? Text(widget.fallback)
        : Image.memory(
            snapshot.data!,
            width: 28,
            height: 28,
            cacheWidth: 56,
            cacheHeight: 56,
            semanticLabel: widget.fallback,
            errorBuilder: (_, __, ___) => Text(widget.fallback),
          ),
  );
}
