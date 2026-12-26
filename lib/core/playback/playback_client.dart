import 'package:flutter/services.dart';

/// Native ExoPlayer/Media3 oturumunun anlık durumu.
class PlaybackState {
  final Duration position;
  final Duration? duration;
  final Duration bufferedPosition;
  final bool isPlaying;
  final bool playWhenReady;
  final bool isBuffering;
  final bool isEnded;

  /// İçerik canlı yayın mı. Süre bilinmiyor olmasıyla karıştırılmamalı:
  /// yeni medya hazırlanırken de süre henüz gelmemiş olur.
  final bool isLive;

  /// Kullanıcının seçtiği mod. Uygulama bunu kendiliğinden değiştirmez —
  /// sesli modda başlayan bir oynatma asla video moduna atlamaz.
  final bool audioOnly;
  final double speed;

  /// Kuyruk durumu native tarafta tutulur (ekran kapalıyken de ilerlemeli),
  /// bu yüzden arayüz onu buradan okur.
  final int queueIndex;
  final int queueSize;

  /// Gerçek çalma sırası (kuyruk indeksleri).
  ///
  /// Karıştırma kapalıyken 0,1,2… ile aynı; açıkken karışık sırayı taşır.
  /// Arayüz "sırada" listesini bundan diziyor — orijinal listeyi göstermek,
  /// kullanıcıya çalmayacak bir video göstermek demekti.
  final List<int> queueOrder;
  final bool autoplay;
  final String repeatMode;
  final bool shuffle;
  final String? qualityLabel;
  final String? currentVideoId;
  final int videoWidth;
  final int videoHeight;

  /// Geçerli medyanın ilk karesi çizildi mi. false ise yüzeyde hâlâ ÖNCEKİ
  /// videonun karesi durur; arayüz onun yerine kapak göstermeli.
  final bool hasVideoFrame;

  const PlaybackState({
    this.position = Duration.zero,
    this.duration,
    this.bufferedPosition = Duration.zero,
    this.isPlaying = false,
    this.playWhenReady = false,
    this.isBuffering = false,
    this.isEnded = false,
    this.isLive = false,
    this.audioOnly = false,
    this.speed = 1.0,
    this.queueIndex = -1,
    this.queueSize = 0,
    this.queueOrder = const [],
    this.autoplay = true,
    this.repeatMode = 'off',
    this.shuffle = false,
    this.qualityLabel,
    this.currentVideoId,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.hasVideoFrame = false,
  });

  bool get hasNext => queueIndex + 1 < queueSize;
  bool get hasPrevious => queueIndex > 0;

  double get aspectRatio =>
      (videoWidth > 0 && videoHeight > 0) ? videoWidth / videoHeight : 16 / 9;

  factory PlaybackState.fromMap(Map<Object?, Object?> map) {
    Duration ms(Object? value) =>
        Duration(milliseconds: (value as num?)?.toInt() ?? 0);

    final rawDuration = map['durationMs'] as num?;

    return PlaybackState(
      position: ms(map['positionMs']),
      duration: rawDuration == null
          ? null
          : Duration(milliseconds: rawDuration.toInt()),
      bufferedPosition: ms(map['bufferedPositionMs']),
      isPlaying: map['isPlaying'] as bool? ?? false,
      playWhenReady: map['playWhenReady'] as bool? ?? false,
      isBuffering: map['isBuffering'] as bool? ?? false,
      isEnded: map['isEnded'] as bool? ?? false,
      isLive: map['isLive'] as bool? ?? false,
      audioOnly: map['audioOnly'] as bool? ?? false,
      speed: (map['speed'] as num?)?.toDouble() ?? 1.0,
      queueIndex: (map['queueIndex'] as num?)?.toInt() ?? -1,
      queueSize: (map['queueSize'] as num?)?.toInt() ?? 0,
      queueOrder: (map['queueOrder'] as List<Object?>?)
              ?.whereType<num>()
              .map((e) => e.toInt())
              .toList(growable: false) ??
          const [],
      autoplay: map['autoplay'] as bool? ?? true,
      repeatMode: map['repeatMode'] as String? ?? 'off',
      shuffle: map['shuffle'] as bool? ?? false,
      qualityLabel: map['qualityLabel'] as String?,
      currentVideoId: map['currentVideoId'] as String?,
      videoWidth: (map['videoWidth'] as num?)?.toInt() ?? 0,
      videoHeight: (map['videoHeight'] as num?)?.toInt() ?? 0,
      hasVideoFrame: map['hasVideoFrame'] as bool? ?? false,
    );
  }
}

