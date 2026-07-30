import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_notifiers.dart';

class SettingsDetailPage extends StatefulWidget {
  const SettingsDetailPage({super.key});

  @override
  State<SettingsDetailPage> createState() => _SettingsDetailPageState();
}

class _SettingsDetailPageState extends State<SettingsDetailPage> {
  double _bgmVolume = 1.0;
  double _voiceVolume = 1.0;
  double _sfxVolume = 1.0;
  double _characterScale = 1.0;
  double _characterOffsetY = 0.0;
  bool _loading = true;

  Timer? _voiceDebounceTimer;
  Timer? _sfxDebounceTimer;

  @override
  void initState() {
    super.initState();
    _loadVolumes();
  }

  @override
  void dispose() {
    _voiceDebounceTimer?.cancel();
    _sfxDebounceTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadVolumes() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _bgmVolume = prefs.getDouble('bgm_volume') ?? 1.0;
      _voiceVolume = prefs.getDouble('voice_volume') ?? 1.0;
      _sfxVolume = prefs.getDouble('sfx_volume') ?? 1.0;
      _characterScale = prefs.getDouble('character_scale') ?? 1.0;
      _characterOffsetY = prefs.getDouble('character_offset_y') ?? 0.0;
      _loading = false;
    });
  }

  Future<void> _saveCharacterScale(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('character_scale', v);
    if (!mounted) return;
    setState(() => _characterScale = v);
    bumpCharacterAdjustmentsRevision();
  }

  Future<void> _saveCharacterOffsetY(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('character_offset_y', v);
    if (!mounted) return;
    setState(() => _characterOffsetY = v);
    bumpCharacterAdjustmentsRevision();
  }

  Future<void> _saveBgmVolume(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('bgm_volume', v);
    if (!mounted) return;
    setState(() => _bgmVolume = v);

    try {
      await const MethodChannel('com.example.usage_stats').invokeMethod(
        'nativeSetBgmVolume',
        {'volume': v},
      );
      await const MethodChannel('com.example.usage_stats').invokeMethod(
        'nativePlayBgm',
        {'asset': 'audio/アトリエと電脳世界.mp3', 'volume': v},
      );
    } catch (e) {
      debugPrint('Failed to set BGM volume or restart BGM: $e');
    }
  }

  Future<void> _saveVoiceVolume(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('voice_volume', v);
    if (!mounted) return;
    setState(() => _voiceVolume = v);

    _voiceDebounceTimer?.cancel();
    _voiceDebounceTimer = Timer(const Duration(milliseconds: 350), () async {
      try {
        await const MethodChannel('com.example.usage_stats').invokeMethod(
          'nativePlayEffect',
          {'asset': 'audio/推しかり！起動ボイス.wav', 'volume': v},
        );
      } catch (e) {
        debugPrint('Failed to set voice volume or play sample: $e');
      }
    });
  }

  Future<void> _saveSfxVolume(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('sfx_volume', v);
    if (!mounted) return;
    setState(() => _sfxVolume = v);

    _sfxDebounceTimer?.cancel();
    _sfxDebounceTimer = Timer(const Duration(milliseconds: 350), () async {
      try {
        await const MethodChannel('com.example.usage_stats').invokeMethod(
          'nativePlayEffect',
          {'asset': 'audio/決定ボタンを押す46.mp3', 'volume': v},
        );
      } catch (e) {
        debugPrint('Failed to set sfx volume or play sample: $e');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('総設定'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        elevation: 1,
      ),
      body: Center(
        child: _loading
            ? const CircularProgressIndicator()
            : Container(
                width: 320,
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 18),
                margin: const EdgeInsets.only(bottom: 18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'BGM 音量',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Slider(
                      value: _bgmVolume,
                      min: 0.0,
                      max: 1.0,
                      divisions: 20,
                      label: (_bgmVolume * 100).toInt().toString(),
                      onChanged: (v) => _saveBgmVolume(v),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('0'),
                        Text('${(_bgmVolume * 100).toInt()}%'),
                        const Text('100'),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'ボイス 音量',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Slider(
                      value: _voiceVolume,
                      min: 0.0,
                      max: 1.0,
                      divisions: 20,
                      label: (_voiceVolume * 100).toInt().toString(),
                      onChanged: (v) => _saveVoiceVolume(v),
                    ),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [Text('0'), Text('100')],
                    ),
                    const Text(
                      '効果音 音量',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Slider(
                      value: _sfxVolume,
                      min: 0.0,
                      max: 1.0,
                      divisions: 20,
                      label: (_sfxVolume * 100).toInt().toString(),
                      onChanged: (v) => _saveSfxVolume(v),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('0'),
                        Text('${(_sfxVolume * 100).toInt()}%'),
                        const Text('100'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.photo_size_select_large),
                        label: const Text('ホーム画面での立ち絵のサイズ・位置を変更'),
                        onPressed: () async {
                          await showDialog<void>(
                            context: context,
                            builder:
                                (ctx) => _CharacterPreviewDialog(
                                  initialScale: _characterScale,
                                  initialOffsetY: _characterOffsetY,
                                  onScaleChanged: _saveCharacterScale,
                                  onOffsetYChanged: _saveCharacterOffsetY,
                                ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _CharacterPreviewDialog extends StatefulWidget {
  final double initialScale;
  final double initialOffsetY;
  final Future<void> Function(double) onScaleChanged;
  final Future<void> Function(double) onOffsetYChanged;

  const _CharacterPreviewDialog({
    required this.initialScale,
    required this.initialOffsetY,
    required this.onScaleChanged,
    required this.onOffsetYChanged,
  });

  @override
  State<_CharacterPreviewDialog> createState() =>
      _CharacterPreviewDialogState();
}

class _CharacterPreviewDialogState extends State<_CharacterPreviewDialog> {
  static const double _kPreviewWidth = 280;
  static const double _kPreviewHeight = 520;

  static const String _kBackgroundAsset =
      'assets/images/background/osikari_haikei_Lv1.png';
  static const String _kTaskBadgeAsset =
      'assets/images/characters/syosinnsya.png';
  static const String _kHomeButtonAsset =
      'assets/images/button/button v1/ホームボタン.png';
  static const String _kTimeButtonAsset =
      'assets/images/button/button v1/時間設定ボタン.png';
  static const String _kCharButtonAsset =
      'assets/images/button/button v1/キャラ設定ボタン.png';
  static const String _kSettingsButtonAsset =
      'assets/images/button/button v1/設定ボタン.png';

  double _scale = 1.0;
  double _offsetY = 0.0;

  String? _characterId;
  String? _characterAsset;
  bool _loading = true;

  Widget _buildOutlinedActionButton({
    required String assetPath,
    required double size,
  }) {
    Widget buildOutlineLayer(double dx, double dy) {
      return Transform.translate(
        offset: Offset(dx, dy),
        child: ColorFiltered(
          colorFilter: const ColorFilter.mode(
            Color.fromARGB(239, 151, 151, 151),
            BlendMode.srcIn,
          ),
          child: Image.asset(
            assetPath,
            width: size,
            height: size,
            fit: BoxFit.contain,
          ),
        ),
      );
    }

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          buildOutlineLayer(-2.8, 0),
          buildOutlineLayer(2.8, 0),
          buildOutlineLayer(0, -2.8),
          buildOutlineLayer(0, 2.8),
          buildOutlineLayer(-2.0, -2.0),
          buildOutlineLayer(2.0, -2.0),
          buildOutlineLayer(-2.0, 2.0),
          buildOutlineLayer(2.0, 2.0),
          Image.asset(
            assetPath,
            width: size,
            height: size,
            fit: BoxFit.contain,
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewStatusMeterCard() {
    final iconAsset = _characterAsset;

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: 0.55),
                  Colors.white.withValues(alpha: 0.26),
                ],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.65)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x22000000),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x22000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child: iconAsset != null
                        ? Image.asset(iconAsset, fit: BoxFit.cover)
                        : Container(
                            color: const Color(0xFFDDE7F3),
                            alignment: Alignment.center,
                            child: const Icon(
                              Icons.person,
                              color: Color(0xFF5B6679),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: _PreviewMeterBlock(
                          title: '好感度メーター',
                          value: 0.55,
                          fillColors: [Color(0xFFE7A5FF), Color(0xFFA78BFA)],
                        ),
                      ),
                      SizedBox(width: 14),
                      Expanded(
                        child: _PreviewMeterBlock(
                          title: '制限時間メーター',
                          value: 0.52,
                          fillColors: [Color(0xFF6EE7F9), Color(0xFF22C1F1)],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _scale = widget.initialScale;
    _offsetY = widget.initialOffsetY;
    _loadCharacterAsset();
  }

  Future<void> _loadCharacterAsset() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString('selected_character') ?? '';
    if (!mounted) return;
    setState(() {
      _characterId = id;
      _characterAsset = _assetForCharacter(id);
      _loading = false;
    });
  }

  String? _assetForCharacter(String id) {
    final lower = id.toLowerCase();
    if (lower.contains('琴野') ||
        lower.contains('kotonoha') ||
        lower.contains('胡兎')) {
      return 'assets/images/characters/kotonoha_koto.png';
    }
    if (id == '秘書１') {
      return 'assets/characters/秘書１/立ち絵/「推しかり」内立ち絵清書1(原寸)_20260510.png';
    }
    if (id.contains('秘書') ||
        lower.contains('hisyo') ||
        lower.contains('hisho')) {
      return 'assets/images/characters/hisyo.png';
    }
    if (id.contains('飛燕') || lower.contains('hien')) {
      return 'assets/images/characters/hien.png';
    }
    if (id.contains('星響') || lower.contains('hibiki')) {
      return 'assets/images/characters/hibiki.png';
    }
    if (id.contains('天野') ||
        id.contains('ゆら') ||
        (lower.contains('amno') && lower.contains('yura'))) {
      return 'assets/images/characters/amno yura/amno yur No3.png';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final lowerCharacterId = (_characterId ?? '').toLowerCase();
    final isAmanoYura =
        (_characterId ?? '').contains('天野') ||
        (_characterId ?? '').contains('ゆら') ||
        (lowerCharacterId.contains('amno') &&
            lowerCharacterId.contains('yura'));
    final baseHomeCharacterScale = isAmanoYura ? 1.6 : 1.5;
    final baseHomeCharacterOffset =
        isAmanoYura ? const Offset(0, 180) : const Offset(0, 90);

    final effectiveScale = baseHomeCharacterScale * _scale;
    final effectiveOffset = baseHomeCharacterOffset + Offset(0, _offsetY);

    const actionButtonSize = 150.0;

    Widget preview() {
      if (_loading) {
        return const SizedBox(
          width: _kPreviewWidth,
          height: _kPreviewHeight,
          child: Center(child: CircularProgressIndicator()),
        );
      }

      final deviceSize = MediaQuery.of(context).size;
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: _kPreviewWidth,
          height: _kPreviewHeight,
          child: FittedBox(
            fit: BoxFit.contain,
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: deviceSize.width,
              height: deviceSize.height,
              child: IgnorePointer(
                child: Container(
                  decoration: const BoxDecoration(
                    image: DecorationImage(
                      image: AssetImage(_kBackgroundAsset),
                      fit: BoxFit.cover,
                    ),
                  ),
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 4),
                          _buildPreviewStatusMeterCard(),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Transform.rotate(
                                      angle: 0.78539816339,
                                      child: Container(
                                        width: 56,
                                        height: 56,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          border: Border.all(
                                            color: const Color(0xFF0F172A),
                                            width: 2,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          boxShadow: const [
                                            BoxShadow(
                                              color: Colors.black12,
                                              blurRadius: 4,
                                              offset: Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Transform.rotate(
                                          angle: -0.78539816339,
                                          child: const Center(
                                            child: Text(
                                              'リザルト',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Image.asset(
                                        _kTaskBadgeAsset,
                                        width: 79,
                                        height: 79,
                                        fit: BoxFit.contain,
                                      ),
                                      const Text(
                                        'タスク',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                          shadows: [
                                            Shadow(
                                              color: Colors.black,
                                              blurRadius: 3,
                                              offset: Offset(0, 1),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox.shrink(),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Expanded(
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: _characterAsset != null
                                      ? SizedBox.expand(
                                          child: Transform.translate(
                                            offset: effectiveOffset,
                                            child: Transform.scale(
                                              scale: effectiveScale,
                                              alignment:
                                                  Alignment.bottomCenter,
                                              child: Image.asset(
                                                _characterAsset!,
                                                fit: BoxFit.fitHeight,
                                                alignment:
                                                    Alignment.bottomCenter,
                                              ),
                                            ),
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                                Positioned(
                                  left: 16,
                                  top: 250,
                                  child: _buildOutlinedActionButton(
                                    assetPath: _kHomeButtonAsset,
                                    size: actionButtonSize,
                                  ),
                                ),
                                Positioned(
                                  right: 16,
                                  top: 250,
                                  child: _buildOutlinedActionButton(
                                    assetPath: _kTimeButtonAsset,
                                    size: actionButtonSize,
                                  ),
                                ),
                                Positioned(
                                  left: 16,
                                  top: 370,
                                  child: _buildOutlinedActionButton(
                                    assetPath: _kCharButtonAsset,
                                    size: actionButtonSize,
                                  ),
                                ),
                                Positioned(
                                  right: 16,
                                  top: 370,
                                  child: _buildOutlinedActionButton(
                                    assetPath: _kSettingsButtonAsset,
                                    size: actionButtonSize,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.86,
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'ホーム画面プレビュー',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 12),
                  Center(child: preview()),
                  const SizedBox(height: 12),
                  const Text(
                    '立ち絵サイズ',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Slider(
                    value: _scale,
                    min: 0.5,
                    max: 10.0,
                    divisions: 95,
                    label: _scale.toStringAsFixed(2),
                    onChanged: (v) => setState(() => _scale = v),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('0.5x'),
                      Text(
                        '${_scale.toStringAsFixed(2)}x',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const Text('10.0x'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '立ち絵の上下位置',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Slider(
                    value: _offsetY,
                    min: -1000.0,
                    max: 1000.0,
                    divisions: 200,
                    label: _offsetY.toStringAsFixed(0),
                    onChanged: (v) => setState(() => _offsetY = v),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('-1000'),
                      Text(
                        '${_offsetY >= 0 ? '+' : ''}${_offsetY.toStringAsFixed(0)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const Text('+1000'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.save),
                      label: const Text('設定を保存'),
                      onPressed: () async {
                        await widget.onScaleChanged(_scale);
                        await widget.onOffsetYChanged(_offsetY);
                        if (!context.mounted) return;
                        Navigator.of(context).pop();
                      },
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('閉じる'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewMeterBlock extends StatelessWidget {
  final String title;
  final double value;
  final List<Color> fillColors;

  const _PreviewMeterBlock({
    required this.title,
    required this.value,
    required this.fillColors,
  });

  @override
  Widget build(BuildContext context) {
    final displayFactor = value.clamp(0.0, 1.0);
    final percentText = '${(value * 100).round()}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 18,
          child: Stack(
            children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: Colors.white.withValues(alpha: 0.38),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.45),
                    width: 1,
                  ),
                ),
              ),
              FractionallySizedBox(
                widthFactor: displayFactor,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: LinearGradient(colors: fillColors),
                    boxShadow: [
                      BoxShadow(
                        color: fillColors.last.withValues(alpha: 0.35),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                right: 10,
                child: Text(
                  percentText,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF4B5563),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
