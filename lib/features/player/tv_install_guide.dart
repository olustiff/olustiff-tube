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

/// TV kutusunun altındaki ikincil düğme: "Bu TV'de oLusTifF bulunamadı".
///
/// Yalnızca televizyonun KENDİ YouTube'u bulunup oLusTifF alıcısı cevap
/// vermediğinde gösteriliyor. Dil yumuşak, çünkü "kurulu değil" kesin
/// bilinemiyor: kurulup hiç açılmamış uygulama da cevap vermiyor.
class TvInstallHintButton extends StatelessWidget {
  const TvInstallHintButton({super.key, required this.tvName});

  final String tvName;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        icon: const Icon(Icons.download_for_offline_outlined),
        label: Text(
          tr(
            "Bu TV'de oLusTifF bulunamadı — kurmak ister misin?",
            'oLusTifF not found on this TV — install it?',
          ),
        ),
        onPressed: () => showTvInstallGuide(context, tvName),
      ),
    );
  }
}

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
              Text(
                tr(
                  '$tvName · TV kumandasıyla:',
                  '$tvName · With the TV remote:',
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
                    "TV'de Play Store'u aç, \"Downloader\" uygulamasını ara ve kur.",
                    'Open the Play Store on the TV, search for "Downloader" and install it.',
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
                        "Downloader'ı aç, kutuya şu kodu yaz:",
                        'Open Downloader and type this code:',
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
