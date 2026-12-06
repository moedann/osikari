import 'package:flutter/material.dart';

import '../models/daily_usage.dart';
import '../theme/app_colors.dart';

class WeeklyStatsPage extends StatefulWidget {
  final List<DailyUsageEntry> entries;

  const WeeklyStatsPage({super.key, required this.entries});

  @override
  State<WeeklyStatsPage> createState() => _WeeklyStatsPageState();
}

class _WeeklyStatsPageState extends State<WeeklyStatsPage> {
  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    return hours > 0 ? '$hours時間$minutes分' : '$minutes分';
  }

  bool _isTimeKept(DailyUsageEntry entry) {
    return entry.usageMs <= entry.limitMinutes * 60000;
  }

  @override
  Widget build(BuildContext context) {
    final totalUsageMs = widget.entries.fold<int>(
      0,
      (total, entry) => total + entry.usageMs,
    );
    final keptCount = widget.entries.where(_isTimeKept).length;

    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '1週間の統計',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '合計利用時間',
                            style: TextStyle(color: Colors.black54),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _formatDuration(
                              Duration(milliseconds: totalUsageMs),
                            ),
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text(
                            '時間管理',
                            style: TextStyle(color: Colors.black54),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$keptCount/${widget.entries.length}件達成',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: keptCount == widget.entries.length
                                  ? Colors.green
                                  : kAccentColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'アプリごとの利用状況',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 12),
          ...widget.entries.map((entry) {
            final kept = _isTimeKept(entry);
            final usage = Duration(milliseconds: entry.usageMs);
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: kPrimaryColor,
                                child: Icon(
                                  entry.meta.icon,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.meta.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '制限: ${entry.limitMinutes}分',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.black45,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              kept ? '達成' : 'オーバー',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: kept ? Colors.green : kAccentColor,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${usage.inMinutes}分使用',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: (entry.usageMs / (entry.limitMinutes * 60000))
                          .clamp(0.0, 1.0),
                      minHeight: 6,
                      backgroundColor: kTrackColor,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        kept ? Colors.green : kAccentColor,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
