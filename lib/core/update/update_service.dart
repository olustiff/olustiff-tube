import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../i18n/lang.dart';
import '../ui/tv_mode.dart';

/// Sürüm notuna konunca televizyonlar o sürümü GÖRMEZDEN geliyor.
///
/// Neden: değişikliklerin çoğu telefonu ilgilendiriyor (Android Auto,
/// yansıtma düğmesi, telefon ayarları). Televizyonda güncelleme kumandayla
/// birkaç adım ve indirme demek; hiçbir şey değiştirmeyen bir güncelleme
/// için kullanıcıyı uğraştırmanın karşılığı yok. Yayın betiği `--tv-atla`
/// ile ekliyor (bkz. tool/publish_release.sh). HTML yorumu olduğu için
/// GitHub'da görünmüyor; uygulama da notları gösterirken siliyor.
///
/// Sonraki TV'yi ilgilendiren sürüm, aradakilerin hepsini zaten taşıyor —
/// atlanan bir şey kaybolmuyor.
const tvSkipMarker = '<!-- tv: skip -->';

/// Bu sürüm bu cihaza önerilmeli mi.
bool releaseAppliesTo(String notes, {required bool isTv}) =>
    !(isTv && notes.contains(tvSkipMarker));

/// Kullanıcıya gösterilecek notlar (iç işaretler ayıklanmış).
String visibleReleaseNotes(String notes) =>
    notes.replaceAll(tvSkipMarker, '').trim();

/// Yayınlanmış bir sürüm.
class AppRelease {
  final String version;
  final String notes;
  final String apkUrl;
  final int sizeBytes;

  const AppRelease({
    required this.version,
    required this.notes,
    required this.apkUrl,
    required this.sizeBytes,
  });

  String get sizeLabel => '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Açılışta güncellemenin arka planda hazırlanmasının sonucu.
enum PrepareResult {
  /// İndirildi; kullanıcıya "Güncelle" diye sorulacak.
  ready,

  /// İndirildi; otomatik güncelleme açık, kullanıcı uygulamadan çıkınca
  /// kendiliğinden kurulacak.
  autoInstall,

  /// Ölçülü ağ (mobil veri): sormadan indirilmedi.
  metered,

  /// İndirilemedi; pencere yine de gösterilir, "Güncelle" yeniden dener.
  failed,
}

/// Uygulama içi güncelleme.
///
/// Sürümler GitHub Releases üzerinden yayınlanır: her yeni sürüm için bir
/// release oluşturup APK'yı ona eklemek yeterli. Uygulama son release'i
/// sorar, sürümü karşılaştırır, APK'yı indirir ve kurulumu başlatır.
class UpdateService extends ChangeNotifier {
  UpdateService._();

  static final UpdateService instance = UpdateService._();

  /// APK indirme ve kurulum native tarafta yapılır (Android paket yükleyici).
  static const _channel = MethodChannel('olustiff/update');
  static const _progressChannel = EventChannel('olustiff/update_progress');

  static const _repo = 'olustiff/olustiff-tube';

  /// Sürüm bilgisinin adresi. Yalnızca denemede değişir
  /// (`--dart-define=UPDATE_FEED=...`): güncellemeyi telefonda denemek için
  /// gerçek bir sürüm yayınlamak gerekmesin.
  static const _feed = String.fromEnvironment('UPDATE_FEED',
      defaultValue: 'https://api.github.com/repos/$_repo/releases/latest');

  /// "Otomatik güncelle" (Ayarlar). Native taraf da aynı anahtarı okuyor
  /// (flutter.update_auto, bkz. SelfUpdater).
  static const _autoKey = 'update_auto';

  /// "Daha sonra" denen sürüm. Açılışta aynı sürüm için tekrar tekrar
  /// sorulması rahatsız edici olurdu; kullanıcı isterse ayarlardan yine
  /// kurabilir, bir SONRAKİ sürüm çıkınca yeniden sorulur.
  static const _postponedKey = 'update_postponed_version';

  String _currentVersion = '';
  String? _postponedVersion;
  AppRelease? _available;
  bool _checking = false;
  bool _downloading = false;
  bool _installing = false;
  bool _silentSupported = false;
  bool _autoUpdate = false;
  String? _readyVersion;
  double _progress = 0;
  String? _error;

  String get currentVersion => _currentVersion;
  AppRelease? get available => _available;
  bool get isChecking => _checking;
  bool get isDownloading => _downloading;

