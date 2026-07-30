part of '../main.dart';

extension _DailyHomeRedesign on _DailyResultPageState {
  static const _ink = Color(0xFF242B48);
  static const _purple = Color(0xFFA851EC);

  Widget _glass(
    Widget child, {
    EdgeInsets padding = const EdgeInsets.all(10),
    double radius = 18,
    Color color = const Color(0xEAF9F8FF),
    Color border = const Color(0xCCFFFFFF),
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: border, width: 1.2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x260F3975),
                blurRadius: 10,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }

  String _timeText(int milliseconds) {
    final minutes = milliseconds ~/ 60000;
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return h == 0 ? '$m分' : '$h時間$m分';
  }

  Widget _buildRedesignedDailyHome(
    BuildContext context,
    String? characterAsset,
  ) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(
                builder: (context, box) {
                  final compact = box.maxHeight < 760;
                  final side = (box.maxWidth * .03).clamp(10.0, 16.0);
                  final topUiHeight = (compact ? 108.0 : 122.0) + 48;
                  return Padding(
                    padding: EdgeInsets.fromLTRB(side, 7, side, 5),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned.fill(
                          top: topUiHeight,
                          child: _characterStage(context, characterAsset),
                        ),
                        Positioned(
                          left: 0,
                          top: 0,
                          right: 0,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _topCards(characterAsset, compact),
                              const SizedBox(height: 7),
                              _monitorBar(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
    );
  }

  Widget _topCards(String? characterAsset, bool compact) {
    final limitMs = _totalScreenLimitMinutes * 60000;
    final usageMs = _screenMeterUsageMs;
    final overMs = max(0, usageMs - limitMs);
    final rate = limitMs <= 0 ? 0.0 : usageMs / limitMs;
    return SizedBox(
      height: compact ? 108 : 122,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 43,
            child: _glass(
              Column(
                children: [
                  Row(
                    children: [
                      Container(
                        width: compact ? 40 : 48,
                        height: compact ? 40 : 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: ClipOval(
                          child: Image.asset(
                            _affectionIconAssetForCharacter(_characterId) ??
                                characterAsset ??
                                'assets/icon.png',
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '好感度',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: _ink,
                              ),
                            ),
                            Text(
                              '$_affection%',
                              style: const TextStyle(
                                fontSize: 24,
                                height: 1.05,
                                fontWeight: FontWeight.w900,
                                color: _ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: LinearProgressIndicator(
                      value: (_affection / kAffectionMax).clamp(0.0, 1.0),
                      minHeight: 10,
                      color: _purple,
                      backgroundColor: const Color(0xFFE2DFF5),
                    ),
                  ),
                  const SizedBox(height: 15),
                ],
              ),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            flex: 57,
            child: _glass(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '今日の使用状況',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: _ink,
                          ),
                        ),
                      ),
                      Text(
                        'リセット ${(_dayResetMinutes ~/ 60).toString().padLeft(2, '0')}:${(_dayResetMinutes % 60).toString().padLeft(2, '0')}',
                        style: const TextStyle(
                          fontSize: 8,
                          color: Color(0xFF69718C),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 9),
                  Row(
                    children: [
                      Expanded(child: _metric('使用時間', _timeText(usageMs), _purple)),
                      Expanded(child: _metric('制限時間', _timeText(limitMs), _ink)),
                    ],
                  ),
                  const Spacer(),
                  const Text(
                    '超過時間',
                    style: TextStyle(
                      color: Color(0xFFF13948),
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '+${_timeText(overMs)}',
                            style: const TextStyle(
                              color: Color(0xFFF13948),
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF13948),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${(rate * 100).round()}%',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 7),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 8, color: Color(0xFF596078))),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: color),
          ),
        ),
      ],
    );
  }

  Widget _monitorBar() {
    final isActive = _hasUsageAccess && _monitoringRunning;
    final statusColor =
        isActive
            ? const Color(0xFF12A64B)
            : _hasUsageAccess
            ? const Color(0xFFF59E0B)
            : const Color(0xFFE5484D);
    final statusText =
        isActive ? '監視中' : (_hasUsageAccess ? '監視停止中' : '権限が必要');

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openUsageAccessFromHome,
      child: _glass(
        Row(
          children: [
            CircleAvatar(radius: 5, backgroundColor: statusColor),
            const SizedBox(width: 6),
            Text(
              statusText,
              style: TextStyle(
                color: statusColor,
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(width: 9),
            Icon(
              _hasUsageAccess
                  ? Icons.verified_user_rounded
                  : Icons.gpp_maybe_rounded,
              color:
                  _hasUsageAccess
                      ? const Color(0xFF40B873)
                      : const Color(0xFFE5484D),
              size: 15,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '使用履歴アクセス：${_hasUsageAccess ? '許可済み' : '未許可'}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w600,
                  color: _ink,
                ),
              ),
            ),
            const Text(
              '権限・監視を確認  ›',
              style: TextStyle(
                color: Color(0xFF5A52C8),
                fontSize: 8,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        radius: 15,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      ),
    );
  }

  Future<void> _openUsageAccessFromHome() async {
    try {
      await platform.invokeMethod('requestUsageAccess');
    } catch (e) {
      debugPrint('open usage access from home error: $e');
    }
  }

  Widget _characterStage(BuildContext context, String? characterAsset) {
    return LayoutBuilder(
      builder: (context, box) {
        final rightWidth = (box.maxWidth * .30).clamp(100.0, 126.0);
        final buttonSize = (box.maxWidth * .40).clamp(122.0, 168.0);
        final buttonSide = box.maxWidth * .045;
        final upperButtonBottom = buttonSize * 1.13;
        final lowerButtonBottom = buttonSize * .12;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              left: 28,
              right: rightWidth * .35,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _showCharacterTapReaction,
                child:
                    characterAsset == null
                        ? const Icon(Icons.person, size: 150, color: Colors.black38)
                        : Transform.translate(
                          offset: Offset(0, _characterOffsetY),
                          child: Transform.scale(
                            scale: _characterScaleAdjust,
                            alignment: Alignment.bottomCenter,
                            child: Image.asset(
                              characterAsset,
                              fit: BoxFit.contain,
                              alignment: Alignment.bottomCenter,
                            ),
                          ),
                        ),
              ),
            ),
            Positioned(
              left: 0,
              top: 7,
              child: Transform.scale(
                scale: 1.4,
                alignment: Alignment.topLeft,
                child: Column(
                  children: [
                    _shortcut(
                      Icons.bar_chart_rounded,
                      'リザルト',
                      () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ResultStoryPage(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 9),
                    _shortcut(
                      Icons.task_alt_rounded,
                      'タスク',
                      () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MissionPage()),
                      ),
                      badge: '2',
                    ),
                    const SizedBox(height: 10),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _openLoginBonus,
                      child: Container(
                        width: 56,
                        padding: const EdgeInsets.symmetric(
                          vertical: 7,
                          horizontal: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x99FFF3F8),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFFFA9C9)),
                        ),
                        child: Column(
                          children: [
                            const Text(
                              'ログイン\nボーナス',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              _isLoginBonusClaimedToday ? '✅' : '🎁',
                              style: const TextStyle(fontSize: 20),
                            ),
                            Text(
                              _isLoginBonusClaimedToday
                                  ? '受け取り済み'
                                  : '受取れます！',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 7),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 7,
              right: 0,
              width: rightWidth,
              child: Transform.scale(
                scale: 1.4,
                alignment: Alignment.topRight,
                child: Column(
                  children: [
                    _challengeCard(),
                    const SizedBox(height: 7),
                    _appsCard(),
                  ],
                ),
              ),
            ),
            Positioned(
              left: buttonSide,
              right: buttonSide,
              bottom: upperButtonBottom + buttonSize,
              child: _homeCharacterSubtitle(),
            ),
            Positioned(
              left: buttonSide,
              bottom: upperButtonBottom,
              child: _homeActionButton(
                'assets/images/button/button v1/ホームボタン.png',
                size: buttonSize,
              ),
            ),
            Positioned(
              right: buttonSide,
              bottom: upperButtonBottom,
              child: _homeActionButton(
                'assets/images/button/button v1/時間設定ボタン.png',
                size: buttonSize,
                onTap: () => _callRoot((root) => root.switchToSettings()),
              ),
            ),
            Positioned(
              left: buttonSide,
              bottom: lowerButtonBottom,
              child: _homeActionButton(
                'assets/images/button/button v1/キャラ設定ボタン.png',
                size: buttonSize,
                onTap: () => _callRoot((root) => root.switchToCharacters()),
              ),
            ),
            Positioned(
              right: buttonSide,
              bottom: lowerButtonBottom,
              child: _homeActionButton(
                'assets/images/button/button v1/設定ボタン.png',
                size: buttonSize,
                onTap:
                    () => _callRoot((root) => root.switchToGeneralSettings()),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _shortcut(IconData icon, String label, VoidCallback onTap, {String? badge}) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: 51,
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0x99FFFFFF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF655BA8)),
            ),
            child: Column(
              children: [
                Icon(icon, color: const Color(0xFF35415F), size: 23),
                Text(label, style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
        if (badge != null)
          Positioned(
            top: -5,
            right: -3,
            child: CircleAvatar(
              radius: 9,
              backgroundColor: const Color(0xFFF2514F),
              child: Text(badge, style: const TextStyle(color: Colors.white, fontSize: 9)),
            ),
          ),
      ],
    );
  }

  Future<void> _openLoginBonus() async {
    final root = rootScreenKey.currentState as dynamic;
    if (root == null) return;

    await root.showStampCard();
    final preview = await loadLoginBonusPreview();
    if (!mounted) return;
    setState(() {
      _isLoginBonusClaimedToday = preview == null;
    });
  }

  Widget _homeCharacterSubtitle() {
    return IgnorePointer(
      child: AnimatedSlide(
        offset: _showCharacterSubtitle ? Offset.zero : const Offset(0, .16),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: _showCharacterSubtitle ? 1 : 0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFFFF).withValues(alpha: .78),
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x1A000000),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Text(
              _characterSubtitleText,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
                height: 1.4,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _challengeCard() {
    final cycle = _homeCycleConfig;
    final now = DateTime.now();
    final start = cycle == null
        ? null
        : DateTime(cycle.startDate.year, cycle.startDate.month, cycle.startDate.day);
    final today = DateTime(now.year, now.month, now.day);
    final currentDay =
        start == null ? 0 : today.difference(start).inDays.clamp(0, 6) + 1;
    final usageByPackage = <String, int>{
      for (final app in _homeFrequentApps)
        (app['packageName'] ?? '').toString(): _intValue(app['usageMs']),
      for (final entry in _entries) entry.meta.id: entry.usageMs,
    };
    final achievedApps = cycle == null
        ? 0
        : cycle.apps.where((app) {
            return (usageByPackage[app.packageName] ?? 0) <=
                app.limitMinutes * 60000;
          }).length;
    final targetApps = cycle?.apps.length ?? 0;
    final progress = targetApps == 0 ? 0.0 : achievedApps / targetApps;
    return GestureDetector(
      onTap: () => setState(
        () => _isChallengeCardExpanded = !_isChallengeCardExpanded,
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        child: _glass(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.calendar_month_rounded, size: 14, color: Color(0xFF239B70)),
              const SizedBox(width: 4),
              const Expanded(
                child: Text(
                  '7日間チャレンジ',
                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900),
                ),
              ),
              Text(_isChallengeCardExpanded ? '▲' : '▼'),
            ],
          ),
          if (_isChallengeCardExpanded) ...[
          const Divider(height: 10),
          Center(
            child: Text(
              cycle == null ? '未設定' : '$currentDay日目 / 7日間',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
            ),
          ),
          Center(
            child: Text(
              cycle == null ? '設定画面から開始できます' : '残り${7 - currentDay}日',
              style: const TextStyle(fontSize: 8),
            ),
          ),
          const SizedBox(height: 7),
          const Text('今日の達成状況', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700)),
          Text(
            cycle == null ? '—' : '$achievedApps / $targetApps アプリ達成',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 5),
          LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            borderRadius: const BorderRadius.all(Radius.circular(8)),
            color: const Color(0xFF54BD66),
            backgroundColor: const Color(0xFFDDEDDC),
          ),
          ],
        ],
      ),
      radius: 15,
      padding: const EdgeInsets.all(8),
      color: const Color(0x99F2FFF7),
      border: const Color(0xFF55C79B),
        ),
      ),
    );
  }

  Widget _appsCard() {
    final apps = List<Map<String, dynamic>>.from(_homeFrequentApps)
      ..sort(
        (a, b) => _intValue(b['usageMs']).compareTo(_intValue(a['usageMs'])),
      );
    return GestureDetector(
      onTap: () => setState(() => _isAppsCardExpanded = !_isAppsCardExpanded),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        child: _glass(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'よく使っているアプリ  ${_isAppsCardExpanded ? '▲' : '▼'}',
            style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w900),
          ),
          if (_isAppsCardExpanded) ...[
          const Divider(height: 8),
          if (apps.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('使用データを取得中', style: TextStyle(fontSize: 8)),
            )
          else
            for (final app in apps.take(3)) _frequentAppRow(app),
          const Divider(height: 7),
          const Align(
            alignment: Alignment.centerRight,
            child: Text('すべて見る  ›', style: TextStyle(fontSize: 7)),
          ),
          ],
        ],
      ),
      radius: 15,
      padding: const EdgeInsets.all(8),
      color: const Color(0x99F6F7FF),
      border: const Color(0xFF576B99),
        ),
      ),
    );
  }