/// Native oynatma servisinin Dart yüzü.
class PlaybackClient {
  PlaybackClient({MethodChannel? methodChannel, EventChannel? eventChannel})
      : _method = methodChannel ?? const MethodChannel('olustiff/player'),
        _events = eventChannel ?? const EventChannel('olustiff/player_events');

  /// Uygulama genelinde paylaşılan örnek.
  ///
  /// Native tarafta tek bir player ve tek bir olay kanalı var; her ekranın
  /// kendi istemcisini kurması aynı kanala birden fazla abonelik açar ve
  /// öncekini iptal ettirir. Testlerde kendi kanallarınla ayrı bir örnek
  /// oluşturabilirsin.
  static final PlaybackClient shared = PlaybackClient();

  final MethodChannel _method;
  final EventChannel _events;

  Stream<dynamic>? _rawEvents;

  /// Durum akışı.
  ///
  /// `receiveBroadcastStream()` her çağrıldığında YENİ bir kanal aboneliği
  /// kurar ve native taraftaki `onListen`/`onCancel` bir öncekini iptal
  /// ettirir; bu yüzden ham akış bir kez alınıp saklanıyor. Kendisi zaten bir
  /// broadcast akışı olduğundan üzerine `asBroadcastStream()` EKLENMİYOR:
  /// o sarmalayıcı tek bir kaynak aboneliğini kendi denetimindeki bir
  /// denetleyiciye aktarıyor ve sonradan katılan dinleyicilere (oynatma ekranı
  /// açıldığında kurulan `StreamBuilder`) olay akmayabiliyordu — televizyonda
  /// konum göstergesi bu yüzden donuk kalıyordu.
  Stream<PlaybackState> get stateStream =>
      (_rawEvents ??= _events.receiveBroadcastStream())
          .map((e) => PlaybackState.fromMap(e as Map<Object?, Object?>));

  Future<void> play({
    required String audioUrl,
    String? videoUrl,
    required String title,
    String? artist,
    String? artworkUrl,
    required bool audioOnly,
    bool isLive = false,
  }) {
    return _method.invokeMethod<void>('play', {
      'audioUrl': audioUrl,
      'videoUrl': videoUrl,
      'title': title,
      'artist': artist,
      'artworkUrl': artworkUrl,
      'audioOnly': audioOnly,
      'isLive': isLive,
    });
  }

  /// Modu kullanıcının açık isteğiyle değiştirir; oynatma konumu korunur.
  ///
  /// Yeni kaynaklar da gönderilir: sesli modda çözülmüş bir medyanın video
  /// adresi yoktur, videoya geçerken yeniden çözülüp verilmesi gerekir.
  Future<void> setAudioOnly(
    bool audioOnly, {
    String? videoUrl,
    String? audioUrl,
  }) =>
      _method.invokeMethod<void>('setAudioOnly', {
        'audioOnly': audioOnly,
        'videoUrl': videoUrl,
        'audioUrl': audioUrl,
      });

  /// İndirilmiş bir dosyayı oynatır.
  Future<void> playLocal({
    required String path,
    required String title,
    String? artist,
    required bool audioOnly,
  }) =>
      _method.invokeMethod<void>('playLocal', {
        'path': path,
        'title': title,
        'artist': artist,
        'audioOnly': audioOnly,
      });

  /// Kalite tercihini native tarafa bildirir; `null` = "Otomatik".
  ///
  /// Kuyrukta sıradakine geçiş native tarafta yapıldığı için (ekran kapalıyken
  /// de ilerlemeli) tercih orada da bilinmek zorunda.
  /// Ses yükseltme kazancını ayarlar (milibel; 0 = kapalı).
  Future<void> setLoudnessBoost(int millibels) =>
      _method.invokeMethod<void>('setLoudnessBoost', {'millibels': millibels});

  /// Ekolayzer ayarını çalan sese uygular.
  /// [bands] cihazın bant sırasıyla; [bass] ve [treble] ton ayarı. Hepsi
  /// milibel (100 mB = 1 dB), 0 = normal.
  Future<void> setEqualizer({
    required bool enabled,
    required List<int> bands,
    required int bass,
    required int treble,
  }) =>
      _method.invokeMethod<void>('setEqualizer', {
        'enabled': enabled,
        'bands': bands,
        'bass': bass,
        'treble': treble,
      });

