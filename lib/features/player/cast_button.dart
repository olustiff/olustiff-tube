import 'package:flutter/material.dart';

import '../../core/cast/cast_controller.dart';
import '../../core/cast/cast_targets.dart';
import '../../core/cast/cast_protocol.dart';
import '../../core/cast/youtube_cast_controller.dart';
import '../../core/cast/youtube_cast_protocol.dart';
import '../../core/playback/playback_coordinator.dart';
import 'cast_disconnect.dart';
import 'tv_install_guide.dart';
import '../../core/i18n/lang.dart';

/// tr("TV'ye gönder", 'Cast to TV') düğmesi.
///
/// Cihaz araması BASILDIĞINDA yapılıyor, açılışta değil: her oynatma
/// ekranında ağa yayın paketi salmak hem gereksiz hem de düğmenin bir süre
/// sonra "belirmesi" kullanıcıya tuhaf geliyor. Düğme her zaman duruyor;
/// televizyon bulunamazsa sebebini anlatan bir mesaj çıkıyor.
class CastButton extends StatelessWidget {
  const CastButton({super.key, required this.positionOf});

  /// Telefonda kalınan yer. Video televizyonda oradan devam etsin diye
  /// basıldığı anda okunuyor.
  final Duration Function() positionOf;

  @override
  Widget build(BuildContext context) {
    final cast = CastController.instance;
    final youtube = YouTubeCastController.instance;
    // İki yayın yolu da aynı düğmeyi besliyor: kullanıcı için ikisi de
    // "televizyona gönderiyorum" demek.
    return AnimatedBuilder(
      animation: Listenable.merge([cast, youtube]),
      builder: (context, _) {
        final active = cast.isCasting || youtube.isCasting;
        final name = cast.device?.name ?? youtube.device?.name;
        return IconButton(
          tooltip: active
              ? tr('$name cihazına gönderiliyor', 'Casting to $name')
              : tr("TV'ye gönder", 'Cast to TV'),
          icon: Icon(active ? Icons.cast_connected : Icons.cast),
          color: active ? Theme.of(context).colorScheme.primary : null,
          onPressed: () => showCastPicker(context, position: positionOf()),
        );
      },
    );
  }
}

/// Televizyon seçme sayfasını açar.
Future<void> showCastPicker(
  BuildContext context, {
  Duration position = Duration.zero,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _CastPicker(position: position),
  );
}

class _CastPicker extends StatefulWidget {
  const _CastPicker({required this.position});

  final Duration position;

  @override
  State<_CastPicker> createState() => _CastPickerState();
}

class _CastPickerState extends State<_CastPicker> {
  final _cast = CastController.instance;
  final _youtube = YouTubeCastController.instance;

  List<CastDevice>? _devices;
  List<YouTubeCastDevice>? _youtubeDevices;
  bool _sending = false;

  /// Her iki arama da bitti mi.
  bool get _searching => _devices == null || _youtubeDevices == null;

  @override
  void initState() {
    super.initState();
    _search();
  }

  /// İki keşif AYNI ANDA yürüyor.
  ///
  /// Sırayla çalıştırmak bekleme süresini ikiye katlıyordu ve ikisi de aynı
  /// ağ turunu bekliyor — biri diğerinin sonucuna ihtiyaç duymuyor. Sonuçlar
  /// geldikçe ayrı ayrı gösteriliyor, böylece hızlı biten liste yavaş olanı
  /// beklemiyor.
  Future<void> _search() async {
    setState(() {
      _devices = null;
      _youtubeDevices = null;
    });

    unawaited(
      _cast.search().then((found) {
        if (mounted) setState(() => _devices = found);
      }),
    );
    unawaited(
      _youtube.search().then((found) {
        if (mounted) setState(() => _youtubeDevices = found);
      }),
    );
  }

