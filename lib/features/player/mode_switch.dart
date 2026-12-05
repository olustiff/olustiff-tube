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
      icon: Icon(toVideo ? Icons.videocam_outlined : Icons.headphones),
      title: Text(toVideo
          ? tr('Video moduna geçilsin mi?', 'Switch to video mode?')
          : tr('Ses moduna geçilsin mi?', 'Switch to audio mode?')),
      content: Text(
        toVideo
            ? tr('Şu an ses modundasın. Video moduna geçmek ister misin?',
                "You're in audio mode. Do you want to switch to video?")
            : tr('Şu an video modundasın. Ses moduna geçmek ister misin?',
                "You're in video mode. Do you want to switch to audio only?"),
        textAlign: TextAlign.center,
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
