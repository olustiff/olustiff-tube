import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/i18n/lang.dart';
import '../../core/ui/tv_mode.dart';
import '../../core/update/update_service.dart';
import 'settings_screen.dart';

/// "Otomatik güncelle" özelliğini bir kez tanıtan pencere.
///
/// Özellik varsayılan KAPALI (Play Koruma yeni APK'yı taramak isteyince
/// penceresi kullanıcı başka yerdeyken ekrana çıkıyor). Kimse Ayarlar'ın
/// dibine bakmadığı için güncellemeden sonraki ilk açılışta haber veriyoruz;
/// "İptal" ya da "Ayarlara git" — iki durumda da bir daha sorulmaz.
///
/// Yeni kuranlara gösterilmez: onlar zaten ilk açılışta başka şeylerle
/// uğraşıyor ve güncellemenin nasıl olduğunu henüz görmediler.
const _shownKey = 'auto_update_tip_shown';

/// Yalnızca deneme: `--dart-define=FORCE_AUTO_UPDATE_TIP=true` ile pencere
/// "gösterildi" kaydına bakmadan her açılışta çıkar (veriyi silmeden görmek için).
const _force = bool.fromEnvironment('FORCE_AUTO_UPDATE_TIP');

Future<void> maybeShowAutoUpdateTip(BuildContext context) async {
  final service = UpdateService.instance;
  if (TvMode.isTv.value || !service.silentSupported || service.autoUpdate) {
    return;
  }
  final navigator = Navigator.of(context);

  final prefs = await SharedPreferences.getInstance();
  if (!_force && (prefs.getBool(_shownKey) ?? false)) return;
  if (!await _wasUpdated()) return;
  await prefs.setBool(_shownKey, true);
  if (!context.mounted) return;

  final open = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.autorenew),
      title: Text(tr('Yeni: otomatik güncelleme', 'New: automatic updates')),
      content: Text(tr(
        'Yeni sürümler artık Wi-Fi\'da arka planda inip kendiliğinden '
            'kurulabilir: sen uygulamadan çıkınca ve müzik çalmıyorken. '
            'İstersen Ayarlar\'dan açabilirsin.',
        'New versions can now download in the background on Wi-Fi and '
            'install by themselves, when you leave the app and nothing is '
            'playing. You can turn this on in Settings.',
      )),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('İptal', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(tr('Ayarlara git', 'Go to Settings')),
        ),
      ],
    ),
  );

  if (open == true && navigator.mounted) {
    await navigator.push(MaterialPageRoute(
      builder: (_) => const SettingsScreen(scrollToUpdates: true),
    ));
  }
}

/// Uygulama en az bir kez güncellendi mi (yeni kurulum değil mi).
///
/// Android'de ilk kurulum ve son güncelleme zamanı: yeni kurulumda ikisi
/// aynı. Bilinemiyorsa göstermiyoruz.
Future<bool> _wasUpdated() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final installed = info.installTime;
    final updated = info.updateTime;
    if (installed == null || updated == null) return false;
    return updated.difference(installed) > const Duration(minutes: 1);
  } catch (_) {
    return false;
  }
}
