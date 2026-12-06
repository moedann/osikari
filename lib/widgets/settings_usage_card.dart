part of '../pages/settings_page.dart';

class _UsageCard extends StatefulWidget {
  final String appName;
  final IconData icon;
  final int limitMinutes;
  final int currentMs;
  final int minMinutes;
  final int maxMinutes;
  final ValueChanged<int> onChanged;
  final bool isCustom;
  final VoidCallback? onDelete;

  const _UsageCard({
    required this.appName,
    required this.icon,
    required this.limitMinutes,
    required this.currentMs,
    required this.minMinutes,
    required this.maxMinutes,
    required this.onChanged,
    this.isCustom = false,
    this.onDelete,
  });

  @override
  State<_UsageCard> createState() => _UsageCardState();
}

class _UsageCardState extends State<_UsageCard> {
  late double _pos;
  late TextEditingController _limitCtrl;

  @override
  void initState() {
    super.initState();
    _pos =
        (widget.limitMinutes - widget.minMinutes) /
        (widget.maxMinutes - widget.minMinutes);
    _limitCtrl = TextEditingController(text: widget.limitMinutes.toString());
  }

  @override
  void dispose() {
    _limitCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _UsageCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pos =
        (widget.limitMinutes - widget.minMinutes) /
        (widget.maxMinutes - widget.minMinutes);
    _limitCtrl.text = widget.limitMinutes.toString();
  }

  void _updateFromLocal(Offset local, double width) {
    if (width <= 0) return; // avoid divide-by-zero or negative constraints
    final nx = (local.dx / width).clamp(0.0, 1.0);
    final raw =
        widget.minMinutes + nx * (widget.maxMinutes - widget.minMinutes);
    final minutes = (raw / 5).round() * 5;
    setState(() => _pos = nx);
    widget.onChanged(
      minutes.clamp(widget.minMinutes, widget.maxMinutes).toInt(),
    );
  }

  /// つまみ（knob）の半径内かどうかを判定
  bool _isNearKnob(Offset local, double width) {
    const knobRadius = 28.0 / 2;
    const touchPadding = 20.0; // タッチできる範囲を拡張
    final screenW = MediaQuery.of(context).size.width;
    final barWidth = max(0.0, screenW - 64);
    // Ensure clamp upper bound is not below lower bound to avoid ArgumentError
    final maxBound = max(0.0, barWidth - 24);
    final knobX = (_pos * barWidth).clamp(0.0, maxBound);

    final distance = (local.dx - knobX).abs();
    return distance <= knobRadius + touchPadding;
  }

  String _formatMs(int ms) {
    final m = ms ~/ 60000;
    final s = (ms % 60000) ~/ 1000;
    return '$m分$s秒';
  }

  @override
  Widget build(BuildContext context) {
    final cardRadius = 14.0;
    final screenW = MediaQuery.of(context).size.width;
    final barWidth = max(0.0, screenW - 64);
    final maxBound = max(0.0, barWidth - 24);
    final knobX = (_pos * barWidth).clamp(0.0, maxBound);
    final usedMinutes = (widget.currentMs / 60000).floor();
    final usedRight = Text(
      '$usedMinutes分',
      style: const TextStyle(fontSize: 12, color: Colors.black54),
    );

    return Card(
      elevation: 3,
      color: _kCardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: _kPrimary,
                  child: Icon(widget.icon, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.appName,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                usedRight,
                if (widget.isCustom && widget.onDelete != null)
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Colors.black54,
                    ),
                    onPressed: widget.onDelete,
                    tooltip: '削除',
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _formatMs(widget.currentMs),
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '残り ${max(0, (widget.limitMinutes * 60 * 1000) - widget.currentMs) ~/ 60000}分${((max(0, (widget.limitMinutes * 60 * 1000) - widget.currentMs) % 60000) ~/ 1000).toString().padLeft(2, '0')}秒',
                    style: const TextStyle(color: Colors.black54),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanDown: (e) {
                final screenW = MediaQuery.of(context).size.width;
                final barWidth = max(0.0, screenW - 64);
                if (_isNearKnob(e.localPosition, barWidth)) {
                  _updateFromLocal(e.localPosition, barWidth);
                }
              },
              onPanUpdate: (e) {
                final screenW = MediaQuery.of(context).size.width;
                final barWidth = max(0.0, screenW - 64);
                if (_isNearKnob(e.localPosition, barWidth)) {
                  _updateFromLocal(e.localPosition, barWidth);
                }
              },
              child: SizedBox(
                height: 44,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      width: double.infinity,
                      height: 10,
                      decoration: BoxDecoration(
                        color: _kTrack,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      child: Container(
                        width: _pos * barWidth,
                        height: 10,
                        decoration: BoxDecoration(
                          color: _kAccent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                    Positioned(left: knobX, child: _buildKnob()),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    '制限: ${widget.limitMinutes} 分',
                    style: const TextStyle(color: Colors.black87),
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: TextField(
                    controller: _limitCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      hintText: '分',
                      suffixText: '分',
                    ),
                    onSubmitted: (value) {
                      final newLimit =
                          int.tryParse(value) ?? widget.limitMinutes;
                      final clamped = newLimit.clamp(
                        widget.minMinutes,
                        widget.maxMinutes,
                      );
                      _limitCtrl.text = clamped.toString();
                      widget.onChanged(clamped);
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${widget.minMinutes}-${widget.maxMinutes}分',
                  style: const TextStyle(color: Colors.black45, fontSize: 12),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKnob() {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: _kPrimary,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 3)),
        ],
      ),
      child: const Center(
        child: Icon(Icons.drag_handle, color: Colors.white, size: 12),
      ),
    );
  }
}

extension on TextEditingController {
  int get asIntOrZero => int.tryParse(text.trim()) ?? 0;
}

extension _SnackExt on BuildContext {
  void showSnack(String msg) =>
      ScaffoldMessenger.of(this).showSnackBar(SnackBar(content: Text(msg)));
}

extension _CandidateListExt on List<_AppCandidate> {
  List<_AppCandidate> filtered(String keyword) {
    if (keyword.trim().isEmpty) return this;
    final lower = keyword.toLowerCase();
    return where(
      (c) =>
          c.name.toLowerCase().contains(lower) ||
          c.id.toLowerCase().contains(lower),
    ).toList();
  }
}
