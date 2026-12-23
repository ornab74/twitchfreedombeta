import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../studio/studio_controller.dart';
import '../studio/studio_health.dart';
import '../studio/studio_models.dart';

final class StudioScreen extends StatefulWidget {
  const StudioScreen({
    super.key,
    required this.controller,
    this.chat = const <ChatMessage>[],
    required this.onViewMode,
    this.onRemoteControl,
    this.onSettings,
  });
  final StudioController controller;
  final List<ChatMessage> chat;
  final VoidCallback onViewMode;
  final VoidCallback? onRemoteControl;
  final VoidCallback? onSettings;
  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

final class _StudioScreenState extends State<StudioScreen>
    with WidgetsBindingObserver {
  int _tab = 0;
  double? _gainPreview;
  StudioController get studio => widget.controller;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_perform(studio.initialize));
    studio.updateChat(widget.chat);
  }

  @override
  void didUpdateWidget(covariant StudioScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    studio.updateChat(widget.chat);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive &&
        (Platform.isIOS || Platform.isAndroid)) {
      unawaited(studio.suspendCapture());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      final message = error is FormatException
          ? error.message
          : error is StateError
          ? error.message
          : 'The operation could not be completed. Check settings and connection.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: studio,
    builder: (context, _) => Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) {
            // Window managers can transiently shrink a surface below the toolbar
            // minimum. Preserve a reachable exit/stop instead of overflowing it.
            if (viewport.maxWidth < 320 || viewport.maxHeight < 180) {
              return Center(
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Text('Freedom Studio'),
                      Wrap(
                        spacing: 8,
                        children: <Widget>[
                          TextButton(
                            onPressed: widget.onViewMode,
                            child: const Text('Viewing mode'),
                          ),
                          if (studio.broadcasting ||
                              studio.phase == StudioPhase.connecting)
                            TextButton(
                              onPressed: () => _perform(() => studio.stop()),
                              child: const Text('Stop output'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }
            return Column(
              children: <Widget>[
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: viewport.maxHeight * 0.45,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      children: <Widget>[
                        _header(context),
                        if (studio.error != null)
                          MaterialBanner(
                            content: Text(studio.error!),
                            actions: <Widget>[
                              TextButton(
                                onPressed: studio.clearError,
                                child: const Text('Dismiss'),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SegmentedButton<int>(
                    segments: const <ButtonSegment<int>>[
                      ButtonSegment(
                        value: 0,
                        label: Text('Stage'),
                        icon: Icon(Icons.dashboard_outlined),
                      ),
                      ButtonSegment(
                        value: 1,
                        label: Text('Outputs'),
                        icon: Icon(Icons.cell_tower),
                      ),
                      ButtonSegment(
                        value: 2,
                        label: Text('Health'),
                        icon: Icon(Icons.monitor_heart_outlined),
                      ),
                      ButtonSegment(
                        value: 3,
                        label: Text('Settings'),
                        icon: Icon(Icons.tune),
                      ),
                    ],
                    selected: <int>{_tab},
                    onSelectionChanged: (value) =>
                        setState(() => _tab = value.first),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      if (_tab == 0) {
                        return _stage(context, constraints.maxWidth);
                      }
                      return SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1000),
                            child: switch (_tab) {
                              1 => _outputs(context),
                              2 => _health(context),
                              _ => _settings(context),
                            },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
  Widget _header(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = studio.phase == StudioPhase.sending;
    final cloud = studio.settings.topology == StudioTopology.cloud;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 16,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.auto_awesome_mosaic,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'FREEDOM STUDIO',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.8,
                        ),
                      ),
                      Text(
                        cloud
                            ? 'Cloud orchestra · up to five feeds'
                            : 'Local studio · up to two outputs',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Chip(
            avatar: Icon(
              Icons.circle,
              size: 10,
              color: studio.cloudLive || active
                  ? Colors.redAccent
                  : scheme.outline,
            ),
            label: Text(
              studio.cloudLive
                  ? 'CLOUD LIVE'
                  : active
                  ? (cloud ? 'FEED SENDING' : 'OUTPUT SENDING')
                  : studio.phase == StudioPhase.connecting
                  ? 'CONNECTING'
                  : 'OFFLINE',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
            ),
          ),
          if (studio.batteryPercent != null)
            Chip(
              avatar: Icon(
                studio.charging
                    ? Icons.battery_charging_full
                    : Icons.battery_std,
                size: 18,
              ),
              label: Text('${studio.batteryPercent}%'),
            ),
          if (active) Text(_duration(studio.elapsed)),
          if (widget.onRemoteControl != null)
            IconButton(
              onPressed: widget.onRemoteControl,
              icon: const Icon(Icons.phonelink_lock),
              tooltip: 'Secure phone control',
            ),
          if (widget.onSettings != null)
            IconButton(
              onPressed: widget.onSettings,
              icon: const Icon(Icons.record_voice_over),
              tooltip: 'Voice and app settings',
            ),
          OutlinedButton.icon(
            onPressed: widget.onViewMode,
            icon: const Icon(Icons.play_circle_outline),
            label: const Text('Viewing mode'),
          ),
          FilledButton.icon(
            onPressed: studio.phase == StudioPhase.connecting
                ? () => _perform(() => studio.stop())
                : studio.busy
                ? null
                : () => _perform(
                    studio.broadcasting ? () => studio.stop() : studio.start,
                  ),
            style: FilledButton.styleFrom(
              backgroundColor: studio.broadcasting ? Colors.redAccent : null,
            ),
            icon: Icon(
              studio.broadcasting ? Icons.stop_circle_outlined : Icons.sensors,
            ),
            label: Text(
              studio.phase == StudioPhase.connecting
                  ? 'Cancel connection'
                  : studio.busy
                  ? 'Working…'
                  : studio.broadcasting
                  ? 'Stop output'
                  : 'Start broadcast',
            ),
          ),
        ],
      ),
    );
  }

  Widget _stage(BuildContext context, double width) {
    final middle = Column(
      children: <Widget>[
        _canvas(context),
        const SizedBox(height: 14),
        _mixer(context),
        const SizedBox(height: 14),
        _feedPanel(context),
      ],
    );
    if (width >= 1150) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 218,
              child: SingleChildScrollView(child: _scenes(context)),
            ),
            const SizedBox(width: 14),
            Expanded(child: SingleChildScrollView(child: middle)),
            const SizedBox(width: 14),
            SizedBox(
              width: 300,
              child: SingleChildScrollView(child: _layers(context)),
            ),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        children: <Widget>[
          middle,
          const SizedBox(height: 14),
          _scenes(context),
          const SizedBox(height: 14),
          _layers(context),
        ],
      ),
    );
  }

  Widget _card(
    BuildContext context, {
    required String title,
    String? subtitle,
    required Widget child,
    Widget? action,
  }) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(
        color: Theme.of(
          context,
        ).colorScheme.outlineVariant.withValues(alpha: 0.65),
      ),
    ),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ?action,
            ],
          ),
          if (subtitle != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 16),
          child,
        ],
      ),
    ),
  );
  Widget _canvas(BuildContext context) {
    final scene = studio.settings.activeScene;
    return _card(
      context,
      title: scene.name,
      subtitle: studio.settings.topology == StudioTopology.cloud
          ? (scene.complete
                ? 'Scene layout preview. Remote video previews are not connected here.'
                : 'Scene draft: select the required feeds to apply this layout.')
          : 'Local camera and overlay preview. Portrait crops the output to 9:16.',
      action: IconButton(
        onPressed: studio.camera.canSwitch
            ? () => _perform(studio.camera.switchCamera)
            : null,
        icon: const Icon(Icons.flip_camera_android_outlined),
        tooltip: 'Front / rear camera',
      ),
      child: Column(
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 560),
            child: AspectRatio(
              aspectRatio: scene.layout == StudioLayout.portrait
                  ? 9 / 16
                  : 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: <Color>[Color(0xFF172B35), Color(0xFF080D15)],
                        ),
                      ),
                    ),
                    _layoutPreview(context, scene),
                    for (final overlay in scene.overlays.where(
                      (o) => o.enabled,
                    ))
                      _overlay(context, overlay),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              if (studio.camera.available)
                OutlinedButton.icon(
                  onPressed: studio.camera.busy
                      ? null
                      : () => _perform(studio.camera.initialize),
                  icon: const Icon(Icons.videocam_outlined),
                  label: const Text('Camera preview'),
                ),
              for (final layout in StudioLayout.values)
                ChoiceChip(
                  avatar: Icon(_layoutIcon(layout), size: 16),
                  label: Text(
                    layout == StudioLayout.portrait
                        ? 'Portrait (local)'
                        : _layoutLabel(layout),
                  ),
                  selected: scene.layout == layout,
                  onSelected:
                      studio.settings.topology == StudioTopology.cloud &&
                          layout == StudioLayout.portrait
                      ? null
                      : (_) => _perform(
                          () => studio.updateScene(
                            scene.copyWith(layout: layout),
                          ),
                        ),
                ),
            ],
          ),
          if (scene.layout == StudioLayout.pictureInPicture) ...<Widget>[
            const SizedBox(height: 12),
            _insetControls(context, scene),
          ],
          if (!studio.canBroadcast)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                studio.capabilitySummary,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (studio.camera.error != null) Text(studio.camera.error!),
        ],
      ),
    );
  }

  Widget _layoutPreview(BuildContext context, StudioScene scene) {
    Widget slot(int index) {
      final matches = index < scene.sourceIds.length
          ? studio.feeds.where((f) => f.id == scene.sourceIds[index]).toList()
          : <StudioFeed>[];
      final feed = matches.isEmpty ? null : matches.first;
      if (index == 0 &&
          studio.camera.ready &&
          studio.camera.controller != null) {
        return CameraPreview(studio.camera.controller!);
      }
      return Container(
        margin: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  index == 0 ? Icons.videocam_outlined : Icons.phone_android,
                  color: Colors.white38,
                  size: 30,
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: Text(
                    feed?.name ??
                        (index == 0 ? 'Local camera' : 'Source ${index + 1}'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
                if (index == 0 && !studio.camera.available)
                  const Flexible(
                    child: Text(
                      'Capture starts with broadcast',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white38, fontSize: 10),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return switch (scene.layout) {
      StudioLayout.single || StudioLayout.portrait => slot(0),
      StudioLayout.split => Row(
        children: <Widget>[
          Expanded(child: slot(0)),
          Expanded(child: slot(1)),
        ],
      ),
      StudioLayout.grid => Column(
        children: <Widget>[
          Expanded(
            child: Row(
              children: <Widget>[
                Expanded(child: slot(0)),
                Expanded(child: slot(1)),
              ],
            ),
          ),
          Expanded(
            child: Row(
              children: <Widget>[
                Expanded(child: slot(2)),
                Expanded(child: slot(3)),
                Expanded(child: slot(4)),
              ],
            ),
          ),
        ],
      ),
      StudioLayout.pictureInPicture => LayoutBuilder(
        builder: (context, box) => Stack(
          children: <Widget>[
            Positioned.fill(child: slot(0)),
            Positioned(
              left: scene.inset.x * box.maxWidth,
              top: scene.inset.y * box.maxHeight,
              width: scene.inset.width * box.maxWidth,
              height: scene.inset.height * box.maxHeight,
              child: slot(1),
            ),
          ],
        ),
      ),
    };
  }

  Widget _insetControls(
    BuildContext context,
    StudioScene scene,
  ) => ExpansionTile(
    title: const Text('Rear camera + selfie inset'),
    subtitle: const Text('Position, size, and background removal'),
    children: <Widget>[
      const Padding(
        padding: EdgeInsets.all(8),
        child: Text(
          'Select the main feed first and selfie feed second. Cloud composition supports two devices. '
          'Simultaneous front/rear capture on one phone and automatic person segmentation need native adapters.',
        ),
      ),
      _insetSlider(
        'Horizontal',
        scene.inset.x,
        0,
        1 - scene.inset.width,
        (v) => studio.updateScene(
          scene.copyWith(inset: scene.inset.copyWith(x: v)),
        ),
      ),
      _insetSlider(
        'Vertical',
        scene.inset.y,
        0,
        1 - scene.inset.height,
        (v) => studio.updateScene(
          scene.copyWith(inset: scene.inset.copyWith(y: v)),
        ),
      ),
      _insetSlider(
        'Width',
        scene.inset.width,
        0.1,
        0.8,
        (v) => studio.updateScene(
          scene.copyWith(inset: scene.inset.copyWith(width: v)),
        ),
      ),
      _insetSlider(
        'Height',
        scene.inset.height,
        0.1,
        0.8,
        (v) => studio.updateScene(
          scene.copyWith(inset: scene.inset.copyWith(height: v)),
        ),
      ),
      SwitchListTile(
        title: const Text('Remove green background'),
        subtitle: const Text(
          'Actual cloud chroma key. Use a green screen behind the selfie camera.',
        ),
        value: scene.inset.background == InsetBackground.chromaKey,
        onChanged: studio.settings.topology != StudioTopology.cloud
            ? null
            : (v) => _perform(
                () => studio.updateScene(
                  scene.copyWith(
                    inset: scene.inset.copyWith(
                      background: v
                          ? InsetBackground.chromaKey
                          : InsetBackground.off,
                    ),
                  ),
                ),
              ),
      ),
    ],
  );
  Widget _insetSlider(
    String title,
    double value,
    double min,
    double max,
    Future<void> Function(double) save,
  ) {
    var selected = value.clamp(min, max).toDouble();
    return StatefulBuilder(
      builder: (context, update) {
        return Row(
          children: <Widget>[
            SizedBox(width: 80, child: Text(title)),
            Expanded(
              child: Slider(
                min: min,
                max: max > min ? max : min + 0.01,
                value: selected,
                onChanged: (v) => update(() => selected = v),
                onChangeEnd: (v) => _perform(() => save(v)),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _overlay(BuildContext context, StudioOverlay overlay) {
    final alignment = switch (overlay.kind) {
      OverlayKind.lowerThird => Alignment.bottomLeft,
      OverlayKind.chat => Alignment.bottomRight,
      OverlayKind.status => Alignment.topRight,
      OverlayKind.title => Alignment.topLeft,
    };
    final text = overlay.kind == OverlayKind.chat
        ? widget.chat.reversed
              .take(3)
              .toList()
              .reversed
              .map((m) => '${m.user}: ${m.text}')
              .join('\n')
        : overlay.kind == OverlayKind.status
        ? (studio.phase == StudioPhase.sending ? 'SENDING' : 'PREVIEW')
        : overlay.text;
    if (text.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: alignment,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: overlay.opacity),
          borderRadius: BorderRadius.circular(8),
          border: Border(
            left: BorderSide(color: Color(overlay.accentArgb), width: 3),
          ),
        ),
        child: Text(
          text,
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _scenes(BuildContext context) => _card(
    context,
    title: 'Scenes',
    subtitle: 'Switch the stage arrangement',
    child: Column(
      children: <Widget>[
        for (final scene in studio.settings.scenes)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              dense: true,
              selected: scene.id == studio.settings.activeSceneId,
              selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              leading: Icon(_layoutIcon(scene.layout)),
              title: Text(scene.name),
              subtitle: Text(
                scene.layout == StudioLayout.portrait
                    ? 'Local output only'
                    : _layoutLabel(scene.layout),
              ),
              onTap:
                  studio.settings.topology == StudioTopology.cloud &&
                      scene.layout == StudioLayout.portrait
                  ? null
                  : () => _perform(
                      () => studio.selectScene(scene.id, allowDraft: true),
                    ),
            ),
          ),
      ],
    ),
  );
  Widget _mixer(BuildContext context) => _card(
    context,
    title: 'Audio desk',
    subtitle:
        'Desktop uses the selected system microphone. Cloud program audio uses the first selected feed; muting it does not stop source audio capture.',
    child: Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton.filledTonal(
              onPressed: () =>
                  _perform(() => studio.setMute(!studio.settings.muted)),
              icon: Icon(studio.settings.muted ? Icons.mic_off : Icons.mic),
              tooltip: 'Toggle program audio mute',
            ),
            Expanded(
              child: Slider(
                value: _gainPreview ?? studio.settings.gainDb,
                min: -30,
                max: 6,
                divisions: 72,
                label:
                    '${(_gainPreview ?? studio.settings.gainDb).toStringAsFixed(1)} dB',
                onChanged: (v) => setState(() => _gainPreview = v),
                onChangeEnd: (v) {
                  setState(() => _gainPreview = null);
                  unawaited(_perform(() => studio.setGain(v)));
                },
              ),
            ),
            Text(
              '${(_gainPreview ?? studio.settings.gainDb).toStringAsFixed(1)} dB',
            ),
          ],
        ),
        if (studio.settings.monitorEnabled) ...<Widget>[
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: ((studio.health.rmsDb + 60) / 60).clamp(0, 1).toDouble(),
            minHeight: 8,
            borderRadius: BorderRadius.circular(5),
          ),
          const SizedBox(height: 6),
          Text(
            'RMS ${studio.health.rmsDb.toStringAsFixed(1)} dBFS · peak ${studio.health.peakDb.toStringAsFixed(1)} dBFS',
          ),
        ],
        const SizedBox(height: 8),
        Text(
          'Manual gain and local scene changes reconnect the encoder. '
          'Automatic normalization runs continuously when enabled.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
  Widget _layers(BuildContext context) => _card(
    context,
    title: 'Overlay layers',
    subtitle: 'Native text rendering. No HTML or script execution.',
    child: Column(
      children: <Widget>[
        for (final overlay in studio.settings.activeScene.overlays)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Switch(
              value: overlay.enabled,
              onChanged: (v) =>
                  _perform(() => _updateOverlay(overlay.copyWith(enabled: v))),
            ),
            title: Text(_overlayLabel(overlay.kind)),
            subtitle: Text(
              overlay.kind == OverlayKind.chat
                  ? 'Latest chat messages'
                  : overlay.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit overlay',
              onPressed: () => _editOverlay(overlay),
            ),
          ),
        OutlinedButton.icon(
          onPressed: () async {
            final scene = studio.settings.activeScene;
            if (scene.overlays.length >= 8) return;
            await _perform(
              () => studio.updateScene(
                scene.copyWith(
                  overlays: <StudioOverlay>[
                    ...scene.overlays,
                    StudioOverlay(
                      id: 'layer-${DateTime.now().microsecondsSinceEpoch}',
                      kind: OverlayKind.title,
                      text: 'New title',
                    ),
                  ],
                ),
              ),
            );
          },
          icon: const Icon(Icons.add),
          label: const Text('Add title'),
        ),
        const SizedBox(height: 8),
        const Text(
          'Desktop overlays are burned into the outgoing feed. '
          'Chat overlays update live with a bounded message window.',
          style: TextStyle(fontSize: 11),
        ),
      ],
    ),
  );
  Future<void> _updateOverlay(StudioOverlay overlay) async {
    final scene = studio.settings.activeScene;
    await studio.updateScene(
      scene.copyWith(
        overlays: scene.overlays
            .map((o) => o.id == overlay.id ? overlay : o)
            .toList(),
      ),
    );
  }

  Future<void> _editOverlay(StudioOverlay overlay) async {
    final text = TextEditingController(text: overlay.text);
    var opacity = overlay.opacity;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(_overlayLabel(overlay.kind)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: text,
                  maxLength: 400,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Text'),
                ),
                const Text('Background opacity'),
                Slider(
                  value: opacity,
                  min: 0.1,
                  max: 1,
                  onChanged: (v) => update(() => opacity = v),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = text.text;
                Navigator.pop(context);
                unawaited(
                  _perform(
                    () => _updateOverlay(
                      overlay.copyWith(text: value, opacity: opacity),
                    ),
                  ),
                );
              },
              child: const Text('Save layer'),
            ),
          ],
        ),
      ),
    );
    text.dispose();
  }

  Widget _feedPanel(BuildContext context) => _card(
    context,
    title: 'Stream management',
    subtitle: studio.settings.topology == StudioTopology.cloud
        ? 'Select up to ${studio.settings.activeScene.sourceLimit} feeds. First is main; second is the inset.'
        : 'Connect a cloud studio to coordinate multiple devices.',
    action: studio.settings.topology == StudioTopology.cloud
        ? IconButton(
            onPressed: () => _perform(studio.refreshCloud),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh feeds',
          )
        : null,
    child: studio.feeds.isEmpty
        ? const Text('No cloud feeds registered.')
        : Column(
            children: <Widget>[
              for (final feed in studio.feeds)
                CheckboxListTile(
                  dense: true,
                  value: studio.settings.activeScene.sourceIds.contains(
                    feed.id,
                  ),
                  title: Text(feed.name),
                  subtitle: Text(
                    feed.connected ? 'Connected' : 'Registered · not connected',
                  ),
                  secondary: Icon(
                    feed.connected ? Icons.sensors : Icons.phone_android,
                  ),
                  onChanged: (v) {
                    final scene = studio.settings.activeScene;
                    final sources = <String>[...scene.sourceIds]
                      ..remove(feed.id);
                    if (v == true && sources.length < scene.sourceLimit) {
                      sources.add(feed.id);
                    }
                    unawaited(
                      _perform(
                        () => studio.updateScene(
                          scene.copyWith(sourceIds: sources),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
  );
  Widget _outputs(BuildContext context) => Column(
    children: <Widget>[
      _card(
        context,
        title: 'Broadcast topology',
        subtitle:
            'Solo/dual needs no relay cloud. Cloud mode composes multiple incoming feeds.',
        child: SegmentedButton<StudioTopology>(
          segments: const <ButtonSegment<StudioTopology>>[
            ButtonSegment(
              value: StudioTopology.local,
              label: Text('Solo / dual'),
              icon: Icon(Icons.devices),
            ),
            ButtonSegment(
              value: StudioTopology.cloud,
              label: Text('Cloud orchestra'),
              icon: Icon(Icons.cloud_outlined),
            ),
          ],
          selected: <StudioTopology>{studio.settings.topology},
          onSelectionChanged: studio.broadcasting
              ? null
              : (v) => _perform(
                  () => studio.saveSettings(
                    studio.settings.copyWith(
                      topology: v.first,
                      activeSceneId:
                          v.first == StudioTopology.cloud &&
                              studio.settings.activeScene.layout ==
                                  StudioLayout.portrait
                          ? 'main'
                          : studio.settings.activeSceneId,
                    ),
                  ),
                ),
        ),
      ),
      const SizedBox(height: 16),
      _card(
        context,
        title: 'Output destinations',
        subtitle:
            'Server URL and key are stored as AES-GCM encrypted vault records.',
        action: IconButton(
          onPressed: () => _addDestination(),
          icon: const Icon(Icons.add),
          tooltip: 'Add output',
        ),
        child: studio.settings.destinations.isEmpty
            ? const Text(
                'Add Twitch, YouTube, TikTok, LinkedIn, Facebook, or a custom RTMPS server.',
              )
            : Column(
                children: <Widget>[
                  for (final destination in studio.settings.destinations)
                    ListTile(
                      leading: const Icon(Icons.cell_tower),
                      title: Text(destination.name),
                      subtitle: Text(
                        '${destination.platform} · ${Uri.tryParse(destination.url)?.host ?? ''}',
                      ),
                      trailing: IconButton(
                        onPressed: studio.broadcasting
                            ? null
                            : () => _perform(
                                () => studio.saveSettings(
                                  studio.settings.copyWith(
                                    destinations: studio.settings.destinations
                                        .where((d) => d.id != destination.id)
                                        .toList(),
                                  ),
                                ),
                              ),
                        tooltip: 'Remove destination',
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                ],
              ),
      ),
      if (studio.settings.topology == StudioTopology.cloud) ...<Widget>[
        const SizedBox(height: 16),
        _card(
          context,
          title: 'Private cloud studio',
          subtitle:
              'HTTPS control and WSS feed ingest. Register a device with a one-hour publishing token.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                studio.settings.cloudBaseUrl.isEmpty
                    ? 'No cloud instance connected.'
                    : studio.settings.cloudBaseUrl,
              ),
              if (studio.settings.cloudStreamId.isNotEmpty)
                SelectableText('Stream: ${studio.settings.cloudStreamId}'),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: studio.broadcasting ? null : _connectCloud,
                icon: const Icon(Icons.link),
                label: const Text('Connect / register device'),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: () => _perform(studio.startCloudOutput),
                    child: const Text('Start cloud output'),
                  ),
                  OutlinedButton(
                    onPressed: () => _perform(() => studio.stop()),
                    child: const Text('Stop cloud output'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ],
  );
  Future<void> _addDestination() async {
    final name = TextEditingController();
    final url = TextEditingController();
    final key = TextEditingController();
    var platform = 'twitch';
    String? error;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Add destination'),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: platform,
                    decoration: const InputDecoration(labelText: 'Platform'),
                    items:
                        <String>[
                              'twitch',
                              'youtube',
                              'tiktok',
                              'linkedin',
                              'facebook',
                              'custom',
                            ]
                            .map(
                              (p) => DropdownMenuItem(value: p, child: Text(p)),
                            )
                            .toList(),
                    onChanged: (p) => update(() => platform = p!),
                  ),
                  TextField(
                    controller: name,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'Display name',
                    ),
                  ),
                  TextField(
                    controller: url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'RTMPS server URL',
                      hintText: 'rtmps://ingest.example.com/live',
                    ),
                  ),
                  TextField(
                    controller: key,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(labelText: 'Stream key'),
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final limit = studio.settings.topology == StudioTopology.local
                    ? 2
                    : 10;
                if (studio.settings.destinations.length >= limit) {
                  update(
                    () => error = 'This mode supports at most $limit outputs.',
                  );
                  return;
                }
                final destination = StreamDestination(
                  id: 'output-${DateTime.now().microsecondsSinceEpoch}',
                  name: name.text.trim().isEmpty ? platform : name.text.trim(),
                  platform: platform,
                  url: url.text.trim(),
                  streamKey: key.text.trim(),
                );
                try {
                  destination.publishUri(
                    allowInsecure: studio.settings.allowInsecureRtmp,
                  );
                  await studio.saveSettings(
                    studio.settings.copyWith(
                      destinations: <StreamDestination>[
                        ...studio.settings.destinations,
                        destination,
                      ],
                    ),
                  );
                  if (context.mounted) Navigator.pop(context);
                } catch (e) {
                  if (context.mounted) {
                    update(
                      () => error = e is FormatException
                          ? e.message
                          : 'Could not save destination.',
                    );
                  }
                }
              },
              child: const Text('Save encrypted'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    url.dispose();
    key.dispose();
  }

  Future<void> _connectCloud() async {
    final url = TextEditingController(text: studio.settings.cloudBaseUrl);
    final token = TextEditingController(text: studio.settings.cloudOwnerToken);
    final streamName = TextEditingController(text: 'My live studio');
    final streamId = TextEditingController(text: studio.settings.cloudStreamId);
    final device = TextEditingController(text: Platform.localHostname);
    var saving = false;
    var registerPublisher = studio.canBroadcast;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Connect cloud studio'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextField(
                    controller: url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'HTTPS origin',
                      hintText: 'https://studio.example.com',
                    ),
                  ),
                  TextField(
                    controller: token,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Owner / management access token',
                    ),
                  ),
                  TextField(
                    controller: streamId,
                    decoration: const InputDecoration(
                      labelText: 'Existing stream ID (blank creates a stream)',
                    ),
                  ),
                  TextField(
                    controller: streamName,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: 'Stream name'),
                  ),
                  TextField(
                    controller: device,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'This device name',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    value: registerPublisher,
                    onChanged: saving
                        ? null
                        : (value) => update(() => registerPublisher = value),
                    title: const Text(
                      'Register this device as a feed publisher',
                    ),
                    subtitle: const Text(
                      'Requires owner credentials. Leave off to manage an existing stream with a controller token.',
                    ),
                  ),
                  const Text(
                    'Credentials remain in your encrypted vault and HTTPS headers. Never paste them into chat.',
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      update(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        await studio.connectCloud(
                          baseUrl: url.text.trim(),
                          accessToken: token.text.trim(),
                          streamName: streamName.text.trim(),
                          deviceName: device.text.trim(),
                          streamId: streamId.text.trim(),
                          registerPublisher: registerPublisher,
                        );
                        if (context.mounted) Navigator.pop(context);
                      } catch (e) {
                        if (context.mounted) {
                          update(() {
                            saving = false;
                            error = e is FormatException
                                ? e.message
                                : 'Cloud registration failed. Check origin, token, and access.';
                          });
                        }
                      }
                    },
              child: Text(saving ? 'Connecting…' : 'Register securely'),
            ),
          ],
        ),
      ),
    );
    url.dispose();
    token.dispose();
    streamName.dispose();
    streamId.dispose();
    device.dispose();
  }

  Widget _health(BuildContext context) => Column(
    children: <Widget>[
      _card(
        context,
        title: 'Local signal monitor',
        subtitle:
            'Opt-in signal checks for sustained silence, clipping, mute, and timestamp drift when timestamps are supplied.',
        child: Column(
          children: <Widget>[
            SwitchListTile(
              title: const Text('Monitor outgoing audio'),
              value: studio.settings.monitorEnabled,
              subtitle: const Text(
                'Uses encoder level metadata. No recordings or transcripts are retained.',
              ),
              onChanged: studio.broadcasting
                  ? null
                  : (v) => _perform(
                      () => studio.saveSettings(
                        studio.settings.copyWith(monitorEnabled: v),
                      ),
                    ),
            ),
            SwitchListTile(
              title: const Text('Automatically normalize levels'),
              value: studio.settings.autoGainEnabled,
              subtitle: const Text(
                'Continuous FFmpeg normalization: up to 2× amplification, noise threshold, and peak limiter. Adds latency.',
              ),
              onChanged: studio.broadcasting
                  ? null
                  : (v) => _perform(
                      () => studio.saveSettings(
                        studio.settings.copyWith(autoGainEnabled: v),
                      ),
                    ),
            ),
            const SizedBox(height: 12),
            if (!studio.settings.monitorEnabled)
              const Text('Signal monitoring is off.')
            else if (!studio.broadcasting)
              const Text('Start a desktop feed to receive audio telemetry.')
            else if (studio.health.issues.isEmpty)
              const ListTile(
                leading: Icon(Icons.check_circle_outline),
                title: Text('No active signal alerts'),
              )
            else
              for (final issue in studio.health.issues)
                ListTile(
                  leading: const Icon(Icons.warning_amber),
                  title: Text(switch (issue) {
                    StudioHealthIssue.muted => 'Microphone is muted',
                    StudioHealthIssue.silent => 'Sustained silence detected',
                    StudioHealthIssue.clipping => 'Audio peak is clipping',
                    StudioHealthIssue.timestampDrift =>
                      'Audio/video timestamp drift',
                    StudioHealthIssue.droppedFrames =>
                      'Frames are being dropped',
                  }),
                ),
            const SizedBox(height: 12),
            const Text(
              'Timestamp drift does not prove spoken words and lip movement are synchronized. '
              'Semantic audio/video review is a separate cloud model feature.',
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _card(
        context,
        title: 'Cloudflare Clef review',
        subtitle:
            'Optional audio/video similarity analysis with explicit upload consent.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Choose a short clip up to 4 MiB. Clef returns advisory probabilities for silence, clipping, and AV sync problems. It does not measure precise lip-sync delay.',
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: studio.settings.cloudStreamId.isEmpty
                  ? null
                  : _analyzeClip,
              icon: const Icon(Icons.video_file_outlined),
              label: const Text('Choose clip for analysis'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _card(
        context,
        title: 'Telemetry',
        child: Wrap(
          spacing: 24,
          runSpacing: 12,
          children: <Widget>[
            _metric(
              'Battery',
              studio.batteryPercent == null
                  ? 'Unavailable'
                  : '${studio.batteryPercent}%',
            ),
            _metric('Transport', studio.phase.name),
            _metric(
              'Feed uploaded',
              '${(studio.bytesSent / (1024 * 1024)).toStringAsFixed(1)} MiB',
            ),
            _metric(
              'Cloud output',
              studio.cloudLive ? 'Live' : 'Not confirmed',
            ),
          ],
        ),
      ),
    ],
  );
  Future<void> _analyzeClip() async {
    final file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[
        XTypeGroup(
          label: 'Audio or video clip',
          extensions: <String>['mp4', 'webm', 'wav', 'mp3'],
        ),
      ],
    );
    if (file == null || !mounted) return;
    final size = await file.length();
    if (!mounted) return;
    if (size <= 0 || size > 4 * 1024 * 1024) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a clip of at most 4 MiB.')),
      );
      return;
    }
    final mime = switch (file.name.split('.').last.toLowerCase()) {
      'mp4' => 'video/mp4',
      'webm' => 'video/webm',
      'wav' => 'audio/wav',
      'mp3' => 'audio/mpeg',
      _ => '',
    };
    var consent = false;
    var busy = false;
    String? error;
    Map<String, Object?>? result;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Review with Cloudflare Clef'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '${file.name} · ${(size / (1024 * 1024)).toStringAsFixed(2)} MiB',
                  ),
                  CheckboxListTile(
                    value: consent,
                    onChanged: busy
                        ? null
                        : (v) => update(() => consent = v == true),
                    title: const Text(
                      'Send this clip to my cloud instance and Cloudflare for analysis',
                    ),
                    subtitle: const Text(
                      'Media leaves this device. The app server uses memory only and does not retain the uploaded clip.',
                    ),
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (result != null) ...<Widget>[
                    const Divider(),
                    const Text(
                      'Advisory model scores',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    for (final entry
                        in (result!['probabilities'] is Map
                                ? Map<String, Object?>.from(
                                    result!['probabilities']!
                                        as Map<Object?, Object?>,
                                  )
                                : <String, Object?>{})
                            .entries)
                      ListTile(
                        title: Text(entry.key.replaceAll('_', ' ')),
                        trailing: Text(
                          entry.value is num
                              ? '${((entry.value! as num) * 100).toStringAsFixed(1)}%'
                              : 'Unavailable',
                        ),
                      ),
                    const Text(
                      'These are model similarities, not confirmed faults or precise AV offset. No stream setting is changed automatically.',
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: !consent || busy || result != null
                  ? null
                  : () async {
                      update(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        final bytes = await file.readAsBytes();
                        final analysis = await studio.analyzeClip(
                          bytes,
                          mime,
                          consented: consent,
                        );
                        if (context.mounted) {
                          update(() {
                            result = analysis;
                            busy = false;
                          });
                        }
                      } catch (e) {
                        if (context.mounted) {
                          update(() {
                            busy = false;
                            error = e is StateError
                                ? e.message
                                : e is FormatException
                                ? e.message
                                : 'Analysis failed. Check cloud credentials and model availability.';
                          });
                        }
                      }
                    },
              child: Text(busy ? 'Analyzing…' : 'Upload and analyze'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metric(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 4),
      Text(value, style: Theme.of(context).textTheme.titleLarge),
    ],
  );
  Widget _settings(BuildContext context) {
    final policy = BufferPolicy.forLatency(studio.settings.latency);
    return Column(
      children: <Widget>[
        _card(
          context,
          title: 'Buffering and resource use',
          subtitle:
              'Latency is bounded; a stalled cloud upload stops instead of accumulating unlimited media.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              DropdownButtonFormField<StudioLatency>(
                isExpanded: true,
                initialValue: studio.settings.latency,
                decoration: const InputDecoration(labelText: 'Latency profile'),
                items: StudioLatency.values
                    .map(
                      (v) => DropdownMenuItem(
                        value: v,
                        child: Text(
                          switch (v) {
                            StudioLatency.resilient => 'Resilient connection',
                            StudioLatency.balanced => 'Balanced',
                            StudioLatency.ultraLive => 'Ultra live',
                          },
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: studio.broadcasting
                    ? null
                    : (v) => _perform(
                        () => studio.saveSettings(
                          studio.settings.copyWith(latency: v),
                        ),
                      ),
              ),
              const SizedBox(height: 16),
              Text(
                'Target ${policy.targetMs} ms · budget ${policy.maximumMs} ms · '
                '${policy.maximumBytes ~/ (1024 * 1024)} MiB maximum configured capture buffer',
              ),
              const SizedBox(height: 8),
              const Text(
                'Ultra live uses a smaller queue and more bitrate. '
                'CPU use, battery drain, heat, and sensitivity to packet loss increase. Platform delivery latency remains platform-dependent.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _card(
          context,
          title: 'Capture device',
          subtitle: studio.capabilitySummary,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                Platform.isLinux
                    ? studio.settings.capture.linuxDevice
                    : Platform.isMacOS
                    ? 'Camera ${studio.settings.capture.appleCameraIndex} · microphone ${studio.settings.capture.appleMicrophoneIndex}'
                    : Platform.isWindows
                    ? 'DirectShow device names'
                    : 'System front / rear camera',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: studio.broadcasting ? null : _captureSettings,
                icon: const Icon(Icons.videocam_outlined),
                label: const Text('Configure capture'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _card(
          context,
          title: 'Connection security',
          child: Column(
            children: <Widget>[
              const ListTile(
                leading: Icon(Icons.lock_outline),
                title: Text('Encrypted settings and keys'),
                subtitle: Text(
                  'Existing AES-256-GCM vault. Tokens are never included in stream URLs or chat commands.',
                ),
              ),
              SwitchListTile(
                title: const Text('Allow unencrypted RTMP destinations'),
                value: studio.settings.allowInsecureRtmp,
                subtitle: const Text(
                  'For endpoints that do not offer RTMPS. The destination leg can expose stream content and key.',
                ),
                onChanged: studio.broadcasting
                    ? null
                    : (v) => _perform(
                        () => studio.saveSettings(
                          studio.settings.copyWith(allowInsecureRtmp: v),
                        ),
                      ),
              ),
              const ListTile(
                leading: Icon(Icons.shield_outlined),
                title: Text('Cloudflared post-quantum tunnel'),
                subtitle: Text(
                  'Configured on your server. It protects the Cloudflare-to-origin leg; it does not certify every camera or platform connection.',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _captureSettings() async {
    final linux = TextEditingController(
      text: studio.settings.capture.linuxDevice,
    );
    final camera = TextEditingController(
      text: Platform.isMacOS
          ? '${studio.settings.capture.appleCameraIndex}'
          : studio.settings.capture.windowsCamera,
    );
    final microphone = TextEditingController(
      text: Platform.isMacOS
          ? '${studio.settings.capture.appleMicrophoneIndex}'
          : studio.settings.capture.windowsMicrophone,
    );
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Capture devices'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (Platform.isLinux)
                TextField(
                  controller: linux,
                  decoration: const InputDecoration(
                    labelText: 'Video device',
                    hintText: '/dev/video0',
                  ),
                ),
              if (Platform.isWindows || Platform.isMacOS) ...<Widget>[
                TextField(
                  controller: camera,
                  decoration: InputDecoration(
                    labelText: Platform.isMacOS
                        ? 'AVFoundation camera index'
                        : 'DirectShow camera name',
                  ),
                ),
                TextField(
                  controller: microphone,
                  decoration: InputDecoration(
                    labelText: Platform.isMacOS
                        ? 'AVFoundation microphone index'
                        : 'DirectShow microphone name',
                  ),
                ),
              ],
              if (Platform.isLinux)
                const Text(
                  'Audio uses the PulseAudio default microphone. Select it in your system audio settings.',
                ),
              if (Platform.isAndroid || Platform.isIOS)
                const Text(
                  'Use the front/rear camera button in Stage. Native broadcast encoding is not installed in this build.',
                ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final capture = DesktopCaptureSettings(
                linuxDevice: linux.text.trim(),
                appleCameraIndex: (int.tryParse(camera.text) ?? 0)
                    .clamp(0, 32)
                    .toInt(),
                appleMicrophoneIndex: (int.tryParse(microphone.text) ?? 0)
                    .clamp(0, 32)
                    .toInt(),
                windowsCamera: camera.text.trim(),
                windowsMicrophone: microphone.text.trim(),
              );
              Navigator.pop(context);
              unawaited(
                _perform(
                  () => studio.saveSettings(
                    studio.settings.copyWith(capture: capture),
                  ),
                ),
              );
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    linux.dispose();
    camera.dispose();
    microphone.dispose();
  }

  static IconData _layoutIcon(StudioLayout layout) => switch (layout) {
    StudioLayout.single => Icons.crop_landscape,
    StudioLayout.split => Icons.view_week_outlined,
    StudioLayout.grid => Icons.grid_view,
    StudioLayout.pictureInPicture => Icons.picture_in_picture_alt,
    StudioLayout.portrait => Icons.crop_portrait,
  };
  static String _layoutLabel(StudioLayout layout) => switch (layout) {
    StudioLayout.single => 'Single',
    StudioLayout.split => 'Split',
    StudioLayout.grid => 'Grid',
    StudioLayout.pictureInPicture => 'Selfie inset',
    StudioLayout.portrait => 'Portrait',
  };
  static String _overlayLabel(OverlayKind kind) => switch (kind) {
    OverlayKind.lowerThird => 'Lower third',
    OverlayKind.chat => 'Chat',
    OverlayKind.status => 'Live status',
    OverlayKind.title => 'Title',
  };
  static String _duration(Duration d) =>
      '${d.inHours.toString().padLeft(2, '0')}:'
      '${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
}
