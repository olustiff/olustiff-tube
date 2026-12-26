import 'package:flutter/material.dart';

import '../../core/i18n/lang.dart';
import '../../core/update/update_service.dart';

/// Uygulama açılışında yeni sürümü haber veren pencere.
///
/// Denetim arka planda ve sessizce yapılır: ağ yoksa ya da sürüm kaynağına
/// ulaşılamıyorsa kullanıcı hiçbir şey görmez — açılışta hata penceresiyle
/// karşılaşmak can sıkıcı olurdu.
class UpdatePrompt {
  /// Uygulama bu açılışta zaten sordu mu. Ana ekran yeniden kurulduğunda
  /// (tema değişimi, geri dönüş) tekrar sormamak için.
  static bool _askedThisSession = false;

  /// Yeni sürüm varsa pencereyi gösterir. Çağıran beklemek zorunda değildir.
  /// Bir şey gösterdiyse true: o açılışta başka pencere üst üste binmesin.
  static Future<bool> maybeShow(BuildContext context) async {
    if (_askedThisSession) return false;
    _askedThisSession = true;

    final service = UpdateService.instance;
    final release = await service.check();

    // Sürüm yok, hata var ya da kullanıcı bu sürümü zaten ertelemiş.
    if (release == null || service.error != null) return false;
    if (service.isPostponed(release.version)) return false;

    // Önce sessizce indir: pencere çıktığında güncelleme hazır olsun,
    // "Güncelle" bir iki saniyede kursun.
    final prepared = await service.prepare(release);
    if (!context.mounted) return false;

    if (prepared == PrepareResult.autoInstall) {
      // Otomatik güncelleme: sormuyoruz. Uygulamadan çıkınca ve müzik
      // çalmıyorken kendiliğinden kurulur; isteyen hemen kurabilir.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(tr(
              'Sürüm ${release.version} hazır. Uygulamadan çıkınca kendiliğinden kurulacak.',
              'Version ${release.version} is ready. It will install when you leave the app.')),
          action: SnackBarAction(
            label: tr('Şimdi kur', 'Install now'),
            onPressed: () => service.downloadAndInstall(release),
          ),
        ),
      );
      return true;
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(release: release),
    );
    return true;
  }
}

/// İndirme ilerlemesini de gösteren pencere: kullanıcı "güncelle" dedikten
/// sonra pencere kapanıp ortada kalmasın, işin bittiğini görsün.
class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.release});

  final AppRelease release;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  final _service = UpdateService.instance;

  /// Pencere açık kalır: Android 12+ onay sormadan kurar ve uygulama
  /// yeniden başlar; eski sürümlerde Android'in ekranı üstte açılır,
  /// vazgeçilirse pencere düğmeleriyle geri gelir.
  Future<void> _update() async {
    await _service.downloadAndInstall(widget.release);
  }

  Future<void> _later() async {
    await _service.postpone(widget.release.version);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;

    return AnimatedBuilder(
      animation: _service,
      builder: (context, _) {
        final downloading = _service.isDownloading;
        final installing = _service.isInstalling;
        final busy = downloading || installing;
        final error = _service.error;

        return AlertDialog(
          icon: const Icon(Icons.system_update),
          title: Text(_service.isReady(release)
              ? tr('Güncelleme hazır', 'Update ready')
              : tr('Yeni sürüm hazır', 'New version available')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Sürüm ${release.version} • ${release.sizeLabel}',
                    'Version ${release.version} • ${release.sizeLabel}'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (release.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: SingleChildScrollView(
                    child: Text(
                      release.notes.trim(),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ),
              ],
              if (downloading) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _service.progress),
                const SizedBox(height: 8),
                Text(tr('İndiriliyor… %${(_service.progress * 100).round()}',
                    'Downloading… ${(_service.progress * 100).round()}%')),
              ] else if (installing) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(tr(
                    'Kuruluyor… Uygulama kapanıp yeniden açılacak; açılmazsa simgesinden aç.',
                    "Installing… The app will close and reopen; if it doesn't, open it from its icon.")),
              ] else if (error != null) ...[
                const SizedBox(height: 12),
                Text(
                  tr('Kurulamadı: $error', "Couldn't install: $error"),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: busy
              ? const []
              : [
                  TextButton(
                    onPressed: _later,
                    child: Text(tr('Daha sonra', 'Later')),
                  ),
                  FilledButton.icon(
                    onPressed: _update,
                    icon: const Icon(Icons.download),
                    label: Text(tr('Güncelle', 'Update')),
                  ),
                ],
        );
      },
    );
  }
}
