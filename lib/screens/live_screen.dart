import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/config.dart';
import '../models/pose_result.dart';
import '../services/frame_encoder.dart';
import '../services/ws_service.dart';
import '../widgets/skeleton_painter.dart';

/// Live camera preview with the pose skeleton returned by the PC server.
class LiveScreen extends StatefulWidget {
  const LiveScreen({super.key});

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> with WidgetsBindingObserver {
  CameraController? _camera;
  final WsService _ws = WsService();
  StreamSubscription<WsStatus>? _statusSubscription;
  StreamSubscription<PoseResult>? _resultSubscription;

  PoseResult? _pose;
  WsStatus _status = WsStatus.disconnected;
  String? _error;
  bool _loading = true;
  bool _streaming = false;
  bool _encoding = false;
  int _rotationDegrees = 0;
  int _lastFrameMs = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      if (!_supportsCameraStreaming) {
        await _fail(
          'Live pose streaming requires an Android or iOS device with a camera. '
          'It cannot run on Windows desktop or the web.',
        );
        return;
      }

      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        await _fail('No camera was found on this device.');
        return;
      }

      final camera = cameras.firstWhere(
        (description) => description.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        camera,
        ResolutionPreset.medium,
        enableAudio: false,
        // YUV420 is the only stream format CameraX reliably supports.
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      if (!mounted) {
        unawaited(controller.dispose());
        return;
      }

      _rotationDegrees = camera.sensorOrientation;
      _camera = controller;

      await _statusSubscription?.cancel();
      await _resultSubscription?.cancel();

      _statusSubscription = _ws.status.listen((status) {
        if (!mounted) return;
        setState(() => _status = status);
      });
      _resultSubscription = _ws.results.listen((pose) {
        if (!mounted) return;
        setState(() => _pose = pose);
      });
      _ws.connect(AppConfig.wsUrl);

      await controller.startImageStream(_onFrame);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _streaming = true;
      });
    } on CameraException catch (error) {
      await _fail(_describeCameraError(error));
    } catch (error) {
      await _fail('Could not start live streaming: $error');
    }
  }

  void _onFrame(CameraImage image) {
    if (!mounted || _encoding || !_ws.canSend) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastFrameMs < AppConfig.frameIntervalMs) return;
    _lastFrameMs = now;

    _encoding = true;
    unawaited(_encodeAndSend(image));
  }

  Future<void> _encodeAndSend(CameraImage image) async {
    try {
      final jpeg = await encodeFrameToJpeg(
        image,
        rotationDegrees: _rotationDegrees,
      );
      if (jpeg != null && mounted) _ws.sendFrame(jpeg);
    } finally {
      _encoding = false;
    }
  }

  Future<void> _fail(String message) async {
    final controller = _camera;
    _camera = null;
    if (controller != null) {
      await controller.dispose();
    }
    if (!mounted) return;
    setState(() {
      _error = message;
      _pose = null;
      _loading = false;
      _streaming = false;
      _status = WsStatus.disconnected;
    });
  }

  void _retry() {
    setState(() {
      _error = null;
      _loading = true;
      _pose = null;
    });
    unawaited(_initialize());
  }

  String _describeCameraError(CameraException error) {
    switch (error.code) {
      case 'CameraAccessDenied':
      case 'CameraAccessDeniedWithoutPrompt':
      case 'CameraAccessRestricted':
        return 'Camera permission was denied. Grant it in the system settings '
            'and try again.';
      case 'cameraNotFound':
        return 'No usable camera was found on this device.';
      default:
        return 'Camera error (${error.code}): ${error.description ?? 'unknown'}';
    }
  }

  bool get _supportsCameraStreaming =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _camera;
    if (controller == null || !controller.value.isInitialized) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_streaming) {
        _streaming = false;
        unawaited(controller.stopImageStream().catchError((Object _) {}));
      }
    } else if (state == AppLifecycleState.resumed) {
      if (!_streaming) {
        _streaming = true;
        unawaited(
          controller.startImageStream(_onFrame).catchError((Object _) {}),
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    final statusSubscription = _statusSubscription;
    if (statusSubscription != null) unawaited(statusSubscription.cancel());

    final resultSubscription = _resultSubscription;
    if (resultSubscription != null) unawaited(resultSubscription.cancel());

    _ws.close();

    final controller = _camera;
    _camera = null;
    if (controller != null) {
      unawaited(controller.stopImageStream().catchError((Object _) {}));
      unawaited(controller.dispose());
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(child: _buildBody()),
    );
  }

  Widget _buildBody() {
    final error = _error;
    if (error != null) {
      return _ErrorView(message: error, onRetry: _retry);
    }

    final camera = _camera;
    if (_loading || camera == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final rawRatio = camera.value.aspectRatio;
    final previewRatio = rawRatio >= 1 ? 1 / rawRatio : rawRatio;

    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: AspectRatio(
            aspectRatio: previewRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CameraPreview(camera),
                IgnorePointer(
                  child: CustomPaint(painter: SkeletonPainter(_pose)),
                ),
              ],
            ),
          ),
        ),
        Positioned(top: 12, left: 12, child: _StatusChip(status: _status)),
        Positioned(
          left: 12,
          right: 12,
          bottom: 34,
          child: _CoachHud(pose: _pose),
        ),
        const Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Text(
            AppConfig.wsUrl,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final WsStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      WsStatus.connected => ('Connected', Colors.greenAccent),
      WsStatus.connecting => ('Connecting…', Colors.orangeAccent),
      WsStatus.disconnected => ('Disconnected', Colors.redAccent),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// Rep count, phase, joint angle and coaching cue from the PC server.
class _CoachHud extends StatelessWidget {
  const _CoachHud({required this.pose});

  final PoseResult? pose;

  @override
  Widget build(BuildContext context) {
    final result = pose;
    if (result == null || result.isEmpty || !result.hasCoaching) {
      return const SizedBox.shrink();
    }

    final joint = result.primaryJoint;
    final angle = joint == null ? null : result.angleFor(joint);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  result.displayExercise.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              Text(
                '${result.reps}',
                style: const TextStyle(
                  color: Color(0xFF69F0AE),
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
              const SizedBox(width: 4),
              const Text(
                'reps',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _PhaseChip(phase: result.phase),
              if (angle != null) ...[
                const SizedBox(width: 8),
                Text(
                  '${joint!.toUpperCase()} ${angle.round()}°',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ],
          ),
          if (result.feedback.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              result.feedback,
              style: const TextStyle(
                color: Colors.amberAccent,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PhaseChip extends StatelessWidget {
  const _PhaseChip({required this.phase});

  final String phase;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (phase) {
      'up' => ('UP', Colors.greenAccent),
      'down' => ('DOWN', Colors.orangeAccent),
      'transition' => ('MOVING', Colors.lightBlueAccent),
      _ => ('—', Colors.white38),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam_off, size: 48, color: Colors.white54),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
