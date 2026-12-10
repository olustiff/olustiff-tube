import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:olustiff/features/player/tv_install_guide.dart';

void main() {
  test('kısa link kodu taşıyor', () {
    expect(tvInstallShortLink, 'aftv.news/$tvInstallCode');
  });

  testWidgets('rehber açılıyor, kod görünüyor, kapanıyor', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => OutlinedButton(
            onPressed: () => showTvInstallGuide(context, 'Salon TV'),
            child: const Text('aç'),
          ),
        ),
      ),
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
