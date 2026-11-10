import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/pose_result.dart';

/// Speaks coaching cues without ever overlapping or spamming them.
///
/// Rules:
/// - a rep cue (`voice`) is spoken once per rep number change;
/// - no two utterances overlap;
/// - at least [minCueGap] between any two utterances;
/// - the same text is not repeated within [duplicateWindow];
/// - a live alert is spoken at most once per active period and at most once
///   per [alertGap] per alert id, and only after it has cleared and returned.
///
/// The mute flag is persisted with shared_preferences.
class TtsService {
  TtsService({FlutterTts? engine}) : _tts = engine ?? FlutterTts();

  static const Duration minCueGap = Duration(seconds: 3);
  static const Duration duplicateWindow = Duration(seconds: 10);
  static const Duration alertGap = Duration(seconds: 5);

  static const String _muteKey = 'tts_muted';

  final FlutterTts _tts;

  bool _muted = false;
  bool _ready = false;
  bool _speaking = false;
  DateTime? _lastSpokeAt;
  String _lastText = '';
  DateTime? _lastTextAt;
  int _lastRep = 0;

  final Set<String> _announcedAlerts = <String>{};
  final Map<String, DateTime> _alertSpokeAt = <String, DateTime>{};

  bool get muted => _muted;

  /// Loads the remembered mute flag and configures the engine.
  ///
  /// Never throws: a missing plugin must not break the camera session.
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _muted = prefs.getBool(_muteKey) ?? false;
    } catch (_) {
      // Keep the default (unmuted) when preferences are unavailable.
    }

    try {
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(0.5);
      await _tts.setVolume(1.0);
      await _tts.awaitSpeakCompletion(true);
    } catch (_) {
      // Some platforms (desktop/web) have no TTS engine; stay silent.
    }

    _ready = true;
  }

  Future<void> setMuted(bool value) async {
    _muted = value;
    if (value) {
      try {
        await _tts.stop();
      } catch (_) {
        // Ignore a missing engine.
      }
      _speaking = false;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_muteKey, value);
    } catch (_) {
      // Preference persistence is best effort.
    }
  }

  /// Handles one server reply: rep cue first, then posture alerts.
  void handlePose(PoseResult pose, {DateTime? now}) {
    if (!_ready) return;

    final stamp = now ?? DateTime.now();
    _handleRep(pose, stamp);
    _handleAlerts(pose.liveAlerts, stamp);
  }

  /// Called after a reset so rep 1 can be announced again.
  void resetRepTracking() {
    _lastRep = 0;
  }

  void _handleRep(PoseResult pose, DateTime now) {
    final rep = pose.lastRep;
    if (rep == null || rep.rep <= 0 || rep.rep == _lastRep) return;

    _lastRep = rep.rep;

    final text = pose.voice.trim();
    if (text.isEmpty || !_canSpeak(now)) return;
    if (_isDuplicate(text, now)) return;

    _speak(text, now);
  }

  void _handleAlerts(List<LiveAlert> alerts, DateTime now) {
    final activeIds = <String>{};

    for (final alert in alerts) {
      activeIds.add(alert.id);
      if (_announcedAlerts.contains(alert.id)) continue;
      if (!_canSpeak(now)) continue;

      final last = _alertSpokeAt[alert.id];
      if (last != null && now.difference(last) < alertGap) continue;

      _announcedAlerts.add(alert.id);
      _alertSpokeAt[alert.id] = now;
      _speak(alert.text, now);
    }

    // Alerts that disappeared may be announced again if they come back.
    _announcedAlerts.removeWhere((id) => !activeIds.contains(id));
  }

  bool _canSpeak(DateTime now) {
    if (_muted || _speaking) return false;

    final last = _lastSpokeAt;
    if (last != null && now.difference(last) < minCueGap) return false;

    return true;
  }

  bool _isDuplicate(String text, DateTime now) {
    final last = _lastTextAt;
    if (last == null) return false;

    return text == _lastText && now.difference(last) < duplicateWindow;
  }

  void _speak(String text, DateTime now) {
    _speaking = true;
    _lastSpokeAt = now;
    _lastText = text;
    _lastTextAt = now;
    unawaited(_run(text));
  }

  Future<void> _run(String text) async {
    try {
      await _tts.speak(text);
    } catch (_) {
      // Ignore engine failures; the next cue can still be spoken.
    } finally {
      _speaking = false;
    }
  }

  Future<void> dispose() async {
    try {
      await _tts.stop();
    } catch (_) {
      // Ignore a missing engine.
    }
  }
}
