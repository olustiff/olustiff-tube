import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/data/settings_store.dart';
import '../../core/i18n/lang.dart';
import '../../core/playback/playback_client.dart';
import '../../core/ui/tv_mode.dart';

/// Hazır ekolayzer ayarları.
///
/// Eğriler sabit beş frekansta (dB) tanımlı; cihazın bantları farklı
/// frekanslardaysa (bant sayısı ve yeri cihaza göre değişiyor) logaritmik
/// frekans ekseninde aradan okunuyor. Böylece aynı "Bas" her cihazda aynı
/// karakterde duyuluyor.
class EqualizerPresets {
  EqualizerPresets._();

  static const custom = 'custom';

  static const _referenceHz = <double>[60, 230, 910, 3600, 14000];

  static const _curves = <String, List<double>>{
    'flat': [0, 0, 0, 0, 0],
    'bass': [6, 4, 0, 0, 0],
    'pop': [-1, 2, 4, 2, -1],
    'rock': [4, 2, -2, 2, 4],
    'vocal': [-2, -1, 3, 3, 1],
    'electronic': [5, 3, 0, 2, 4],
    'hiphop': [5, 3, 0, 1, 2],
    'classical': [3, 2, -1, 2, 3],
    'acoustic': [3, 1, 1, 2, 3],
    'treble': [0, 0, 0, 3, 6],
  };

  static List<String> get ids => _curves.keys.toList();

  static String label(String id) => switch (id) {
        'flat' => tr('Düz', 'Flat'),
        'bass' => tr('Bas', 'Bass'),
        'pop' => 'Pop',
        'rock' => 'Rock',
        'vocal' => tr('Vokal', 'Vocal'),
        'electronic' => tr('Elektronik', 'Electronic'),
        'hiphop' => 'Hip-hop',
        'classical' => tr('Klasik', 'Classical'),
        'acoustic' => tr('Akustik', 'Acoustic'),
        'treble' => tr('Tiz', 'Treble'),
        _ => tr('Özel', 'Custom'),
      };

  /// Hazır ayarın cihaz bantlarındaki seviyeleri (milibel).
  static List<int> levelsFor(String id, List<int> centerHz, int minMb, int maxMb) {
    final curve = _curves[id] ?? _curves['flat']!;
    final logRef = _referenceHz.map((f) => math.log(f)).toList();
    return [
      for (final hz in centerHz)
        (_interpolate(logRef, curve, math.log(math.max(hz, 1))) * 100)
            .round()
            .clamp(minMb, maxMb),
    ];
  }

  static double _interpolate(List<double> xs, List<double> ys, double x) {
    if (x <= xs.first) return ys.first;
    if (x >= xs.last) return ys.last;
    for (var i = 1; i < xs.length; i++) {
      if (x <= xs[i]) {
        final t = (x - xs[i - 1]) / (xs[i] - xs[i - 1]);
        return ys[i - 1] + (ys[i] - ys[i - 1]) * t;
      }
    }
    return ys.last;
  }
}

