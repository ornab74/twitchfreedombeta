import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

/// Preview capability is independent of encoder and live output capability.
final class StudioCamera extends ChangeNotifier {
  CameraController? _controller;
  List<CameraDescription> _devices = <CameraDescription>[];
  bool _busy = false;
  bool _disposed = false;
  String? _error;
  int _generation = 0;
  CameraController? get controller => _controller;
  bool get available => Platform.isAndroid || Platform.isIOS;
  bool get ready => _controller?.value.isInitialized ?? false;
  bool get busy => _busy;
  String? get error => _error;
  bool get canSwitch => _devices.length > 1;
  Future<void> initialize({
    CameraLensDirection lens = CameraLensDirection.back,
  }) async {
    if (!available || _busy || _disposed) return;
    final generation = ++_generation;
    _busy = true;
    _error = null;
    notifyListeners();
    CameraController? next;
    try {
      _devices = await availableCameras();
      if (_devices.isEmpty) throw StateError('No camera available.');
      final selected = _devices.firstWhere(
        (d) => d.lensDirection == lens,
        orElse: () => _devices.first,
      );
      await _controller?.dispose();
      _controller = null;
      next = CameraController(
        selected,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await next.initialize();
      if (_disposed || generation != _generation) {
        await next.dispose();
        return;
      }
      _controller = next;
    } catch (_) {
      await next?.dispose();
      _error =
          'Camera access unavailable. Check system permissions and device use.';
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> switchCamera() async {
    final front =
        _controller?.description.lensDirection == CameraLensDirection.front;
    await initialize(
      lens: front ? CameraLensDirection.back : CameraLensDirection.front,
    );
  }

  Future<void> release() async {
    ++_generation;
    final current = _controller;
    _controller = null;
    await current?.dispose();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    final current = _controller;
    if (current != null) unawaited(current.dispose());
    _controller = null;
    super.dispose();
  }
}