  int _intValue(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Widget _frequentAppRow(Map<String, dynamic> app) {
    final packageName = (app['packageName'] ?? '').toString();
    final name = (app['label'] ?? packageName).toString();
    final usageMs = _intValue(app['usageMs']);
    final iconBytes = _homeAppIcons[packageName];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: const Color(0xFF55627F),
              borderRadius: BorderRadius.circular(6),
            ),
            clipBehavior: Clip.antiAlias,
            child: iconBytes != null
                ? Image.memory(iconBytes, fit: BoxFit.cover, gaplessPlayback: true)
                : const Icon(Icons.apps, color: Colors.white, size: 13),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800),
                ),
                Text(
                  _timeText(usageMs),
                  style: const TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _appRow(DailyUsageEntry entry) {
    final usedMinutes = entry.usageMs ~/ 60000;
    final over = max(0, usedMinutes - entry.limitMinutes);
    final remaining = max(0, entry.limitMinutes - usedMinutes);
    final iconBytes = _homeAppIcons[entry.meta.id];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: over > 0 ? const Color(0xFFFF3A3A) : const Color(0xFF55627F),
              borderRadius: BorderRadius.circular(6),
            ),
            clipBehavior: Clip.antiAlias,
            child:
                iconBytes != null
                    ? Image.memory(
                      iconBytes,
                      width: 22,
                      height: 22,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    )
                    : Icon(entry.meta.icon, color: Colors.white, size: 13),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.meta.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800),
                ),
                Text(
                  _timeText(entry.usageMs),
                  style: TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    color: over > 0 ? const Color(0xFFEE4545) : _ink,
                  ),
                ),
                Text(
                  over > 0 ? '$over分超過' : '残り$remaining分',
                  style: TextStyle(
                    fontSize: 7,
                    color: over > 0 ? const Color(0xFFEE4545) : const Color(0xFF13A267),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _speechBubble() {
    final over = max(
      0,
      (_screenMeterUsageMs - _totalScreenLimitMinutes * 60000) ~/ 60000,
    );
    return _glass(
      Row(
        children: [
          Expanded(
            child: Text(
              over > 0
                  ? '今日はちょっと使いすぎかも……\nスマホを$over分超過しているよ。'
                  : '今日はいいペースだね！\nこの調子で目標を達成しよう。',
              style: const TextStyle(
                fontSize: 9,
                height: 1.55,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
          ),
          IconButton(
            onPressed: _showCharacterTapReaction,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            icon: const Icon(Icons.volume_up_rounded, color: _purple, size: 21),
          ),
        ],
      ),
      radius: 18,
      padding: const EdgeInsets.fromLTRB(12, 9, 7, 9),
      border: const Color(0xFF9A62D7),
    );
  }

  Widget _bottomStatus() {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          Expanded(
            flex: 55,
            child: _glass(
              const Row(
                children: [
                  Text('🔥', style: TextStyle(fontSize: 22)),
                  SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '3日連続達成中！',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFFE8492E),
                          ),
                        ),
                        Text('この調子でいこうね！', style: TextStyle(fontSize: 8)),
                      ],
                    ),
                  ),
                ],
              ),
              radius: 16,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              color: const Color(0xF9FFF8F0),
              border: const Color(0xFFFFAFC1),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            flex: 45,
            child: _glass(
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: Color(0xFFFFB710),
                    child: Text('C', style: TextStyle(color: Colors.white)),
                  ),
                  Text('1,250', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: Color(0xFFFF82B3),
                    child: Icon(Icons.add, color: Colors.white, size: 16),
                  ),
                ],
              ),
              radius: 16,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              color: const Color(0xF9FFF8F0),
              border: const Color(0xFFFFAFC1),
            ),
          ),
        ],
      ),
    );
  }

  void _callRoot(void Function(dynamic root) call) {
    final root = rootScreenKey.currentState as dynamic;
    if (root != null) call(root);
  }

  Widget _homeActionButton(
    String assetPath, {
    required double size,
    VoidCallback? onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: Image.asset(assetPath, fit: BoxFit.contain),
      ),
    );
  }

  // Kept for compatibility with older previews.
  Widget _bottomNavigation() {
    void rootCall(void Function(dynamic root) call) {
      final root = rootScreenKey.currentState as dynamic;
      if (root != null) call(root);
    }

    return SizedBox(
      height: 66,
      child: Row(
        children: [
          _assetNav('assets/images/button/button v1/ホームボタン.png'),
          _assetNav(
            'assets/images/button/button v1/時間設定ボタン.png',
            onTap: () => rootCall((root) => root.switchToSettings()),
          ),
          _assetNav(
            'assets/images/button/button v1/キャラ設定ボタン.png',
            onTap: () => rootCall((root) => root.switchToCharacters()),
          ),
          _assetNav(
            'assets/images/button/button v1/設定ボタン.png',
            onTap: () => rootCall((root) => root.switchToGeneralSettings()),
          ),
        ],
      ),
    );
  }

  Widget _assetNav(String assetPath, {VoidCallback? onTap}) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Image.asset(
          assetPath,
          height: 66,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}
