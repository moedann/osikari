import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class Debug2Page extends StatefulWidget {
  const Debug2Page({super.key});

  @override
  State<Debug2Page> createState() => _Debug2PageState();
}

class _Debug2PageState extends State<Debug2Page> {
  static const MethodChannel _platform = MethodChannel('com.example.usage_stats');

  bool _loading = true;
  String? _error;
  List<_DayUsage> _days = const [];
  List<_AppUsage> _appTotals = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final dynamic raw = await _platform.invokeMethod('getWeeklyUsageSummary');
      if (raw is! Map) {
        throw StateError('weekly summary is not a map');
      }

      final daysRaw = (raw['days'] as List?) ?? const [];
      final appTotalsRaw = (raw['appTotals'] as List?) ?? const [];

      final days = daysRaw
          .whereType<Map>()
          .map((m) => _DayUsage.fromMap(m))
          .toList();
      final appTotals = appTotalsRaw
          .whereType<Map>()
          .map((m) => _AppUsage.fromMap(m))
          .toList();

      if (!mounted) return;
      setState(() {
        _days = days;
        _appTotals = appTotals;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _formatDuration(int ms) {
    final minutes = ms ~/ 60000;
    final hours = minutes ~/ 60;
    final remMinutes = minutes % 60;
    return '${hours}h ${remMinutes}m';
  }

  @override
  Widget build(BuildContext context) {
    final bg = const Color(0xFFF4F6F8);
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: const Text('デバック2: 過去1週間グラフ'),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('読み込みエラー: $_error'),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
                      _SectionCard(
                        title: 'スマホ全体の使用時間（過去7日）',
                        child: _WeeklyTotalBarChart(
                          days: _days,
                          formatDuration: _formatDuration,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _SectionCard(
                        title: 'アプリ別の使用時間（過去7日 合計）',
                        child: _WeeklyAppBarChart(
                          appTotals: _appTotals,
                          formatDuration: _formatDuration,
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;

  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black12),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _WeeklyTotalBarChart extends StatelessWidget {
  final List<_DayUsage> days;
  final String Function(int ms) formatDuration;

  const _WeeklyTotalBarChart({
    required this.days,
    required this.formatDuration,
  });

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const Text('データがありません');

    final maxMs = days.map((d) => d.totalUsageMs).fold<int>(0, (a, b) => a > b ? a : b);
    final safeMax = maxMs <= 0 ? 1 : maxMs;

    return Column(
      children: [
        SizedBox(
          height: 180,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: days.map((d) {
              final ratio = d.totalUsageMs / safeMax;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        '${d.totalUsageMs ~/ 60000}m',
                        style: const TextStyle(fontSize: 10, color: Colors.black54),
                      ),
                      const SizedBox(height: 4),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        height: (130 * ratio).clamp(4, 130),
                        decoration: BoxDecoration(
                          color: const Color(0xFF22C1F1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        d.date,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '最大: ${formatDuration(maxMs)}',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ),
      ],
    );
  }
}

class _WeeklyAppBarChart extends StatelessWidget {
  final List<_AppUsage> appTotals;
  final String Function(int ms) formatDuration;

  const _WeeklyAppBarChart({
    required this.appTotals,
    required this.formatDuration,
  });

  @override
  Widget build(BuildContext context) {
    if (appTotals.isEmpty) return const Text('データがありません');

    final top = appTotals.take(8).toList();
    final maxMs = top.map((a) => a.usageMs).fold<int>(0, (a, b) => a > b ? a : b);
    final safeMax = maxMs <= 0 ? 1 : maxMs;

    return Column(
      children: top.map((app) {
        final ratio = app.usageMs / safeMax;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      app.label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatDuration(app.usageMs),
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 10,
                  backgroundColor: const Color(0xFFE7EEF5),
                  valueColor: const AlwaysStoppedAnimation(Color(0xFFFF6B6B)),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _DayUsage {
  final String date;
  final int totalUsageMs;

  const _DayUsage({required this.date, required this.totalUsageMs});

  factory _DayUsage.fromMap(Map raw) {
    final date = (raw['date'] ?? '').toString();
    final usage = raw['totalUsageMs'] is int
        ? raw['totalUsageMs'] as int
        : raw['totalUsageMs'] is double
            ? (raw['totalUsageMs'] as double).toInt()
            : int.tryParse('${raw['totalUsageMs'] ?? 0}') ?? 0;
    return _DayUsage(date: date, totalUsageMs: usage);
  }
}

class _AppUsage {
  final String label;
  final int usageMs;

  const _AppUsage({required this.label, required this.usageMs});

  factory _AppUsage.fromMap(Map raw) {
    final label = (raw['label'] ?? raw['packageName'] ?? '').toString();
    final usage = raw['usageMs'] is int
        ? raw['usageMs'] as int
        : raw['usageMs'] is double
            ? (raw['usageMs'] as double).toInt()
            : int.tryParse('${raw['usageMs'] ?? 0}') ?? 0;
    return _AppUsage(label: label, usageMs: usage);
  }
}