  /// Kurulum başlatıldı; onaysız kurulumda uygulama birazdan yeniden başlar.
  bool get isInstalling => _installing;

  /// Bu cihaz güncellemeyi kullanıcıya ikinci kez sormadan kurabiliyor mu
  /// (Android 12+). Değilse Android kendi kurulum ekranını gösterir.
  bool get silentSupported => _silentSupported;

  bool get autoUpdate => _autoUpdate;

  /// Bu sürüm zaten indirilmiş mi ("Güncelle" bir iki saniyede kurar).
  bool isReady(AppRelease release) => _readyVersion == release.version;

  Future<void> setAutoUpdate(bool enabled) async {
    _autoUpdate = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoKey, enabled);
    try {
      await _channel.invokeMethod<void>('setAutoUpdate', {'enabled': enabled});
    } on PlatformException {
      // Bekleyen kurulum yoksa önemi yok.
    } on MissingPluginException {
      // Testler.
    }
  }
  double get progress => _progress;
  String? get error => _error;

  /// Bu sürüm için açılışta sormaya devam edilmeli mi.
  bool isPostponed(String version) => _postponedVersion == version;

  /// Kullanıcı "daha sonra" dedi: bu sürüm açılışta bir daha sorulmaz.
  Future<void> postpone(String version) async {
    _postponedVersion = version;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_postponedKey, version);
    notifyListeners();
  }

  Future<void> load() async {
    final info = await PackageInfo.fromPlatform();
    _currentVersion = info.version;

    final prefs = await SharedPreferences.getInstance();
    _postponedVersion = prefs.getString(_postponedKey);
    // Varsayılan KAPALI: Play Koruma yeni bir APK'yı ilk gördüğünde
    // "taransın mı" penceresini kullanıcı başka yerdeyken ekrana çıkarıyor
    // (26 Ara 2026, telefonda denendi). İsteyen Ayarlar'dan açar.
    _autoUpdate = prefs.getBool(_autoKey) ?? false;

    try {
      final info = await _channel
          .invokeMapMethod<String, Object?>('updateInfo');
      _silentSupported = info?['silentSupported'] == true;
    } on PlatformException {
      _silentSupported = false;
    } on MissingPluginException {
      _silentSupported = false;
    }

    _progressChannel.receiveBroadcastStream().listen((event) {
      final map = event as Map<Object?, Object?>;
      if (map['status'] == 'failed') {
        // Kurulum olmadı ya da kullanıcı Android'in ekranında vazgeçti
        // (o durumda ileti yok: hata göstermeye gerek yok).
        _installing = false;
        _error = map['message'] as String?;
      } else {
        _progress = (map['progress'] as num?)?.toDouble() ?? 0;
      }
      notifyListeners();
    });

    notifyListeners();
  }

  /// Cihazın işlemci mimarisi ('arm64' | 'arm32' | 'x64'). Bilinemezse null.
  Future<String?> _deviceAbi() async {
    try {
      return await _channel.invokeMethod<String>('deviceAbi');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Yeni sürüm var mı diye bakar. Sonuç [available]'da tutulur.
  Future<AppRelease?> check() async {
    _checking = true;
    _error = null;
    notifyListeners();
    try {
      // Süre sınırı şart: zayıf ağda istek asılı kalınca "kontrol ediliyor"
      // sonsuza dek dönüyor ve tekrar denemek mümkün olmuyordu.
      final response = await http
          .get(
            Uri.parse(_feed),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 404) {
        // Depo erişilemiyor ya da hiç sürüm yayınlanmamış. "En güncelsin"
        // demek yanıltıcı olurdu — kullanıcı güncelleme gelmediğini
        // sanmasın, kaynağın hazır olmadığını bilsin.
        _error = tr(
            'Sürüm kaynağına ulaşılamadı. Depo herkese açık olmalı ve '
                'en az bir sürüm yayınlanmış olmalı.',
            'Could not reach the release source. The repository must be '
                'public and have at least one published release.');
        _available = null;
        return null;
      }
      if (response.statusCode != 200) {
        throw Exception(tr('GitHub yanıtı: ${response.statusCode}',
            'GitHub response: ${response.statusCode}'));
      }

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final tag = (json['tag_name'] as String? ?? '').replaceFirst('v', '');
      final assets = (json['assets'] as List<dynamic>? ?? [])
          .cast<Map<String, dynamic>>();
      final apk = pickApkAsset(assets, await _deviceAbi());

      if (tag.isEmpty || apk.isEmpty) {
        _available = null;
        return null;
      }

      final body = json['body'] as String? ?? '';
      if (!releaseAppliesTo(body, isTv: TvMode.isTv.value)) {
        _available = null;
        return null;
      }

      final release = AppRelease(
        version: tag,
        notes: visibleReleaseNotes(body),
        apkUrl: apk['browser_download_url'] as String,
        sizeBytes: (apk['size'] as num?)?.toInt() ?? 0,
      );

      _available = isNewer(release.version, _currentVersion) ? release : null;
      return _available;
    } catch (e) {
      _error = '$e';
      return null;
    } finally {
      _checking = false;
      notifyListeners();
    }
  }

  Map<String, Object?> _args(AppRelease release) => {
        'url': release.apkUrl,
        'version': release.version,
        // Native taraf, yarım inmiş dosyayı "hazır" sanmasın diye boyutu
        // doğruluyor: eksiksiz inmişse yeniden indirilmiyor.
        'sizeBytes': release.sizeBytes,
      };

  /// Güncellemeyi pencere göstermeden önce arka planda indirir: kullanıcı
  /// "Güncelle"ye basınca indirmeyi beklemesin. Otomatik güncelleme açıksa
  /// native taraf kurulumu kullanıcı uygulamadan çıkınca yapar.
  Future<PrepareResult> prepare(AppRelease release) async {
    _downloading = true;
    _progress = 0;
    notifyListeners();
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
          'prepare', _args(release));
      if (result?['status'] == 'metered') return PrepareResult.metered;
      _readyVersion = release.version;
      return result?['autoInstall'] == true
          ? PrepareResult.autoInstall
          : PrepareResult.ready;
    } on PlatformException {
      return PrepareResult.failed;
    } on MissingPluginException {
      return PrepareResult.failed;
    } finally {
      _downloading = false;
      notifyListeners();
    }
  }

  /// Gerekirse indirir ve hemen kurar. Android 12+ onay sormaz, uygulama
  /// yeniden başlar ve "açmak için dokun" bildirimi çıkar; eski sürümlerde
  /// Android'in kurulum ekranı açılır.
  Future<void> downloadAndInstall(AppRelease release) async {
    _downloading = !isReady(release);
    _progress = 0;
    _error = null;
    notifyListeners();
    try {
      await _channel.invokeMethod<void>('downloadAndInstall', _args(release));
      _readyVersion = release.version;
      _installing = true;
    } on PlatformException catch (e) {
      _error = e.message ?? tr('Güncelleme kurulamadı', 'Could not install the update');
    } finally {
      _downloading = false;
      notifyListeners();
    }
  }
}

