import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// アプリの使用時間と制限時間を表示し、制限分数を変更するカード。
class AppLimitCard extends StatefulWidget {
  final String appName;
  final IconData icon;
  final int currentUsageMillis;
  final int minMinutes;
  final int maxMinutes;
  final int minutes;
  final ValueChanged<int> onChanged;

  const AppLimitCard({
    super.key,
    required this.appName,
    required this.icon,
    required this.currentUsageMillis,
    required this.minMinutes,
    required this.maxMinutes,
    required this.minutes,
    required this.onChanged,
  });

  @override
  State<AppLimitCard> createState() => _AppLimitCardState();
}

class _AppLimitCardState extends State<AppLimitCard> {
  double _knobPos = 0.0;

  @override
  void initState() {
    super.initState();
    _syncKnobPosition();
  }

  @override
  void didUpdateWidget(covariant AppLimitCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncKnobPosition();
  }

  void _syncKnobPosition() {
    _knobPos =
        (widget.minutes - widget.minMinutes) /
        (widget.maxMinutes - widget.minMinutes);
  }

  void _updateFromDx(Offset localPosition, double width) {
    final nextPosition = (localPosition.dx / width).clamp(0.0, 1.0);
    setState(() {
      _knobPos = nextPosition;
      final raw =
          widget.minMinutes +
          (_knobPos * (widget.maxMinutes - widget.minMinutes));
      final minutes =
          (((raw / 10).round()) * 10)
              .clamp(widget.minMinutes, widget.maxMinutes)
              .toInt();
      widget.onChanged(minutes);
    });
  }

  String _formatMillis(int milliseconds) {
    final minutes = milliseconds ~/ 60000;
    final seconds = (milliseconds % 60000) ~/ 1000;
    return '$minutes分$seconds秒';
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      color: kCardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(widget.icon, size: 28, color: kPrimaryColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.appName,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Text(
                  '${widget.currentUsageMillis ~/ 60000}分',
                  style: const TextStyle(color: Colors.black54),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _formatMillis(widget.currentUsageMillis),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '残り ${_formatMillis((widget.minutes * 60000 - widget.currentUsageMillis).clamp(0, widget.minutes * 60000))}',
                    style: const TextStyle(color: Colors.black54),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final knobX = _knobPos * width;
                return GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanDown: (event) =>
                      _updateFromDx(event.localPosition, width),
                  onPanUpdate: (event) =>
                      _updateFromDx(event.localPosition, width),
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      Container(
                        height: 10,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: kTrackColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      FractionallySizedBox(
                        widthFactor: _knobPos,
                        child: Container(
                          height: 10,
                          decoration: BoxDecoration(
                            color: kAccentColor,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                      Positioned(
                        left: (knobX - 12).clamp(0.0, width - 24),
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: kPrimaryColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.black12),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black12,
                                blurRadius: 6,
                                offset: Offset(0, 3),
                              ),
                            ],
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.drag_handle,
                              size: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('制限: ${widget.minutes} 分'),
                Text(
                  '${widget.minMinutes}分 - ${widget.maxMinutes}分',
                  style: const TextStyle(color: Colors.black45),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
