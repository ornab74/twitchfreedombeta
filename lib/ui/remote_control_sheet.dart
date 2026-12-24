import 'dart:convert';

import 'package:flutter/material.dart';
import '../control/secure_chat_control.dart';
import '../core/result.dart';
import '../state/app_controller.dart';

Future<void> showRemoteControlSheet(
  BuildContext context,
  AppController app,
  SecureChatControl remote,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _RemoteControlSheet(app: app, remote: remote),
);

final class _RemoteControlSheet extends StatefulWidget {
  const _RemoteControlSheet({required this.app, required this.remote});
  final AppController app;
  final SecureChatControl remote;
  @override
  State<_RemoteControlSheet> createState() => _RemoteControlSheetState();
}

final class _RemoteControlSheetState extends State<_RemoteControlSheet> {
  final _userId = TextEditingController();
  final _pairing = TextEditingController();
  final _scene = TextEditingController();
  bool _busy = false;
  String? _selected;
  String _status = '';
  String _accountId = '';
  int _accountLoadEpoch = 0;
  @override
  void initState() {
    super.initState();
    _loadAccount();
  }

  bool _sameObjects(AppController app, SecureChatControl remote) =>
      mounted && identical(widget.app, app) && identical(widget.remote, remote);

  bool _unlockedContext(AppController app, SecureChatControl remote) =>
      _sameObjects(app, remote) && app.unlocked && app.vault.isUnlocked;

  bool _sameRoom(
    AppController app,
    SecureChatControl remote,
    String channel,
    String roomId,
  ) =>
      _unlockedContext(app, remote) &&
      channel.isNotEmpty &&
      roomId.isNotEmpty &&
      app.selected?.channel == channel &&
      app.irc.channel == channel &&
      app.irc.roomId == roomId &&
      app.irc.connected &&
      app.chatConnected &&
      app.irc.canModerate;

  bool _samePair(
    AppController app,
    SecureChatControl remote,
    ControlPair pair, {
    bool requireSelected = false,
  }) =>
      _sameRoom(app, remote, pair.channel, pair.roomId) &&
      (!requireSelected || _selected == pair.id) &&
      remote.pairs.any(
        (current) =>
            current.id == pair.id &&
            current.target == pair.target &&
            current.channel == pair.channel &&
            current.roomId == pair.roomId &&
            current.userId == pair.userId &&
            current.key == pair.key,
      );

