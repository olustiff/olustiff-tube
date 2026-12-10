import 'package:flutter/material.dart';

import '../../core/i18n/lang.dart';

/// Televizyona oLusTifF kurdurmak için Downloader kodu.
///
/// AFTVnews'in "Downloader" uygulaması (çoğu Android TV / Google TV'nin
/// Play Store'unda var) bu sayıyı yazınca kayıtlı linki açıyor. Kod
/// `https://github.com/olustiff/olustiff-tube/releases/latest/download/olustiff.apk`
/// adresine — yani HER ZAMAN son sürümün ortak (her mimaride çalışan)
/// APK'sına — gidiyor; sürüm çıktıkça değiştirmek gerekmiyor.
///
/// 10 Ara 2026'da go.aftvnews.com'da oluşturuldu. Kodu AFTVnews veriyor,
/// seçilemiyor: değişirse yeni kod alınıp yalnızca burası güncellenmeli.
const tvInstallCode = '6864990';

/// Aynı kodun tarayıcıda açılan kısa linki (tarayıcısı olan TV'ler için).
const tvInstallShortLink = 'aftv.news/$tvInstallCode';

/// TV kumandasıyla izlenecek kurulum adımları.
Future<void> showTvInstallGuide(BuildContext context, String tvName) {
  return showDialog<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final text = theme.textTheme;

      Widget step(String number, Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: scheme.primaryContainer,
              child: Text(
                number,
                style: text.labelLarge?.copyWith(
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: child),
          ],
        ),
      );

      return AlertDialog(
        icon: const Icon(Icons.tv),
        title: Text(tr("Bu TV'ye oLusTifF kur", 'Install oLusTifF on this TV')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // EN ÜSTTE: oLusTifF kurulu ama hiç açılmamışsa telefon onu
              // bulamıyor ve bu pencere yine açılıyor. Bu kullanıcı ilk
              // satırı okuyup gerisini atlıyor; çözümü aşağıda olsaydı
              // görmeden boşuna yeniden kurmaya kalkardı (geri bildirim,
              // 10 Ara 2026).
              Container(
                key: const Key('tv-install-already'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: scheme.onPrimaryContainer),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tr(
                          "oLusTifF bu TV'de zaten kurulu mu? Kurmana gerek yok: TV'de "
                              "oLusTifF'i bir kez aç, sonra telefonda bu "
                              'listenin sağ üstündeki ⟳ (yeniden ara) '
                              'simgesine bas.',
                          'Is oLusTifF already installed on this TV? No need '
                              'to install: open oLusTifF on the TV once, then '
                              'tap the ⟳ (search again) icon at the top right '
                              'of this list on the phone.',
                        ),
                        style: text.bodyMedium?.copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                tr(
                  'Kurulu değilse — $tvName · TV kumandasıyla:',
                  'Not installed? $tvName · with the TV remote:',
                ),
                style: text.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              step(
                '1',
                Text(
                  tr(
                    // Aranacak kelime KISA ("Downloader"): uzun adı kumandayla
                    // yazdırmak gereksiz. Doğrusunu seçtirmek için yapımcı ve
                    // simge söyleniyor — mağazada aynı adlı başka
                    // uygulamalar da var.
                    "TV'de Play Store'u aç, \"Downloader\" diye ara. "
                        'Çıkanlardan turuncu simgeli, yapımcısı AFTVnews '
                        'olanı kur.',
                    'Open the Play Store on the TV and search for '
                        '"Downloader". Install the one with the orange icon '
                        'made by AFTVnews.',
                  ),
                ),
              ),
              step(
                '2',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr(
                        // "Kutuya" yetmiyordu: hangi kutu olduğu belli
                        // değildi. Downloader'ın ana ekranında tek yazı
                        // kutusu var (adres/arama); ilk açılıştaki izin
                        // soruları da burada takılınan yer.
                        "Downloader'ı aç (ilk açılışta izin isterse \"İzin "
                            'ver" de). Ana ekrandaki adres/arama kutusuna '
                            'şu kodu yaz ve "Go" düğmesine bas:',
                        'Open Downloader (if it asks for permission on first '
                            'launch, allow it). Type this code into the '
                            'address/search box on its home screen and press '
                            '"Go":',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      child: SelectableText(
                        tvInstallCode,
                        key: const Key('tv-install-code'),
                        style: text.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: 3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              step(
                '3',
                Text(
                  tr(
                    'İnen dosyada "Yükle"ye bas; izin isterse Downloader\'a izin ver.',
                    'Press "Install" on the downloaded file; if asked, allow Downloader.',
                  ),
                ),
              ),
              step(
                '4',
                Text(
                  tr(
                    "Kurulunca oLusTifF'i TV'de bir kez aç (yoksa telefon onu bulamaz).",
                    'Once installed, open oLusTifF on the TV once (otherwise the phone can\'t find it).',
                  ),
                ),
              ),
              Text(
                tr(
                  'TV\'de tarayıcı varsa $tvInstallShortLink adresini de açabilirsin.',
                  'If the TV has a browser, you can also open $tvInstallShortLink.',
                ),
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Kapat', 'Close')),
          ),
        ],
      );
    },
  );
}