  Future<void> _send(CastDevice device) async {
    final details = PlaybackCoordinator.instance.details;
    if (details == null) return;

    setState(() => _sending = true);
    // Diğer yoldan yayın açıksa kapatılıyor: iki televizyonda birden çalan
    // ama tek kumandası olan bir durum kullanıcıya arıza gibi görünüyor.
    if (_youtube.isCasting) await _youtube.disconnect();

    final ok = await _cast.castTo(
      device,
      videoId: details.videoId,
      title: details.title,
      artist: details.uploaderName,
      thumbnailUrl: details.thumbnailUrl,
      position: widget.position,
    );
    if (!mounted) return;
    setState(() => _sending = false);

    Navigator.of(context).pop();
    // Hata mesajını oynatma ekranı gösteriyor (tek yerden), burada yalnızca
    // başarı bildiriliyor — yoksa aynı hata iki kez belirirdi.
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              '${device.name} cihazında açılıyor…',
              'Opening on ${device.name}…',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _sendToYouTube(YouTubeCastDevice device) async {
    final details = PlaybackCoordinator.instance.details;
    if (details == null) return;

    setState(() => _sending = true);
    if (_cast.isCasting) await _cast.disconnect();

    final ok = await _youtube.castTo(
      device,
      videoId: details.videoId,
      title: details.title,
      thumbnailUrl: details.thumbnailUrl,
      position: widget.position,
      length: details.durationSeconds > 0
          ? Duration(seconds: details.durationSeconds)
          : null,
    );
    if (!mounted) return;
    setState(() => _sending = false);

    Navigator.of(context).pop();
    final messenger = ScaffoldMessenger.of(context);
    if (ok) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              "${device.name} · YouTube'da açılıyor…",
              '${device.name} · Opening in YouTube…',
            ),
          ),
        ),
      );
    } else {
      // Bu yolun hatasını oynatma ekranı izlemiyor; burada gösterilmezse
      // kullanıcı hiçbir şey olmadığını sanır.
      final error = _youtube.lastError;
      _youtube.clearError();
      if (error != null) {
        messenger.showSnackBar(SnackBar(content: Text(error)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices ?? const <CastDevice>[];
    final youtubeDevices = _youtubeDevices ?? const <YouTubeCastDevice>[];
    // İki keşif AYNI televizyonu bulabiliyor; listeye tek satır olarak
    // giriyor. Gerekçesi [mergeCastTargets] belgesinde.
    final targets = mergeCastTargets(youtubeDevices, devices);
    final nothingFound = !_searching && targets.isEmpty;

    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(tr("TV'ye gönder", 'Cast to TV')),
            trailing: _sending
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    tooltip: tr('Yeniden ara', 'Search again'),
                    icon: const Icon(Icons.refresh),
                    onPressed: _searching ? null : _search,
                  ),
          ),
          if (_cast.isCasting)
            ListTile(
              leading: const Icon(Icons.cast_connected),
              title: Text(_cast.device!.name),
              subtitle: Text(
                tr(
                  'Şu an bu cihaza gönderiliyor',
                  'Casting to this device now',
                ),
              ),
              trailing: TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  showCastDisconnectOptions(context);
                },
                child: Text(tr('Yayını bitir', 'Stop casting')),
              ),
            ),
          if (_youtube.isCasting)
            ListTile(
              leading: const Icon(Icons.smart_display),
              title: Text(_youtube.device!.name),
              subtitle: Text(
                tr(
                  "Şu an televizyonun YouTube'unda",
                  "Playing in the TV's YouTube app",
                ),
              ),
              trailing: TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  _youtube.disconnect();
                },
                child: Text(tr('Yayını bitir', 'Stop casting')),
              ),
            ),

          if (targets.isNotEmpty) ...[
            _SectionHeader(
              title: tr('Televizyonlar', 'TVs'),
              subtitle: tr(
                'Sarma, oynat/duraklat ve ses telefondan',
                'Seek, play/pause and volume from your phone',
              ),
            ),
            for (final target in targets)
              _TargetTile(
                target: target,
                enabled: !_sending,
                onSendToYouTube: _sendToYouTube,
                onSendToApp: _send,
              ),
          ],

          if (_searching)
            ListTile(
              leading: const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              title: Text(tr('Televizyon aranıyor…', 'Searching for TVs…')),
            ),
          if (nothingFound) const _NoDevicesFound(),
        ],
      ),
    );
  }
}

