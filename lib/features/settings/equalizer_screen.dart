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

/// Ekolayzer ekranı: hazır ayar listesi, bant sürgüleri, bas ve tiz.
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
        // Hazır ayarlar açılır listede: dokununca açılıyor, seçilince
        // kapanıyor. (Önce düğme yığınıydı; kullanıcı liste istedi.)
        Container(
          padding: const EdgeInsets.only(left: 16, right: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              const Icon(Icons.tune),
              const SizedBox(width: 12),
              Text(tr('Hazır ayar', 'Preset'),
                  style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              DropdownButton<String>(
                value: _settings.eqPreset,
                underline: const SizedBox.shrink(),
                borderRadius: BorderRadius.circular(16),
                onChanged: (id) {
                  if (id == null) return;
                  if (id == EqualizerPresets.custom) {
                    _settings.setEqualizer(enabled: true);
                  } else {
                    _applyPreset(id, info);
                  }
                },
                items: [
                  for (final id in [
                    ...EqualizerPresets.ids,
                    // "Özel" yalnızca sürgü elle oynatıldıysa var.
                    if (_settings.eqPreset == EqualizerPresets.custom)
                      EqualizerPresets.custom,
                  ])
                    DropdownMenuItem(
                      value: id,
                      child: Text(EqualizerPresets.label(id)),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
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
        const SizedBox(height: 24),
        _ToneSlider(
          icon: Icons.speaker_outlined,
          label: tr('Bas', 'Bass'),
          value: _settings.eqBass,
          onChanged: (mb, persist) =>
              _settings.setEqualizer(enabled: true, bass: mb, persist: persist),
        ),
        const SizedBox(height: 8),
        _ToneSlider(
          icon: Icons.graphic_eq,
          label: tr('Tiz', 'Treble'),
          value: _settings.eqTreble,
          onChanged: (mb, persist) =>
              _settings.setEqualizer(enabled: true, treble: mb, persist: persist),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.restart_alt),
            label: Text(tr('Sıfırla', 'Reset')),
            onPressed: () {
              _applyPreset('flat', info);
              _settings.setEqualizer(bass: 0, treble: 0);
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

  const _EqInfo({
    required this.supported,
    required this.minLevel,
    required this.maxLevel,
    required this.centerHz,
  });

  const _EqInfo.unsupported()
      : supported = false,
        minLevel = 0,
        maxLevel = 0,
        centerHz = const [];
}

/// Ortası "Normal" olan iki yönlü ton sürgüsü (bas, tiz): sola kısar, sağa
/// yükseltir. ±10 dB, 1 dB adım.
class _ToneSlider extends StatelessWidget {
  const _ToneSlider({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;

  /// Milibel; 0 = normal.
  final int value;

  /// [persist] false: sürükleniyor (yalnızca sese uygula); true: bırakıldı.
  final void Function(int millibels, bool persist) onChanged;

  static const _range = 1000;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = Theme.of(context)
        .textTheme
        .labelSmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final db = (value / 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon),
            const SizedBox(width: 12),
            Text(label, style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            Text(db == 0 ? tr('Normal', 'Normal') : '${db > 0 ? '+' : ''}$db dB'),
          ],
        ),
        // Soldan dolgu yok: ortası "normal" olan sürgüde dolu iz "yarısı
        // açık" gibi okunuyordu. İz tek renk, konumu düğme gösteriyor.
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: scheme.surfaceContainerHighest,
            inactiveTrackColor: scheme.surfaceContainerHighest,
            activeTickMarkColor: scheme.onSurfaceVariant.withValues(alpha: 0.5),
            inactiveTickMarkColor: scheme.onSurfaceVariant.withValues(alpha: 0.5),
          ),
          child: Slider(
            value: value.clamp(-_range, _range).toDouble(),
            min: -_range.toDouble(),
            max: _range.toDouble(),
            divisions: 20,
            onChanged: (v) => onChanged(v.round(), false),
            onChangeEnd: (v) => onChanged(v.round(), true),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            children: [
              Expanded(child: Text(tr('Kıs', 'Cut'), style: muted)),
              Expanded(
                child: Text(tr('Normal', 'Normal'),
                    style: muted, textAlign: TextAlign.center),
              ),
              Expanded(
                child: Text(tr('Yükselt', 'Boost'),
                    style: muted, textAlign: TextAlign.end),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
