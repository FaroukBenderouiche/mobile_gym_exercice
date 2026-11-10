import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/config.dart';
import '../core/server_address.dart';
import 'live_screen.dart';

/// Exercises the coach server understands (`auto` lets it classify).
const List<({String key, String label})> exerciseOptions =
    <({String key, String label})>[
      (key: 'auto', label: 'Auto-detect'),
      (key: 'squat', label: 'Squat'),
      (key: 'push_up', label: 'Push-up'),
      (key: 'bicep_curl', label: 'Bicep curl'),
      (key: 'tricep', label: 'Tricep'),
      (key: 'shoulder', label: 'Shoulder'),
      (key: 'abs', label: 'Abs'),
      (key: 'back', label: 'Back'),
    ];

/// Camera views supported by the coach server.
const List<({String key, String label})> viewOptions =
    <({String key, String label})>[
      (key: 'side', label: 'Side'),
      (key: 'front', label: 'Front'),
      (key: 'diagonal', label: 'Diagonal'),
    ];

/// One-line placement hint for the selected exercise and view.
String placementHint(String exercise, String view) {
  final base = switch (exercise) {
    'squat' => 'Phone at hip height, 2 to 3 m away, whole body in frame',
    'push_up' => 'Phone low and level with your shoulders, 1.5 to 2 m away',
    'bicep_curl' => 'Phone at chest height, 1.5 to 2 m away, arm fully visible',
    'tricep' =>
      'Phone at chest height, 1.5 to 2 m away, elbow and wrist visible',
    'shoulder' => 'Phone at chest height, 1.5 to 2 m away',
    'abs' => 'Phone at floor height, 2 m away, whole body in frame',
    'back' => 'Phone at hip height, 2 m away, whole body in frame',
    _ => 'Phone 2 to 3 m away, whole body in frame',
  };

  final viewHint = switch (view) {
    'front' => 'facing the phone',
    'diagonal' => 'at a 45° angle',
    _ => 'side-on',
  };

  return '$base, $viewHint.';
}

/// Session setup: exercise, camera view and the address of the coach server.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  static const String _addressKey = 'server_address';
  static const String _exerciseKey = 'exercise_selection';
  static const String _viewKey = 'view_selection';

  late final TextEditingController _addressController;
  String _exercise = 'auto';
  String _view = 'side';
  String? _addressError;
  bool _testing = false;
  bool? _testOk;
  String _testMessage = '';

  @override
  void initState() {
    super.initState();
    final defaultAddress = serverAddressFromUrl(AppConfig.wsUrl);
    _addressController = TextEditingController(text: defaultAddress ?? '');
    unawaited(_loadPreferences());
  }

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedAddress = prefs.getString(_addressKey);
      final savedExercise = prefs.getString(_exerciseKey);
      final savedView = prefs.getString(_viewKey);

      if (!mounted) return;
      setState(() {
        final normalized = savedAddress == null
            ? null
            : serverAddressFromUrl(savedAddress);
        if (normalized != null) _addressController.text = normalized;

        if (savedExercise != null &&
            exerciseOptions.any((option) => option.key == savedExercise)) {
          _exercise = savedExercise;
        }
        if (savedView != null &&
            viewOptions.any((option) => option.key == savedView)) {
          _view = savedView;
        }
      });
    } catch (_) {
      // Preferences are optional: the defaults above still work.
    }
  }

  Future<void> _testConnection() async {
    final address = normalizeServerAddress(_addressController.text);
    if (address == null) {
      setState(() {
        _testOk = false;
        _testMessage = 'Enter the address as IP:port, e.g. 172.18.5.211:8001';
      });
      return;
    }

    final url = wsUrlFor(address);
    if (url == null) {
      setState(() {
        _testOk = false;
        _testMessage = 'Invalid server address.';
      });
      return;
    }

    setState(() {
      _testing = true;
      _testOk = null;
      _testMessage = 'Connecting to $url …';
    });

    WebSocketChannel? channel;
    try {
      channel = WebSocketChannel.connect(Uri.parse(url));
      await channel.ready.timeout(const Duration(seconds: 5));
      if (!mounted) return;
      setState(() {
        _testOk = true;
        _testMessage = 'Connected to $url';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testMessage = 'Connection failed: $error';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
      try {
        await channel?.sink.close();
      } catch (_) {
        // Closing a half-open test socket is best effort.
      }
    }
  }

  Future<void> _start() async {
    final address = normalizeServerAddress(_addressController.text);
    final url = address == null ? null : wsUrlFor(address);
    if (address == null || url == null) {
      setState(() {
        _addressError = 'Enter IP:port, e.g. 172.18.5.211:8001';
      });
      return;
    }

    setState(() => _addressError = null);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_addressKey, address);
      await prefs.setString(_exerciseKey, _exercise);
      await prefs.setString(_viewKey, _view);
    } catch (_) {
      // A failed save only costs the remembered settings.
    }

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            LiveScreen(exercise: _exercise, view: _view, serverUrl: url),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Gym Coach'), centerTitle: false),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Text('Connect to the PC', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            TextField(
              controller: _addressController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.dns_outlined),
                labelText: 'Server address (IP:port)',
                hintText: '172.18.5.211:8001',
                helperText: AppConfig.hasWsUrlOverride
                    ? 'Prefilled from --dart-define=WS_URL'
                    : 'Editable so a changing DHCP address needs no rebuild',
                errorText: _addressError,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_addressError != null) {
                  setState(() => _addressError = null);
                }
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _testing ? null : _testConnection,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering, size: 18),
                  label: const Text('Test connection'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _testMessage.isEmpty
                      ? const SizedBox.shrink()
                      : Row(
                          children: [
                            Icon(
                              _testOk == true
                                  ? Icons.check_circle
                                  : _testOk == false
                                  ? Icons.error_outline
                                  : Icons.hourglass_empty,
                              size: 16,
                              color: _testOk == true
                                  ? Colors.greenAccent
                                  : _testOk == false
                                  ? Colors.redAccent
                                  : Colors.white54,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _testMessage,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text('Exercise', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in exerciseOptions)
                  ChoiceChip(
                    label: Text(option.label),
                    selected: _exercise == option.key,
                    onSelected: (_) {
                      setState(() => _exercise = option.key);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Text('Camera view', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: [
                for (final option in viewOptions)
                  ButtonSegment<String>(
                    value: option.key,
                    label: Text(option.label),
                  ),
              ],
              selected: <String>{_view},
              showSelectedIcon: false,
              onSelectionChanged: (selection) {
                if (selection.isEmpty) return;
                setState(() => _view = selection.first);
              },
            ),
            const SizedBox(height: 16),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        placementHint(_exercise, _view),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.play_arrow),
              label: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Start session'),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'The phone and the PC must be on the same Wi-Fi network. '
              'Frames are processed in memory and are never saved.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white54),
            ),
          ],
        ),
      ),
    );
  }
}