  @override
  void didUpdateWidget(covariant _RemoteControlSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.app, widget.app) &&
        identical(oldWidget.remote, widget.remote)) {
      return;
    }
    _selected = null;
    _accountId = '';
    _status = '';
    _busy = false;
    _userId.clear();
    _pairing.clear();
    _scene.clear();
    _loadAccount();
  }

  Future<void> _loadAccount() async {
    final app = widget.app, remote = widget.remote;
    final epoch = ++_accountLoadEpoch;
    try {
      final token = await app.auth.tokenState();
      if (!_sameObjects(app, remote) || epoch != _accountLoadEpoch) return;
      setState(() {
        _accountId = _unlockedContext(app, remote) ? token?.userId ?? '' : '';
        _userId.text = _accountId;
      });
    } catch (_) {
      if (!_sameObjects(app, remote) || epoch != _accountLoadEpoch) return;
      setState(() {
        _accountId = '';
        _status =
            'Account details are unavailable. Unlock the vault and reconnect chat.';
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!mounted || _busy) return;
    final app = widget.app, remote = widget.remote;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (_sameObjects(app, remote)) {
        setState(
          () => _status =
              'Could not complete control request. Check the account, channel, pairing and connection.',
        );
      }
    } finally {
      if (_sameObjects(app, remote)) setState(() => _busy = false);
    }
  }

  Future<void> _createPrivatePairing() => _run(() async {
    final app = widget.app, remote = widget.remote;
    final channel = app.selected?.channel ?? '';
    final roomId = app.irc.roomId;
    final controllerUserId = _userId.text.trim();
    if (!_sameRoom(app, remote, channel, roomId)) {
      throw StateError('The broadcaster must be connected to this room.');
    }
    final account = await app.auth.tokenState();
    if (!_sameRoom(app, remote, channel, roomId) || account?.userId != roomId) {
      throw StateError('The current broadcaster must authorize pairing.');
    }
    ControlPair? created;
    try {
      final secret = await remote.createPairing(
        channel: channel,
        roomId: roomId,
        userId: controllerUserId,
      );
      created = ControlPair.fromJson(
        Map<String, Object?>.from(jsonDecode(secret) as Map),
      );
      if (!_samePair(app, remote, created)) {
        throw StateError('Pairing context changed.');
      }
      final currentAccount = await app.auth.tokenState();
      if (!_samePair(app, remote, created) ||
          currentAccount?.userId != roomId ||
          currentAccount?.userId != account?.userId) {
        throw StateError('The broadcaster account changed during pairing.');
      }
      if (!mounted) return;
      _accountId = currentAccount!.userId;
      final shownPair = created;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Private device pairing'),
          content: !_samePair(app, remote, shownPair)
              ? const Text('Pairing is no longer available.')
              : SingleChildScrollView(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      app.shellRevision,
                      app.chatRevision,
                      remote,
                    ]),
                    builder: (_, _) => !_samePair(app, remote, shownPair)
                        ? const Text(
                            'Pairing is no longer available. Reconnect and create a new pairing.',
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Transfer this secret directly to your controller phone. Never paste it into Twitch chat, an overlay, a screenshot shared publicly, or a support ticket.',
                              ),
                              const SizedBox(height: 12),
                              SelectableText(secret),
                            ],
                          ),
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (_) {
      // Do not retain an unseen pairing if the account/room changed before
      // disclosure. This cleanup only changes the local encrypted vault.
      if (created != null &&
          _unlockedContext(app, remote) &&
          remote.pairs.any((pair) => pair.id == created!.id)) {
        try {
          await remote.revoke(created.id);
        } catch (_) {
          // Preserve the original context error.
        }
      }
      rethrow;
    }
  });

  Future<void> _importPairing() => _run(() async {
    final app = widget.app, remote = widget.remote;
    if (!_unlockedContext(app, remote)) throw StateError('Vault is locked.');
    final value = _pairing.text.trim();
    await remote.importPairing(value);
    if (!_unlockedContext(app, remote)) return;
    _pairing.clear();
    setState(
      () => _status =
          'Controller paired. Sign in as its assigned Twitch account.',
    );
  });

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: .92,
    child: ListenableBuilder(
      listenable: Listenable.merge([widget.remote, widget.app.chatRevision]),
      builder: (context, _) {
        final app = widget.app, remote = widget.remote;
        final pairs = remote.pairs;
        final canControl = _sameRoom(
          app,
          remote,
          app.selected?.channel ?? '',
          app.irc.roomId,
        );
        final canPair = canControl && _accountId == app.irc.roomId;
        final selected = pairs.any((pair) => pair.id == _selected)
            ? _selected
            : null;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Paired stream control',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                canControl ? Icons.admin_panel_settings : Icons.person_outline,
              ),
              title: Text(
                canControl
                    ? 'Broadcaster / moderator detected'
                    : 'Viewer permissions',
              ),
              subtitle: Text(
                'Channel: ${app.selected?.channel ?? 'select a Twitch channel'} · ${remote.status}',
              ),
            ),
            const Text(
              'Pair devices privately. Encrypted commands travel through public Twitch chat. A current broadcaster/moderator badge, exact Twitch account ID, paired key, target and fresh sequence are required for every command. Delivery is not guaranteed.',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Accept controls on this device'),
              subtitle: const Text(
                'Off at every launch. Only enable on the device you want to control.',
              ),
              value: remote.enabled,
              onChanged: _busy ? null : remote.setEnabled,
            ),
            const Divider(),
            Text(
              'Pair a controller',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            TextField(
              controller: _userId,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Controller’s numeric Twitch user ID',
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: !_busy && canPair ? _createPrivatePairing : null,
              icon: const Icon(Icons.phonelink_lock),
              label: const Text('Create private pairing'),
            ),
            if (!canPair)
              const Text(
                'The signed-in channel broadcaster can create pairings after connecting chat.',
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _pairing,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Import private pairing on controller phone',
              ),
            ),
            OutlinedButton(
              onPressed: _busy ? null : _importPairing,
              child: const Text('Import pairing'),
            ),
            const Divider(),
            Text(
              'Manage streaming device',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (pairs.isEmpty)
              const Text('No devices paired yet.')
            else ...[
              DropdownButtonFormField<String>(
                key: ValueKey(
                  '${remote.deviceId}:${pairs.map((pair) => pair.id).join(',')}:$selected',
                ),
                initialValue: selected,
                decoration: const InputDecoration(labelText: 'Paired target'),
                items: pairs
                    .map(
                      (p) => DropdownMenuItem(
                        value: p.id,
                        child: Text(
                          '#${p.channel} · ${p.target.substring(0, 8)} · user ${p.userId}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: _busy
                    ? null
                    : (value) {
                        if (_sameObjects(app, remote)) {
                          setState(() => _selected = value);
                        }
                      },
                isExpanded: true,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _scene,
                decoration: const InputDecoration(
                  labelText: 'Scene ID on target device',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonal(
                    onPressed: !_busy && canControl && selected != null
                        ? () => _send(StudioCommand.scene, _scene.text.trim())
                        : null,
                    child: const Text('Switch scene'),
                  ),
                  FilledButton.tonal(
                    onPressed: !_busy && canControl && selected != null
                        ? () => _send(StudioCommand.mute, true)
                        : null,
                    child: const Text('Mute'),
                  ),
                  OutlinedButton(
                    onPressed: !_busy && canControl && selected != null
                        ? () => _send(StudioCommand.mute, false)
                        : null,
                    child: const Text('Unmute'),
                  ),
                  OutlinedButton(
                    onPressed: !_busy && canControl && selected != null
                        ? () => _send(StudioCommand.overlay, false)
                        : null,
                    child: const Text('Hide overlays'),
                  ),
                  OutlinedButton(
                    onPressed: !_busy && canControl && selected != null
                        ? () => _send(StudioCommand.overlay, true)
                        : null,
                    child: const Text('Show overlays'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (final pair in pairs)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'User ${pair.userId} · ${pair.id.substring(0, 8)}',
                  ),
                  subtitle: Text(
                    'Target ${pair.target.substring(0, 8)} · #${pair.channel}',
                  ),
                  trailing: IconButton(
                    tooltip: 'Revoke this device',
                    icon: const Icon(Icons.link_off),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            if (!_unlockedContext(app, remote)) return;
                            await remote.revoke(pair.id);
                            if (_sameObjects(app, remote)) {
                              setState(() => _selected = null);
                            }
                          }),
                  ),
                ),
            ],
            if (_status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(_status),
              ),
          ],
        );
      },
    ),
  );
  Future<void> _send(StudioCommand command, Object? value) => _run(() async {
    final app = widget.app, remote = widget.remote;
    final pair = remote.pairs.firstWhere((pair) => pair.id == _selected);
    bool currentScope() => _samePair(app, remote, pair, requireSelected: true);
    if (!currentScope()) throw StateError('Control context changed.');
    final token = await app.auth.tokenState();
    if (!currentScope() || token?.userId != pair.userId) {
      throw StateError('The assigned Twitch account must be signed in.');
    }
    final envelope = await remote.prepare(
      pair.id,
      ControlAction(command, value),
      token!.userId,
    );
    if (!currentScope()) {
      throw StateError('Pairing or room changed while preparing the command.');
    }
    final currentToken = await app.auth.tokenState();
    if (!currentScope() ||
        currentToken?.userId != pair.userId ||
        currentToken?.userId != token.userId) {
      throw StateError('The assigned Twitch account changed.');
    }
    final result = await app.sendChat(
      envelope,
      expectedUserId: pair.userId,
      isContextCurrent: currentScope,
    );
    if (!currentScope()) return;
    if (result is AppError<void>) throw result.error;
    setState(
      () => _status =
          'Encrypted command sent. Check the target device for application status.',
    );
  });

  @override
  void dispose() {
    ++_accountLoadEpoch;
    _userId.dispose();
    _pairing.dispose();
    _scene.dispose();
    super.dispose();
  }
}