/// Listedeki tek bir televizyon.
///
/// Televizyonda İKİ yol da varsa (oLusTifF alıcısı ve kendi YouTube'u)
/// dokununca hangisiyle açılacağı SORULUYOR. Eskiden satıra dokunmak
/// sessizce YouTube'u açıyor, oLusTifF yalnızca satırın sağındaki küçük bir
/// düğmeydi; kullanıcı bunun ne olduğunu anlamıyordu (geri bildirim, 10 Ara
/// 2026). Tek yol varsa sormadan o açılıyor.
class _TargetTile extends StatelessWidget {
  const _TargetTile({
    required this.target,
    required this.enabled,
    required this.onSendToYouTube,
    required this.onSendToApp,
  });

  final CastTarget target;
  final bool enabled;
  final void Function(YouTubeCastDevice) onSendToYouTube;
  final void Function(CastDevice) onSendToApp;

  @override
  Widget build(BuildContext context) {
    final youtube = target.youtube;
    final ours = target.ours;

    final subtitle = target.hasBoth
        ? tr(
            '${target.host} · oLusTifF ya da YouTube ile',
            '${target.host} · With oLusTifF or YouTube',
          )
        : youtube != null
        ? tr(
            "${target.host} · YouTube ile (oLusTifF bulunamadı)",
            '${target.host} · With YouTube (oLusTifF not found)',
          )
        : tr(
            '${target.host} · oLusTifF alıcısı',
            '${target.host} · oLusTifF receiver',
          );

    // Seçim penceresindeki seçeneklerle AYNI kutu: düz liste satırı
    // basılabileceği anlaşılmayan düz yazı gibi duruyordu.
    final box = _PathOption(
      icon: youtube != null ? Icons.smart_display_outlined : Icons.tv,
      title: target.name,
      detail: subtitle,
      primary: false,
      onTap: !enabled
          ? null
          : () async {
              // Yalnızca oLusTifF var: sorulacak bir şey yok.
              if (youtube == null) {
                onSendToApp(ours!);
                return;
              }
              // YouTube varsa HER ZAMAN soruluyor; oLusTifF bulunamadıysa
              // üstteki seçenek kurulum rehberine götürüyor. Kurulum ayrı
              // bir düğme olarak TV listesinde duruyordu ve yeri yanlış
              // geliyordu: karar bu pencerede veriliyor (geri bildirim,
              // 10 Ara 2026).
              final choice = await _askPath(
                context,
                target.name,
                oursFound: ours != null,
              );
              if (!context.mounted) return;
              switch (choice) {
                case _Path.app:
                  onSendToApp(ours!);
                case _Path.install:
                  await showTvInstallGuide(context, target.name);
                case _Path.youtube:
                  onSendToYouTube(youtube);
                case null:
                  break;
              }
            },
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: box,
    );
  }
}

enum _Path { app, install, youtube }

