import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/config.dart';
import '../models/correction_window.dart';
import '../models/pose_result.dart';
import '../models/session_stats.dart';
import '../services/frame_encoder.dart';
import '../services/tts_service.dart';
import '../services/ws_service.dart';
import '../widgets/skeleton_painter.dart';
import 'summary_screen.dart';

/// Live camera preview with the pose skeleton and coaching HUD.
class LiveScreen extends StatefulWidget {
  const LiveScreen({
    super.key,
    required this.exercise,
    required this.view,
    required this.serverUrl,
  });

  /// `auto` or one of the exercise keys understood by the server.
  final String exercise;

  /// `side`, `front` or `diagonal`.
  final String view;

  /// Full WebSocket endpoint, e.g. `ws://172.18.5.211:8001/ws`.
  final String serverUrl;

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> with WidgetsBindingObserver {
  CameraController? _camera;
  final WsService _ws = WsService();
  final TtsService _tts = TtsService();
  final CorrectionWindow _corrections = CorrectionWindow();
  StreamSubscription<WsStatus>? _statusSubscription;
  StreamSubscription<PoseResult>? _resultSubscription;

  late SessionStats _stats;
  PoseResult? _pose;
  WsStatus _status = WsStatus.disconnected;
  String? _error;
  bool _loading = true;
  bool _streaming = false;
  bool _encoding = false;
  bool _muted = false;
  int _rotationDegrees = 0;
  int _lastFrameMs = 0;
  int _lastRecordedRep = 0;
  Timer? _correctionTimer;

  @override
  void initState() {
    super.initState();
    _stats = SessionStats(exercise: widget.exercise, view: widget.view);
    _ws.onConnected = _sendConfig;
    WidgetsBinding.instance.addObserver(this);

    unawaited(
      _tts.init().then((_) {
        if (!mounted) return;
        setState(() => _muted = _tts.muted);
      }),
    );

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
      _resultSubscription = _ws.results.listen(_handlePose);
      _ws.connect(widget.serverUrl);

      await controller.startImageStream(_onFrame);
      unawaited(WakelockPlus.enable().catchError((Object _) {}));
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

  /// Re-sent after every (re)connect so the server keeps the session setup.
  void _sendConfig() {
    _ws.sendText(
      jsonEncode({
        'type': 'config',
        'exercise': widget.exercise,
        'view': widget.view,
      }),
    );
  }

  void _handlePose(PoseResult pose) {
    if (!mounted) return;

    final now = DateTime.now();
    _recordRep(pose, now);
    _tts.handlePose(pose, now: now);
    setState(() => _pose = pose);
  }

  void _recordRep(PoseResult pose, DateTime now) {
    final rep = pose.lastRep;
    if (rep == null || rep.rep <= 0 || rep.rep == _lastRecordedRep) return;

    _lastRecordedRep = rep.rep;
    _stats.recordRep(
      rep: rep.rep,
      score: pose.form?.score,
      romDeg: rep.romDeg,
      quality: rep.quality,
      corrections: pose.corrections,
    );

    _corrections.show(pose.corrections, now);
    _restartCorrectionTimer();
  }

  void _restartCorrectionTimer() {
    _correctionTimer?.cancel();
    if (_corrections.lines.isEmpty) return;

    _correctionTimer = Timer(
      _corrections.hold + const Duration(milliseconds: 50),
      () {
        if (mounted) setState(() {});
      },
    );
  }

  void _resetSession() {
    _ws.sendText(jsonEncode({'type': 'reset'}));
    _correctionTimer?.cancel();
    _corrections.clear();
    _tts.resetRepTracking();

    setState(() {
      _stats = SessionStats(exercise: widget.exercise, view: widget.view);
      _lastRecordedRep = 0;
      _pose = null;
    });
  }

  void _toggleMute() {
    final value = !_muted;
    setState(() => _muted = value);
    unawaited(_tts.setMuted(value));
  }

  void _stop() {
    _stats.finish();
    _correctionTimer?.cancel();
    unawaited(WakelockPlus.disable().catchError((Object _) {}));

    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => SummaryScreen(stats: _stats)),
    );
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
      unawaited(WakelockPlus.disable().catchError((Object _) {}));
    } else if (state == AppLifecycleState.resumed) {
      if (!_streaming) {
        _streaming = true;
        unawaited(
          controller.startImageStream(_onFrame).catchError((Object _) {}),
        );
      }
      unawaited(WakelockPlus.enable().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _correctionTimer?.cancel();

    final statusSubscription = _statusSubscription;
    if (statusSubscription != null) unawaited(statusSubscription.cancel());

    final resultSubscription = _resultSubscription;
    if (resultSubscription != null) unawaited(resultSubscription.cancel());

    _ws.close();
    unawaited(_tts.dispose());
    unawaited(WakelockPlus.disable().catchError((Object _) {}));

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

    final pose = _pose;
    final liveOk = pose?.liveOk;
    final alerts = pose?.liveAlerts ?? const <LiveAlert>[];
    final corrections = _corrections.linesAt(DateTime.now());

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
                  child: CustomPaint(painter: SkeletonPainter(pose)),
                ),
              ],
            ),
          ),
        ),
        if (liveOk != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: liveOk ? const Color(0xFF69F0AE) : Colors.redAccent,
                    width: 4,
                  ),
                ),
              ),
            ),
          ),
        if (alerts.isNotEmpty)
          Positioned(
            top: 58,
            left: 12,
            right: 12,
            child: _AlertBanner(alerts: alerts),
          ),
        Positioned(top: 12, left: 12, child: _StatusChip(status: _status)),
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CoachHud(
                pose: pose,
                corrections: corrections,
                autoExercise: widget.exercise == 'auto',
                muted: _muted,
                onToggleMute: _toggleMute,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _resetSession,
                      icon: const Icon(Icons.restart_alt, size: 18),
                      label: const Text('Reset'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _stop,
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.redAccent,
                      ),
                      icon: const Icon(Icons.stop, size: 18),
                      label: const Text('Stop'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                widget.serverUrl,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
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

/// Active posture alerts from `live_alerts`.
class _AlertBanner extends StatelessWidget {
  const _AlertBanner({required this.alerts});

  final List<LiveAlert> alerts;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: Colors.white,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              alerts.map((alert) => alert.text).join(' · '),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Exercise, reps, phase, angle, form score, last rep and corrections.
class _CoachHud extends StatelessWidget {
  const _CoachHud({
    required this.pose,
    required this.corrections,
    required this.autoExercise,
    required this.muted,
    required this.onToggleMute,
  });

  final PoseResult? pose;
  final List<String> corrections;
  final bool autoExercise;
  final bool muted;
  final VoidCallback onToggleMute;

  @override
  Widget build(BuildContext context) {
    final result = pose;

    if (result == null || !result.hasCoaching) {
      if (!autoExercise) return const SizedBox.shrink();

      return _Panel(
        child: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            const Text(
              'Detecting exercise…',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const Spacer(),
            _MuteButton(muted: muted, onPressed: onToggleMute),
          ],
        ),
      );
    }

    final joint = result.primaryJoint;
    final angle = joint == null ? null : result.angleFor(joint);
    final form = result.form;
    final lastRep = result.lastRep;
    final detecting =
        autoExercise &&
        !result.exerciseLocked &&
        (result.exercise.isEmpty || result.exercise == 'detecting');

    return _Panel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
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
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${result.reps}',
                          style: const TextStyle(
                            color: Color(0xFF69F0AE),
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            height: 1,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Padding(
                          padding: EdgeInsets.only(bottom: 2),
                          child: Text(
                            'reps',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (form != null) _ScoreGauge(form: form),
              const SizedBox(width: 6),
              _MuteButton(muted: muted, onPressed: onToggleMute),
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
              if (lastRep != null && lastRep.rep > 0) ...[
                const SizedBox(width: 8),
                Flexible(child: _LastRepBadge(rep: lastRep)),
              ],
            ],
          ),
          if (detecting) ...[
            const SizedBox(height: 6),
            const Text(
              'Detecting exercise…',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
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
          if (form == null) ...[
            const SizedBox(height: 6),
            const Text(
              'Do 2+ reps to get a score',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 400),
            child: corrections.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    key: ValueKey<String>(corrections.join('|')),
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final line in corrections)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.subdirectory_arrow_right,
                                size: 14,
                                color: Colors.orangeAccent,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  line,
                                  style: const TextStyle(
                                    color: Colors.orangeAccent,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: child,
    );
  }
}

class _MuteButton extends StatelessWidget {
  const _MuteButton({required this.muted, required this.onPressed});

  final bool muted;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      tooltip: muted ? 'Unmute coaching cues' : 'Mute coaching cues',
      icon: Icon(
        muted ? Icons.volume_off : Icons.volume_up,
        size: 18,
        color: muted ? Colors.white38 : Colors.white70,
      ),
    );
  }
}

class _ScoreGauge extends StatelessWidget {
  const _ScoreGauge({required this.form});

  final FormScore form;

  @override
  Widget build(BuildContext context) {
    final score = form.score;
    final label = _formLabel(form);
    final color = _formColor(label);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 44,
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(
                  value: score == null
                      ? 0
                      : (score / 100).clamp(0, 1).toDouble(),
                  strokeWidth: 4,
                  backgroundColor: Colors.white12,
                  color: color,
                ),
              ),
              Text(
                score == null ? '—' : '${score.round()}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color),
          ),
          child: Text(
            label.isEmpty ? 'SCORE' : label.toUpperCase(),
            style: TextStyle(
              color: color,
              fontSize: 8,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ],
    );
  }
}

String _formLabel(FormScore form) {
  if (form.label.isNotEmpty) return form.label;

  final score = form.score;
  if (score == null) return '';
  if (score >= 75) return 'good';
  if (score >= 50) return 'needs_work';

  return 'bad';
}

Color _formColor(String label) {
  return switch (label) {
    'good' => const Color(0xFF69F0AE),
    'needs_work' => Colors.orangeAccent,
    'bad' => Colors.redAccent,
    _ => Colors.white54,
  };
}

class _LastRepBadge extends StatelessWidget {
  const _LastRepBadge({required this.rep});

  final LastRep rep;

  @override
  Widget build(BuildContext context) {
    final color = _formColor(rep.quality);
    final parts = <String>[
      if (rep.romDeg != null) '${rep.romDeg!.round()}°',
      if (rep.quality.isNotEmpty) formatExerciseName(rep.quality),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color),
      ),
      child: Text(
        'LAST #${rep.rep}${parts.isEmpty ? '' : ' · ${parts.join(' · ')}'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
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
