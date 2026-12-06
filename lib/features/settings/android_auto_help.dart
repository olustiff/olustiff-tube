import 'package:flutter/material.dart';

import '../../core/i18n/lang.dart';
import '../../core/playback/ui_channel.dart';

/// Android Auto'da görünmek için gereken tek seferlik ayar.
///
/// Android Auto, Play Store dışından kurulan uygulamaları araba ekranında
/// gizliyor. Ayar TELEFONDA, Android Auto'nun geliştirici ayarlarında
/// yapılıyor; adımlar kimsenin aklına gelecek türden değil.
Future<void> showAndroidAutoHelp(BuildContext context) async {
  final theme = Theme.of(context);
  final muted = theme.colorScheme.onSurfaceVariant;

  Widget step(String number, String text) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 24,
              child: Text(number,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.bold)),
            ),
            Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
          ],
        ),
      );

  final open = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(Icons.directions_car_outlined,
          size: MediaQuery.textScalerOf(context).scale(28)),
      title: Text(tr('Arabanın ekranında görünmesi için',
          'To show up on your car screen')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Android Auto, Play Store dışından kurulan uygulamaları '
                    'gizliyor. Telefonda bir kez şu ayarı aç:',
                'Android Auto hides apps that aren\'t from the Play Store. '
                    'Turn this on once, on your phone:',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            step('1', tr('Android Auto ayarlarını aç.',
                'Open Android Auto settings.')),
            step('2', tr('En alta in, sürüm numarasına 10 kez dokun.',
                'Scroll down and tap the version number 10 times.')),
            step('3', tr('Sağ üstteki menüden "Geliştirici ayarları"nı aç.',
                'Open "Developer settings" from the menu at the top right.')),
            step('4', tr('"Bilinmeyen kaynaklar"ı aç.',
                'Turn on "Unknown sources".')),
            const SizedBox(height: 12),
            Text(
              tr(
                'Sonra telefonu arabaya yeniden bağla. Araba ekranında yalnızca '
                    'ses çalar; Android Auto video göstermeye izin vermiyor.',
                'Then reconnect to the car. The car screen plays audio only; '
                    'Android Auto doesn\'t allow video.',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('Kapat', 'Close')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(tr('Android Auto ayarları', 'Android Auto settings')),
        ),
      ],
    ),
  );

  if (open == true && context.mounted) {
    final ok = await UiChannel.instance.openAndroidAutoSettings();
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(
          'Android Auto ayarları açılamadı. Telefon Ayarları\'nda "Android Auto" diye ara.',
          'Couldn\'t open Android Auto settings. Search "Android Auto" in your phone\'s Settings.',
        )),
      ));
    }
  }
}

/// Açılışta: telefon Android Auto'ya bağlanmış ama Android Auto uygulamayı
/// hiç istememişse yardımı bir kez göster.
Future<void> maybeShowAndroidAutoHint(BuildContext context) async {
  // Açılış ve "uygulamaya dönüldü" aynı anda sorabiliyor: pencere bir kez.
  if (_hintBusy) return;
  _hintBusy = true;
  try {
    if (!await UiChannel.instance.shouldShowAndroidAutoHint()) return;
    await UiChannel.instance.markAndroidAutoHintShown();
    if (context.mounted) await showAndroidAutoHelp(context);
  } finally {
    _hintBusy = false;
  }
}

bool _hintBusy = false;

/// Ayarlardaki kalıcı yardım satırı; yalnızca Android Auto kuruluysa görünür.
class AndroidAutoTile extends StatelessWidget {
  const AndroidAutoTile({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: UiChannel.instance.isAndroidAutoInstalled(),
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        return ListTile(
          leading: const Icon(Icons.directions_car_outlined),
          title: Text(tr('Android Auto', 'Android Auto')),
          subtitle: Text(tr(
            'Müziği arabanın ekranından seç, ara, favorile. Uygulama orada '
                'görünmüyorsa gereken tek seferlik ayar burada.',
            'Pick, search and favorite music from your car screen. If the '
                'app doesn\'t show up there, here\'s the one-time setting you need.',
          )),
          onTap: () => showAndroidAutoHelp(context),
        );
      },
    );
  }
}