/// "1.2.10" > "1.2.9" gibi karşılaştırma.
///
/// Metin karşılaştırması yanlış sonuç verir ("1.10" < "1.9"), bu yüzden
/// parçalar sayıya çevrilip tek tek karşılaştırılır.
bool isNewer(String candidate, String current) {
  List<int> parse(String v) => v
      .split(RegExp(r'[.+-]'))
      .map((p) => int.tryParse(p) ?? 0)
      .toList();

  final a = parse(candidate);
  final b = parse(current);
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Cihaza uyan sürüm dosyasını seçer.
///
/// Her mimari ayrı yayınlanıyor (arm64 ~21 MB), hepsini taşıyan ortak dosya
/// ise ~53 MB. Uygun olanı bulamazsak ortak dosyaya düşülür — yanlış
/// mimarili bir APK kurdurmaktansa fazladan indirmek yeğdir.
Map<String, dynamic> pickApkAsset(
  List<Map<String, dynamic>> assets,
  String? abi,
) {
  String nameOf(Map<String, dynamic> a) => a['name'] as String? ?? '';
  final apks = assets.where((a) => nameOf(a).endsWith('.apk')).toList();
  if (apks.isEmpty) return <String, dynamic>{};

  if (abi != null) {
    for (final apk in apks) {
      if (nameOf(apk).contains('-$abi.')) return apk;
    }
  }

  for (final apk in apks) {
    if (!RegExp(r'-(arm64|arm32|x64)\.').hasMatch(nameOf(apk))) return apk;
  }
  return apks.first;
}