/// Ekolayzer ekranı: hazır ayarlar, bant sürgüleri ve bas güçlendirme.
///
/// Değişiklik çalan sese ANINDA uygulanıyor; sürgü bırakılınca kaydediliyor.
class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key});

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
  final _settings = SettingsStore.instance;
  late final Future<_EqInfo> _info = _loadInfo();

  Future<_EqInfo> _loadInfo() async {
    try {
      final raw = await PlaybackClient.shared.equalizerInfo();
      if (raw['supported'] != true) return const _EqInfo.unsupported();
      final info = _EqInfo(
        supported: true,
        minLevel: (raw['minLevel'] as num).toInt(),
        maxLevel: (raw['maxLevel'] as num).toInt(),
        centerHz: [
          for (final f in raw['centerFrequencies'] as List) (f as num).toInt(),
        ],
        bassSupported: raw['bassSupported'] == true,
      );
      // Kayıtlı bant sayısı cihazınkinden farklıysa (ilk açılış ya da yedekten
      // dönüş) seçili hazır ayardan yeniden hesapla.
      if (_settings.eqBands.length != info.centerHz.length) {
        final preset = _settings.eqPreset == EqualizerPresets.custom
            ? 'flat'
            : _settings.eqPreset;
        await _settings.setEqualizer(
          bands: EqualizerPresets.levelsFor(
              preset, info.centerHz, info.minLevel, info.maxLevel),
          preset: preset,
        );
      }
      return info;
    } catch (_) {
      return const _EqInfo.unsupported();
    }
  }

  void _applyPreset(String id, _EqInfo info) {
    _settings.setEqualizer(
      enabled: true,
      preset: id,
      bands: EqualizerPresets.levelsFor(
          id, info.centerHz, info.minLevel, info.maxLevel),
    );
  }

  void _setBand(int index, int level, {required bool persist}) {
    final bands = List<int>.of(_settings.eqBands);
    if (index >= bands.length) return;
    bands[index] = level;
    _settings.setEqualizer(
      enabled: true,
      bands: bands,
      preset: EqualizerPresets.custom,
      persist: persist,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(tr('Ekolayzer', 'Equalizer')),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Switch(
                value: _settings.eqEnabled,
                onChanged: (value) => _settings.setEqualizer(enabled: value),
              ),
            ),
          ],
        ),
        body: FutureBuilder<_EqInfo>(
          future: _info,
          builder: (context, snapshot) {
            final info = snapshot.data;
            if (info == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (!info.supported) return const _Unsupported();
            return _body(context, info);
          },
        ),
      ),
    );
  }

  Widget _body(BuildContext context, _EqInfo info) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = _settings.eqEnabled;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Text(
          enabled
              ? tr('Değişiklikler çalan sese hemen uygulanır.',
                  'Changes apply to what is playing right away.')
              : tr('Kapalı — ses olduğu gibi çalınıyor. Bir ayar seçince açılır.',
                  'Off — audio plays unchanged. Pick a setting to turn it on.'),
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final id in EqualizerPresets.ids)
              ChoiceChip(
                label: Text(EqualizerPresets.label(id)),
                selected: enabled && _settings.eqPreset == id,
                onSelected: (_) => _applyPreset(id, info),
              ),
            if (_settings.eqPreset == EqualizerPresets.custom)
              ChoiceChip(
                label: Text(EqualizerPresets.label(EqualizerPresets.custom)),
                selected: enabled,
                onSelected: (_) => _settings.setEqualizer(enabled: true),
              ),
          ],
        ),
        const SizedBox(height: 24),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: enabled ? 1 : 0.45,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(20),
            ),
            child: TvMode.isTv.value
                ? _horizontalBands(context, info)
                : _verticalBands(context, info),
          ),
        ),
        if (info.bassSupported) ...[
          const SizedBox(height: 24),
          Row(
            children: [
              const Icon(Icons.speaker_outlined),
              const SizedBox(width: 12),
              Text(tr('Bas güçlendirme', 'Bass boost'),
                  style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              Text(
                _settings.eqBass == 0
                    ? tr('Kapalı', 'Off')
                    : '%${(_settings.eqBass / 10).round()}',
              ),
            ],
          ),
          Slider(
            value: _settings.eqBass.toDouble(),
            max: 1000,
            divisions: 20,
            onChanged: (v) => _settings.setEqualizer(
                enabled: true, bass: v.round(), persist: false),
            onChangeEnd: (v) =>
                _settings.setEqualizer(enabled: true, bass: v.round()),
          ),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.restart_alt),
            label: Text(tr('Sıfırla', 'Reset')),
            onPressed: () {
              _applyPreset('flat', info);
              _settings.setEqualizer(bass: 0);
            },
          ),
        ),
      ],
    );
  }

  /// Telefonda: klasik ekolayzer görünümü, dikey sürgüler.
  Widget _verticalBands(BuildContext context, _EqInfo info) {
    final bands = _settings.eqBands;
    return SizedBox(
      height: 260,
      child: Row(
        children: [
          for (var i = 0; i < info.centerHz.length; i++)
            Expanded(
              child: Column(
                children: [
                  Text(
                    _db(bands.elementAtOrNull(i) ?? 0),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  Expanded(
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: _bandSlider(i, info),
                    ),
                  ),
                  Text(
                    _hz(info.centerHz[i]),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Televizyonda: yatay sürgüler — kumandanın sağ/sol tuşu doğal çalışsın.
  Widget _horizontalBands(BuildContext context, _EqInfo info) {
    final bands = _settings.eqBands;
    return Column(
      children: [
        for (var i = 0; i < info.centerHz.length; i++)
          Row(
            children: [
              SizedBox(width: 72, child: Text(_hz(info.centerHz[i]))),
              Expanded(child: _bandSlider(i, info)),
              SizedBox(
                width: 64,
                child: Text(_db(bands.elementAtOrNull(i) ?? 0),
                    textAlign: TextAlign.end),
              ),
            ],
          ),
      ],
    );
  }

  Widget _bandSlider(int index, _EqInfo info) {
    final value = (_settings.eqBands.elementAtOrNull(index) ?? 0)
        .clamp(info.minLevel, info.maxLevel)
        .toDouble();
    return Slider(
      value: value,
      min: info.minLevel.toDouble(),
      max: info.maxLevel.toDouble(),
      // 1 dB adımlar.
      divisions: math.max(1, (info.maxLevel - info.minLevel) ~/ 100),
      onChanged: (v) => _setBand(index, v.round(), persist: false),
      onChangeEnd: (v) => _setBand(index, v.round(), persist: true),
    );
  }

  static String _db(int millibels) {
    final db = (millibels / 100).round();
    return db > 0 ? '+$db' : '$db';
  }

  static String _hz(int hz) {
    if (hz < 1000) return '$hz Hz';
    final khz = hz / 1000;
    final text = khz >= 10 || khz == khz.roundToDouble()
        ? khz.round().toString()
        : khz.toStringAsFixed(1).replaceAll('.', tr(',', '.'));
    return '$text kHz';
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            tr('Bu cihaz ekolayzeri desteklemiyor.',
                'This device does not support an equalizer.'),
            textAlign: TextAlign.center,
          ),
        ),
      );
}

class _EqInfo {
  final bool supported;
  final int minLevel;
  final int maxLevel;
  final List<int> centerHz;
  final bool bassSupported;

  const _EqInfo({
    required this.supported,
    required this.minLevel,
    required this.maxLevel,
    required this.centerHz,
    required this.bassSupported,
  });

  const _EqInfo.unsupported()
      : supported = false,
        minLevel = 0,
        maxLevel = 0,
        centerHz = const [],
        bassSupported = false;
}
