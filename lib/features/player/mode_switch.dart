import 'package:flutter/material.dart';

import '../../core/i18n/lang.dart';
import '../../core/playback/playback_coordinator.dart';

/// Ses ile video modu arasında geçişi sorar, onaylanırsa geçer.
///
/// Hem üstteki Ses/Video seçicisi hem alttaki mod düğmesi bunu kullanıyor:
/// iki yerde iki farklı soru/metin görmek kafa karıştırıyordu.
///
/// Onay soruluyor çünkü seçim sonraki videolara da geçiyor (bkz.
/// SettingsStore.lastAudioOnly); yanlışlıkla bir dokunuş bundan sonraki her
/// şeyi değiştirirdi.
Future<void> confirmModeSwitch(BuildContext context) async {
  final coordinator = PlaybackCoordinator.instance;
  final toVideo = coordinator.audioOnly;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      // Ayrı bir başlık YOK: büyük yazı ayarında başlık (titleLarge bile)
      // simgenin yanında dev gibi kalıyor, üstelik alttaki cümleyi
      // tekrarlıyordu. Simge ile tek cümle aynı ölçekte büyüyor.
      icon: Icon(
        toVideo ? Icons.videocam_outlined : Icons.headphones,
        size: MediaQuery.textScalerOf(context).scale(28),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            toVideo
                ? tr('Şu an ses modundasın.\nVideo moduna geçmek ister misin?',
                    "You're in audio mode.\nSwitch to video?")
                : tr('Şu an video modundasın.\nSes moduna geçmek ister misin?',
                    "You're in video mode.\nSwitch to audio only?"),
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          // Kısa fark: ne değişir, veri açısından ne demek.
          Text(
            toVideo
                ? tr('Görüntü de oynatılır, daha fazla veri harcanır.',
                    'Picture plays too and uses more data.')
                : tr('Sadece ses çalar, daha az veri harcanır.',
                    'Plays sound only and uses less data.'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('Vazgeç', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(toVideo
              ? tr('Video moduna geç', 'Switch to video')
              : tr('Ses moduna geç', 'Switch to audio')),
        ),
      ],
    ),
  );
  if (ok == true) await coordinator.toggleMode();
}
