import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:olustiff/features/player/tv_install_guide.dart';

void main() {
  test('kısa link kodu taşıyor', () {
    expect(tvInstallShortLink, 'aftv.news/$tvInstallCode');
  });

  testWidgets('düğme rehberi açıyor, kod görünüyor, kapanıyor', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: TvInstallHintButton(tvName: 'Salon TV')),
    ));
    await tester.tap(find.byType(OutlinedButton));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('tv-install-code')), findsOneWidget);
    expect(find.text(tvInstallCode), findsOneWidget);

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv-install-code')), findsNothing);
  });
}
