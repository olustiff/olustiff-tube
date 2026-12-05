import 'package:flutter/material.dart';

import '../../core/data/settings_store.dart';
import '../../core/playback/playback_client.dart';
import '../../core/playback/playback_coordinator.dart';
import '../../core/i18n/lang.dart';

/// Kalite seçimi.
///
/// Seçenekler videonun GERÇEKTEN sunduğu çözünürlüklerden üretilir; sabit bir
/// liste, 4K sunmayan bir videoda "2160p" göstermeye yol açardı. Seçim çalan
/// videoya hemen uygulanır ve oynatma konumu korunur.
///
/// Listenin başındaki "Otomatik" bir çözünürlük SABİTLEMEZ: oynatıcıya tüm
/// çözünürlükleri içeren bir manifest verilir ve o, indirme hızına göre
/// aralarında geçiş yapar.
Future<void> showQualityMenu(BuildContext context) async {
  final coordinator = PlaybackCoordinator.instance;
  final settings = SettingsStore.instance;
  final available = coordinator.availableQualities;
  final audioOnly = coordinator.audioOnly;

  if (available.isEmpty && !audioOnly) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Bu video için kalite seçeneği yok.', 'No quality options for this video.'))),
    );
    return;
  }

  final current = settings.maxHeight;

  final selected = await showModalBottomSheet<Object>(
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          // Moddan moda geçiş en üstte: düğmenin etiketi ses modunda
          // "Sadece ses" yazıyor ve kullanıcı videoya buradan geçmeyi
          // bekliyor. Seçim sonraki videolara da geçiyor; alt yazı bunu
          // söylüyor, ayrıca onay sorulmuyor.
          ListTile(
            leading: Icon(audioOnly ? Icons.videocam_outlined : Icons.headphones),
            title: Text(audioOnly
                ? tr('Video moduna geç', 'Switch to video')
                : tr('Sadece sese geç', 'Switch to audio only')),
            subtitle: Text(audioOnly
                ? tr('Görüntü de gelir. Sonraki videolar da video başlar.',
                    'Picture is streamed too. Next videos start in video mode.')
                : tr('İnternet ve pil tasarrufu. Sonraki videolar da sesli başlar.',
                    'Saves data and battery. Next videos start audio only.')),
            onTap: () => Navigator.of(context).pop(_ModeChoice()),
          ),
          if (!audioOnly) ...[
            const Divider(height: 1),
            ListTile(title: Text(tr('Video kalitesi', 'Video quality'))),
            const _AutoQualityTile(),
            for (final height in available)
              _QualityTile(
                label: '${height}p',
                selected: current == height,
                height: height,
              ),
          ],
        ],
      ),
    ),
  );

  if (selected is _ModeChoice) {
    await coordinator.toggleMode();
  } else if (selected is _QualityChoice) {
    await coordinator.setQuality(selected.height);
  }
}

/// Menüden "öteki moda geç" seçildi.
class _ModeChoice {}

/// Dropdown yerine radyo listesi kullanıldığı için seçim değerini sarmalıyoruz;
/// `null` ("Otomatik") ile bir yüksekliği aynı tipte taşıyabilmek gerekiyor.
class _QualityChoice {
  const _QualityChoice(this.height);

  final int? height;

  @override
  bool operator ==(Object other) =>
      other is _QualityChoice && other.height == height;

  @override
  int get hashCode => height.hashCode;
}

/// "Otomatik" satırı, o an gerçekten oynatılan çözünürlüğü de gösterir.
///
/// Çözünürlük ağ hızıyla birlikte değiştiği için sabit bir metin yanıltıcı
/// olurdu; değer oynatıcının anlık durumundan okunuyor.
class _AutoQualityTile extends StatelessWidget {
  const _AutoQualityTile();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlaybackState>(
      stream: PlaybackClient.shared.stateStream,
      builder: (context, snapshot) {
        final height = snapshot.data?.videoHeight ?? 0;
        return _QualityTile(
          label: tr('Otomatik', 'Auto'),
          subtitle: height > 0
              ? tr('Ağ hızına göre — şu an ${height}p', 'Based on network speed — now ${height}p')
              : tr('Ağ hızına göre ayarlanır', 'Adjusts to network speed'),
          selected: SettingsStore.instance.maxHeight == null,
          height: null,
        );
      },
    );
  }
}

class _QualityTile extends StatelessWidget {
  const _QualityTile({
    required this.label,
    required this.selected,
    required this.height,
    this.subtitle,
  });

  final String label;
  final String? subtitle;
  final bool selected;
  final int? height;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(label),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: selected
          ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary)
          : null,
      onTap: () => Navigator.of(context).pop(_QualityChoice(height)),
    );
  }
}