/// "oLusTifF ile mi, YouTube ile mi?" — üstte oLusTifF, altta YouTube.
///
/// Seçenekler dolgulu, köşeleri yuvarlak kutular: düz liste satırı olarak
/// düz yazıdan ayırt edilmiyor, basılabileceği anlaşılmıyordu.
///
/// [oursFound] yanlışsa televizyonda oLusTifF cevap vermedi: üstteki seçenek
/// kurulum rehberini açıyor. Kesin "kurulu değil" denmiyor — kurulu ama hiç
/// açılmamış uygulama da cevap vermiyor.
Future<_Path?> _askPath(
  BuildContext context,
  String tvName, {
  required bool oursFound,
}) {
  return showDialog<_Path>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tvName),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (oursFound)
            _PathOption(
              icon: Icons.tv,
              title: tr('oLusTifF ile', 'With oLusTifF'),
              detail: tr(
                'Televizyondaki oLusTifF uygulamasında açılır. Reklam yok.',
                'Opens in the oLusTifF app on the TV. No ads.',
              ),
              primary: true,
              onTap: () => Navigator.of(context).pop(_Path.app),
            )
          else
            _PathOption(
              icon: Icons.download_outlined,
              title: tr('oLusTifF ile', 'With oLusTifF'),
              detail: tr(
                'Bu TV\'de oLusTifF bulunamadı. Reklamsız izlemek için '
                    'kurmaya dokun.',
                "oLusTifF wasn't found on this TV. Tap to install it and "
                    'watch without ads.',
              ),
              primary: true,
              onTap: () => Navigator.of(context).pop(_Path.install),
            ),
          const SizedBox(height: 12),
          _PathOption(
            icon: Icons.smart_display_outlined,
            title: tr('YouTube ile', 'With YouTube'),
            detail: tr(
              "Televizyonun kendi YouTube uygulamasında açılır. YouTube'un "
                  'reklamları çıkabilir.',
              "Opens in the TV's own YouTube app. YouTube's ads may show.",
            ),
            primary: false,
            onTap: () => Navigator.of(context).pop(_Path.youtube),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Vazgeç', 'Cancel')),
        ),
      ],
    ),
  );
}

class _PathOption extends StatelessWidget {
  const _PathOption({
    required this.icon,
    required this.title,
    required this.detail,
    required this.primary,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String detail;
  final bool primary;

  /// null: devre dışı (gönderim sürerken).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = primary
        ? scheme.primaryContainer
        : scheme.surfaceContainerHighest;
    final foreground = primary ? scheme.onPrimaryContainer : scheme.onSurface;
    final text = Theme.of(context).textTheme;

    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(icon, color: foreground, size: 28),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: text.titleMedium?.copyWith(
                          color: foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        style: text.bodySmall?.copyWith(color: foreground),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: foreground),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Listenin başlığı.
///
/// Alt başlık, kullanıcının seçmeden ÖNCE ne alacağını söylüyor: bir zamanlar
/// iki ayrı grup vardı ve hangisinin sarma verdiği ancak gönderdikten sonra
/// anlaşılıyordu.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          Text(subtitle, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// Hiçbir televizyon bulunamadığında.
///
/// Sessizce boş liste göstermek en sık karşılaşılan iki sebebi (uygulama
/// televizyonda açık değil, ya da ağ cihazların birbirini görmesini
/// engelliyor) gizlerdi.
class _NoDevicesFound extends StatelessWidget {
  const _NoDevicesFound();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tv_off),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr('TV bulunamadı', 'No TV found'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            tr(
              '• İki cihaz da AYNI Wi-Fi ağında olmalı.\n'
                  "• Televizyonun kendi YouTube'una gönderebilmek için televizyon "
                  'açık olmalı (uyku modunda cevap vermez).\n'
                  '• Bazı modemler 2.4 GHz ve 5 GHz ağlarındaki cihazların '
                  'birbirini görmesini engeller; ikisini de aynı banda alıp '
                  'tekrar deneyin.',
              '• Both devices must be on the SAME Wi-Fi network.\n'
                  "• To cast to the TV's own YouTube app, the TV must be on "
                  "(it doesn't respond in sleep mode).\n"
                  '• Some routers block devices on the 2.4 GHz and 5 GHz networks '
                  'from seeing each other; put both on the same band and '
                  'try again.',
            ),
          ),
        ],
      ),
    );
  }
}

/// Sonucu beklenmeyen işler için; hata yutulmasın diye günlüğe yazılıyor.
void unawaited(Future<void> future) {
  future.catchError((Object e) {
    debugPrint('cast: arama başarısız: $e');
  });
}
