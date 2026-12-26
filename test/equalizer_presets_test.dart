import 'package:flutter_test/flutter_test.dart';
import 'package:olustiff/features/settings/equalizer_screen.dart';

void main() {
  test('referans frekanslarda eğrinin kendisi (milibel)', () {
    expect(
      EqualizerPresets.levelsFor('bass', [60, 230, 910, 3600, 14000], -1500, 1500),
      [600, 400, 0, 0, 0],
    );
  });

  test('aradaki frekans logaritmik eksende aradan okunur', () {
    // 60 ile 230 Hz'in log-ortası ~117 Hz: 6 ile 4 dB'nin ortası.
    final level = EqualizerPresets.levelsFor('bass', [117], -1500, 1500).single;
    expect(level, inInclusiveRange(490, 510));
  });

  test('cihaz aralığına sıkıştırılır', () {
    expect(EqualizerPresets.levelsFor('bass', [60], -300, 300), [300]);
  });

  test('bilinmeyen hazır ayar düz sayılır', () {
    expect(EqualizerPresets.levelsFor('yok', [60, 14000], -1500, 1500), [0, 0]);
  });
}
