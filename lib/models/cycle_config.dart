const int kCycleDurationDays = 7;

class CycleAppConfig {
  final String packageName;
  final String label;
  final int limitMinutes;

  const CycleAppConfig({
    required this.packageName,
    required this.label,
    required this.limitMinutes,
  });

  Map<String, dynamic> toJson() => {
    'packageName': packageName,
    'label': label,
    'limitMinutes': limitMinutes,
  };

  factory CycleAppConfig.fromJson(Map<String, dynamic> json) => CycleAppConfig(
    packageName: (json['packageName'] ?? '').toString(),
    label: (json['label'] ?? json['packageName'] ?? '').toString(),
    limitMinutes: (json['limitMinutes'] as int?) ?? 60,
  );
}

class CycleConfig {
  final DateTime startDate;
  final int totalLimitMinutes;
  final List<CycleAppConfig> apps;

  const CycleConfig({
    required this.startDate,
    required this.totalLimitMinutes,
    required this.apps,
  });

  bool get isExpired =>
      DateTime.now().difference(startDate).inDays >= kCycleDurationDays;

  int get daysRemaining =>
      (kCycleDurationDays - DateTime.now().difference(startDate).inDays).clamp(
        0,
        kCycleDurationDays,
      );
}
