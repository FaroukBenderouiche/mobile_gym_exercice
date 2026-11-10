import 'package:flutter/material.dart';

import '../models/pose_result.dart';
import '../models/session_stats.dart';

/// End-of-session summary. Everything comes from the in-memory stats, so
/// nothing is stored or uploaded.
class SummaryScreen extends StatelessWidget {
  const SummaryScreen({super.key, required this.stats});

  final SessionStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final average = stats.averageScore;
    final best = stats.bestRep;
    final worst = stats.worstRep;
    final corrections = stats.topCorrections();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Session summary'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _exerciseLabel(stats.exercise),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_viewLabel(stats.view)} view · ${formatDuration(stats.duration)}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    label: 'Total reps',
                    value: '${stats.totalReps}',
                    icon: Icons.repeat,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _StatTile(
                    label: 'Average score',
                    value: average == null ? '—' : '${average.round()}',
                    icon: Icons.speed,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _RepTile(
                    label: 'Best rep',
                    rep: best,
                    icon: Icons.emoji_events_outlined,
                    color: const Color(0xFF69F0AE),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _RepTile(
                    label: 'Worst rep',
                    rep: worst,
                    icon: Icons.trending_down,
                    color: Colors.orangeAccent,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text('Top corrections', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (corrections.isEmpty)
              const Text(
                'No corrections — nice work.',
                style: TextStyle(color: Colors.white70),
              )
            else
              for (final correction in corrections)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: Colors.amberAccent,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          correction.text,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                      Text(
                        '×${correction.count}',
                        style: const TextStyle(color: Colors.white54),
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: 24),
            Text(
              'This summary lives in memory only. No video, frames or results '
              'were stored or uploaded.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white54),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.refresh),
              label: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('New session'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');

  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

String _exerciseLabel(String exercise) {
  return exercise == 'auto' ? 'Auto-detect' : formatExerciseName(exercise);
}

String _viewLabel(String view) {
  final trimmed = view.trim();
  if (trimmed.isEmpty) return 'Side';
  if (trimmed == 'side') return 'Side';
  if (trimmed == 'front') return 'Front';
  if (trimmed == 'diagonal') return 'Diagonal';

  return formatExerciseName(trimmed);
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: Colors.white54),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _RepTile extends StatelessWidget {
  const _RepTile({
    required this.label,
    required this.rep,
    required this.icon,
    required this.color,
  });

  final String label;
  final RepRecord? rep;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final record = rep;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(height: 8),
            Text(
              record == null ? '—' : 'Rep ${record.rep}',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            if (record != null) ...[
              const SizedBox(height: 2),
              Text(
                _repDetail(record),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _repDetail(RepRecord rep) {
  final parts = <String>[];
  if (rep.score != null) parts.add('${rep.score!.round()}/100');
  if (rep.romDeg != null) parts.add('${rep.romDeg!.round()}° ROM');
  if (rep.quality.isNotEmpty) parts.add(formatExerciseName(rep.quality));

  return parts.isEmpty ? 'No detail' : parts.join(' · ');
}