  /// Cihazın ekolayzer bilgisi (bant frekansları, seviye aralığı).
  Future<Map<String, dynamic>> equalizerInfo() async {
    final raw = await _method.invokeMethod<Map<Object?, Object?>>('getEqualizerInfo');
    return raw?.map((k, v) => MapEntry(k.toString(), v)) ?? const {};
  }

  Future<void> setMaxHeight(int? maxHeight) =>
      _method.invokeMethod<void>('setMaxHeight', {'maxHeight': maxHeight});

  /// Kaynakları değiştirir (kalite seçimi); konum ve mod korunur.
  Future<void> replaceSources({String? videoUrl, String? audioUrl}) =>
      _method.invokeMethod<void>('replaceSources', {
        'videoUrl': videoUrl,
        'audioUrl': audioUrl,
      });

  /// Oynatmayı sürdürür.
  ///
  /// Ses odağı başkasındaysa (süren telefon araması) oynatma HEMEN başlamaz;
  /// istek saklanır ve arama bitince kendiliğinden çalar. Böyle bir erteleme
  /// olduysa true döner — arayüz kullanıcıya durumu söyleyebilir.
  Future<bool> resume() async =>
      await _method.invokeMethod<bool>('resume') ?? false;

  Future<void> pause() => _method.invokeMethod<void>('pause');

  Future<void> seekTo(Duration position) => _method
      .invokeMethod<void>('seekTo', {'positionMs': position.inMilliseconds});

  Future<void> setSpeed(double speed) =>
      _method.invokeMethod<void>('setSpeed', {'speed': speed});

  Future<void> stop() => _method.invokeMethod<void>('stop');

  /// Video ekranı açıldığında dokuyu bağlar; dönen id `Texture` widget'ına
  /// verilir.
  Future<int> attachVideoTexture() async =>
      await _method.invokeMethod<int>('attachVideoTexture') ?? 0;

  /// Görüntüyü ayırır; oynatma (ses) etkilenmez.
  Future<void> detachVideoTexture() =>
      _method.invokeMethod<void>('detachVideoTexture');

  /// Kuyruğu native tarafa yükler. Otomatik geçiş orada yaşadığı için ekran
  /// kapalıyken de sıradakine geçilir.
  Future<void> setQueue(List<Map<String, Object?>> items, int index) =>
      _method.invokeMethod<void>('setQueue', {'items': items, 'index': index});

  /// SponsorBlock'u açar/kapatır.
  Future<void> setSponsorBlock(bool enabled) =>
      _method.invokeMethod<void>('setSponsorBlock', {'enabled': enabled});

  Future<void> setAutoplay(bool enabled) =>
      _method.invokeMethod<void>('setAutoplay', {'enabled': enabled});

  Future<void> next() => _method.invokeMethod<void>('next');

  Future<void> previous() => _method.invokeMethod<void>('previous');

  Future<void> playQueueIndex(int index) =>
      _method.invokeMethod<void>('playQueueIndex', {'index': index});

  /// 'off' | 'one' | 'all'
  Future<void> setRepeatMode(String mode) =>
      _method.invokeMethod<void>('setRepeatMode', {'mode': mode});

  Future<void> setShuffle(bool enabled) =>
      _method.invokeMethod<void>('setShuffle', {'enabled': enabled});

  /// Bluetooth ses aygıtı bağlanınca otomatik çalma.
  Future<void> setBluetoothAutoPlay(bool enabled) => _method
      .invokeMethod<void>('setBluetoothAutoPlay', {'enabled': enabled});

  /// Otomatik çalmayı kulaklık bağlamadan dener.
  /// Başarılıysa null, değilse sorunu anlatan metin döner.
  Future<String?> testBluetoothAutoPlay() =>
      _method.invokeMethod<String>('testBluetoothAutoPlay');

  /// Bluetooth bağlanınca çalacak parçayı kaydeder.
  Future<void> rememberLastPlayed({
    required String videoId,
    required String title,
    String? artist,
  }) =>
      _method.invokeMethod<void>('rememberLastPlayed', {
        'videoId': videoId,
        'title': title,
        'artist': artist,
      });
}
