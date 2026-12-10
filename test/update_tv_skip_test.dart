import 'package:flutter_test/flutter_test.dart';
import 'package:olustiff/core/update/update_service.dart';

void main() {
  const marked = '- Android Auto düzeltildi.\n\n<!-- tv: skip -->\n';
  const plain = '- Video takılması düzeltildi.';

  test('işaretli sürüm televizyona önerilmiyor', () {
    expect(releaseAppliesTo(marked, isTv: true), isFalse);
  });

  test('işaretli sürüm telefona önerilmeye devam ediyor', () {
    expect(releaseAppliesTo(marked, isTv: false), isTrue);
  });

  test('işaretsiz sürüm her yere gidiyor', () {
    expect(releaseAppliesTo(plain, isTv: true), isTrue);
    expect(releaseAppliesTo(plain, isTv: false), isTrue);
  });

  test('işaret kullanıcıya gösterilen notlarda yok', () {
    expect(visibleReleaseNotes(marked), '- Android Auto düzeltildi.');
  });
}
