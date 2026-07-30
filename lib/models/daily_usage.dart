import 'package:flutter/material.dart';

class DailyAppMeta {
  final String id;
  final String name;
  final IconData icon;
  final int defaultLimitMinutes;

  const DailyAppMeta({
    required this.id,
    required this.name,
    required this.icon,
    required this.defaultLimitMinutes,
  });
}

class DailyUsageEntry {
  final DailyAppMeta meta;
  final int usageMs;
  final int limitMinutes;

  const DailyUsageEntry({
    required this.meta,
    required this.usageMs,
    required this.limitMinutes,
  });

  double get progress =>
      limitMinutes == 0 ? 0 : (usageMs / (limitMinutes * 60000)).clamp(0, 2.0);

  Duration get usageDuration => Duration(milliseconds: usageMs);
}
