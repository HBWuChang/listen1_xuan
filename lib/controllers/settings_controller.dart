// ignore_for_file: non_constant_identifier_names

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hive/hive.dart';

import 'package:path/path.dart' as p;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:listen1_xuan/controllers/controllers.dart';
import 'package:listen1_xuan/models/websocket_message.dart';
import 'package:listen1_xuan/play.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:listen1_xuan/models/Track.dart';
import 'package:window_manager/window_manager.dart';

import '../constants/const.dart';
import '../global_settings_animations.dart';
import '../provider/kugou.dart';
import '../main.dart';
import '../models/AudioQualityOfBL.dart';
import '../models/Equalizer/EqSetting.dart';
import '../models/Playlist.dart';
import '../models/SongReplaceSettings.dart';
import '../provider/bilibili.dart';
import '../provider/netease.dart';
import '../provider/qq.dart';
import '../provider/loweb.dart' as music_providers;
import '../settings.dart';
import '../services/audio_metadata_store.dart';
import '../services/app_logger.dart';
import '../services/repository_document.dart';
import '../models/audio_metadata.dart';
import '../utils/totp.dart';

class SettingsController extends GetxController {
  static const String logLevelKey = 'logLevel';
  AppLogLevel get logLevel => AppLogLevel.fromSetting(settings[logLevelKey]);
  set logLevel(AppLogLevel value) {
    appLogLevel = value;
    settings[logLevelKey] = value.name;
  }

  // Kept outside the settings map so cloud settings never contain the secret.
  static const String totpLocalKey = 'totp_local_account';
  Future<TotpAccount?> getTotpAccount() async {
    final value = await getString(totpLocalKey);
    return value == null ? null : TotpAccount.decode(value);
  }
  Future<void> saveTotpAccount(TotpAccount? account) async {
    if (account == null) {
      await remove(key: totpLocalKey);
    } else {
      await setString(totpLocalKey, account.encode());
    }
  }

  static const String hiveStoreKey = 'hive_store';
  static const String predictiveBackAlwaysFromLeftKey =
      'predictiveBackAlwaysFromLeft';
  bool get predictiveBackAlwaysFromLeft =>
      settings[predictiveBackAlwaysFromLeftKey] as bool? ?? false;
  set predictiveBackAlwaysFromLeft(bool value) {
    settings[predictiveBackAlwaysFromLeftKey] = value;
  }

  static const String loudnessNormalizationKey = 'loudnessNormalization';
  bool get loudnessNormalization => settings[loudnessNormalizationKey] as bool? ?? true;
  set loudnessNormalization(bool value) {
    settings[loudnessNormalizationKey] = value;
  }
  static const String otherPlatformLoudnessGainKey = 'otherPlatformLoudnessGain';
  double get otherPlatformLoudnessGain => AudioMetadata.validOtherPlatformGain(
      settings[otherPlatformLoudnessGainKey]);
  set otherPlatformLoudnessGain(double value) {
    if (!value.isFinite || value < 0 || value > 1) {
      throw ArgumentError.value(value, 'value', '音量系数必须在 0～1 之间');
    }
    settings[otherPlatformLoudnessGainKey] = value;
  }
  static const String lyricHiveStoreKey = 'lyric_store';
  bool useHive = false;
  Box<dynamic>? box;
  Box<dynamic>? lyricBox;
  final prefs = SharedPreferencesAsync();
  final settings = <String, dynamic>{}.obs;
  final Completer<void> _dioInitCompleter = Completer<void>();
  Future<void> get dioInitFuture => _dioInitCompleter.future;
  static const String lyricBorderRadiusHKey = 'lyric_border_radius_h';
  static const String lyricBorderRadiusVKey = 'lyric_border_radius_v';
  double get lyricBorderRadiusH => settings[lyricBorderRadiusHKey] ?? 20.0;
  set lyricBorderRadiusH(double value) {
    settings[lyricBorderRadiusHKey] = value;
  }

  double get lyricBorderRadiusV => settings[lyricBorderRadiusVKey] ?? 48.0;
  set lyricBorderRadiusV(double value) {
    settings[lyricBorderRadiusVKey] = value;
  }

  double get lyricBorderRadius =>
      globalHorizon ? lyricBorderRadiusH : lyricBorderRadiusV.w;

  static const String cacheNamedMethodKey = 'cache_named_method';
  static const String cacheNamedDedupMethodKey = 'cache_dedup_method';
  static const String cacheNamedIfEmptyRepKey = 'cache_if_empty';
  static const String cacheNamedConKey = 'cache_named_connection';
  static const String cacheNamedUnUseableRepKey = 'cache_unuseable_rep';
  static const String cacheDirectoryPathKey = 'cache_directory_path';
  static const String cacheRetainMetadataKey = 'cache_retain_metadata';

  String get cacheDirectoryPath =>
      (settings[cacheDirectoryPathKey] as String? ?? '').trim();

  set cacheDirectoryPath(String value) {
    settings[cacheDirectoryPathKey] = value.trim();
  }

  bool get cacheRetainMetadata =>
      settings[cacheRetainMetadataKey] as bool? ?? false;

  set cacheRetainMetadata(bool value) {
    settings[cacheRetainMetadataKey] = value;
  }

  List<int> get cacheNamedMethod =>
      List<int>.from(settings[cacheNamedMethodKey] ?? [1, 2]);

  set cacheNamedMethod(List<int> value) {
    if (value.isEmpty) {
      value = [1, 2];
    }
    settings[cacheNamedMethodKey] = value;
  }

  int get cacheDedupMethod => settings[cacheNamedDedupMethodKey] ?? 0;
  set cacheDedupMethod(int value) {
    settings[cacheNamedDedupMethodKey] = value;
  }

  String get cacheIfEmptyRep => settings[cacheNamedIfEmptyRepKey] ?? '';
  set cacheIfEmptyRep(String value) {
    settings[cacheNamedIfEmptyRepKey] = value;
  }

  String get cacheNamedConnection => settings[cacheNamedConKey] ?? '-';
  set cacheNamedConnection(String value) {
    settings[cacheNamedConKey] = value;
  }

  String get cacheUnUseableRep => settings[cacheNamedUnUseableRepKey] ?? '·';
  set cacheUnUseableRep(String value) {
    for (var char in cacheUnUseableRepUnUseable.split('')) {
      if (value.contains(char)) {
        value = value.replaceAll(char, '');
      }
    }
    settings[cacheNamedUnUseableRepKey] = value;
  }

  static const String windowsProxyKey = 'proxy';
  String get windowsProxyAddr => settings[windowsProxyKey] ?? '';
  set windowsProxyAddr(String value) {
    settings[windowsProxyKey] = value;
  }

  static const String tryShowLyricInNotificationKey =
      'tryShowLyricInNotification';
  static const String tryShowLyricInNotificationUseTitleKey =
      'tryShowLyricInNotificationUseTitle';
  bool get tryShowLyricInNotification =>
      settings[tryShowLyricInNotificationKey] ?? true;
  set tryShowLyricInNotification(bool value) {
    settings[tryShowLyricInNotificationKey] = value;
    if (!value && isAndroid) {
      change_playback_state(null, onDisableLyricUpdate: true);
    }
  }

  bool get tryShowLyricInNotificationInTitle =>
      settings[tryShowLyricInNotificationUseTitleKey] ?? false;
  set tryShowLyricInNotificationInTitle(bool value) {
    settings[tryShowLyricInNotificationUseTitleKey] = value;
    if (!value && !isAndroid) {
      change_playback_state(null, onDisableLyricUpdate: true);
    }
  }

  static const String lyricBackgroundBlurRadiusKey =
      'lyricBackgroundBlurRadius';
  final RxnDouble lyricBackgroundBlurRadiusRx = RxnDouble();
  double get lyricBackgroundBlurRadius =>
      lyricBackgroundBlurRadiusRx.value ?? (globalHorizon ? 20.0 : 10.0);
  set lyricBackgroundBlurRadius(double value) {
    settings[lyricBackgroundBlurRadiusKey] = value;
  }

  static const String globalLyricDelayKey = 'globalLyricDelay';
  double get globalLyricDelay => settings[globalLyricDelayKey] ?? 0.0;
  set globalLyricDelay(double value) {
    settings[globalLyricDelayKey] = value;
  }

  var showLyricTranslation = true.obs; // 歌词翻译显示设置
  // var hideOrMinimize = false.obs;
  bool get hideOrMinimize => settings['hideOrMinimize'] ?? true;
  set hideOrMinimize(bool value) {
    settings['hideOrMinimize'] = value;
  }

  static const String disableOpacityInLyricPageKey =
      'disableOpacityInLyricPage';
  final RxBool disableOpacityInLyricPageRx = false.obs;
  bool get disableOpacityInLyricPage => disableOpacityInLyricPageRx.value;
  set disableOpacityInLyricPage(bool value) {
    settings[disableOpacityInLyricPageKey] = value;
  }

  static const String showSearchAreaWidthKey = 'showSearchAreaWidth';
  final RxDouble showSearchAreaWidthRx = 200.0.obs;
  double get showSearchAreaWidth => showSearchAreaWidthRx.value;
  set showSearchAreaWidth(double value) {
    settings[showSearchAreaWidthKey] = value;
  }

  static const String searchUseLastSourceKey = 'searchUseLastSource';
  static const _queueGesturesHintKey = 'nowPlayingGesturesHintShown';
  final queueGesturesHintShown = RxnBool();

  // 操作提示按设备记录，独立于会同步的用户设置。
  Future<void> loadQueueGesturesHint() async {
    if (queueGesturesHintShown.value != null) return;
    try {
      final seen = await getString(_queueGesturesHintKey) == '1';
      queueGesturesHintShown.value ??= seen;
    } catch (error) {
      logger.w('读取播放队列手势提示状态失败：$error');
    }
  }

  Future<void> markQueueGesturesHintSeen() async {
    if (queueGesturesHintShown.value == true) return;
    queueGesturesHintShown.value = true;
    try {
      await setString(_queueGesturesHintKey, '1');
    } catch (error) {
      logger.w('保存播放队列手势提示状态失败：$error');
    }
  }

  Future<void> resetQueueGesturesHint() async {
    queueGesturesHintShown.value = false;
    try {
      await setString(_queueGesturesHintKey, '0');
    } catch (error) {
      logger.w('重置播放队列手势提示状态失败：$error');
    }
  }

  static const String showSomeTipsKey = 'showSomeTips';
  bool get showSomeTips => settings[showSomeTipsKey] as bool? ?? true;
  set showSomeTips(bool value) {
    settings[showSomeTipsKey] = value;
  }

  bool get searchUseLastSource => settings[searchUseLastSourceKey] ?? true;
  set searchUseLastSource(bool value) {
    settings[searchUseLastSourceKey] = value;
  }

  static const String searchLastSourceKey = 'searchLastSource';
  String get searchLastSource => settings[searchLastSourceKey] ?? '网易云';
  set searchLastSource(String value) {
    settings[searchLastSourceKey] = value;
  }

  RxSet<int> settingsPageExpansion = <int>{}.obs;
  Set<int> _lastSettingsPageExpansion = <int>{};

  static const String nextTrackQueueOrStackMethodKey =
      'nextTrackQueueOrStackMethod';

  /// true 队列模式 false 栈模式
  bool get nextTrackQueueOrStackMethod =>
      settings[nextTrackQueueOrStackMethodKey] ?? true;
  set nextTrackQueueOrStackMethod(bool value) {
    settings[nextTrackQueueOrStackMethodKey] = value;
  }

  static const String androidCompactActionIndicesKey =
      'androidCompactActionIndices';
  List<int> get androidActionSort =>
      List<int>.from(settings[androidCompactActionIndicesKey] ?? [2, 0, 1]);
  set androidActionSort(List<int> value) {
    settings[androidCompactActionIndicesKey] = value;
    Get.find<PlayController>().updatePosToAudioServiceNow.value++;
  }

  static const String supabaseSubPlayKey = 'supabaseSubPlay';
  bool get supabaseSubPlay => settings[supabaseSubPlayKey] ?? true;
  set supabaseSubPlay(bool value) {
    settings[supabaseSubPlayKey] = value;
    if (value) {
      Get.find<SupabaseAuthController>().subscribeToContinuePlay();
    } else {
      Get.find<SupabaseAuthController>().unsubscribeFromContinuePlay();
    }
  }

  static const String supabaseUseBackupUrlKey = 'supabaseUseBackupUrl';

  /// 是否使用备用地址连接 Supabase
  ///
  /// 备用地址是自建的 Cloudflare Worker 透明反代，见
  /// `workers/supabase-proxy/README.md`。
  /// 该值只在 main() 初始化 Supabase 时读取一次，改动后需重启应用生效。
  bool get supabaseUseBackupUrl => settings[supabaseUseBackupUrlKey] ?? false;
  set supabaseUseBackupUrl(bool value) {
    settings[supabaseUseBackupUrlKey] = value;
  }

  // Supabase 账号密码保存（用于自动重连）
  static const String supabaseEmailKey = 'supabaseEmail';
  String get supabaseEmail => settings[supabaseEmailKey] ?? '';
  set supabaseEmail(String value) {
    settings[supabaseEmailKey] = value;
  }

  static const String supabasePasswordKey = 'supabasePassword';
  String get supabasePassword => settings[supabasePasswordKey] ?? '';
  set supabasePassword(String value) {
    settings[supabasePasswordKey] = value;
  }

  static const String supabaseUploadTimeoutDurationOnExitKey =
      'supabaseUploadTimeoutDurationOnExit';
  int get supabaseUploadTimeoutDurationOnExit =>
      settings[supabaseUploadTimeoutDurationOnExitKey] ?? 3000;
  set supabaseUploadTimeoutDurationOnExit(int value) {
    settings[supabaseUploadTimeoutDurationOnExitKey] = value;
  }

  static const String playVShowBtnsKey = 'playVShowBtns';
  Set<int> get playVShowBtns {
    final value = settings[playVShowBtnsKey];
    if (value is List) {
      return value.map((e) => e as int).toSet();
    }
    return {PlayVBtns.playPause.index, PlayVBtns.nowPlayinglist.index};
  }

  set playVShowBtns(Set<int> value) {
    if (value.length != 2) {
      throw '按钮个数必须为2';
    }
    settings[playVShowBtnsKey] = value.toList();
  }

  static const String playVBtnsKey = 'playVBtns';
  List<int> get playVBtns {
    final value = settings[playVBtnsKey];
    if (value is List) {
      return value.map((e) => e as int).toList();
    }
    return List.generate(PlayVBtns.values.length, (index) => index);
  }

  set playVBtns(List<int> value) {
    if (value.length != PlayVBtns.values.length) {
      throw '按钮个数必须为${PlayVBtns.values.length}';
    }
    settings[playVBtnsKey] = value;
  }

  ///歌曲替换按钮位置及大小设置
  static const String songReplaceFabLocationKey = 'songReplaceFabLocation';
  static const String songReplaceFabMiniKey = 'songReplaceFabMini';

  final RxInt songReplaceFabLocationIndexRx =
      SongReplaceFabLocation.startFloat.index.obs;
  final RxBool songReplaceFabMiniRx = true.obs;

  SongReplaceFabLocation get songReplaceFabLocation {
    final int locationIndex = songReplaceFabLocationIndexRx.value;
    return SongReplaceFabLocation.values.firstWhere(
      (element) => element.index == locationIndex,
      orElse: () => SongReplaceFabLocation.startFloat,
    );
  }

  set songReplaceFabLocation(SongReplaceFabLocation location) {
    settings[songReplaceFabLocationKey] = location.index;
  }

  bool get songReplaceFabMini => songReplaceFabMiniRx.value;
  set songReplaceFabMini(bool value) {
    settings[songReplaceFabMiniKey] = value;
  }

  static const String songReplaceAutoRepTragetTrackInAllPlaylistKey =
      'songReplaceAutoRepTragetTrackInAllPlaylist';
  bool? get songReplaceAutoRepTragetTrackInAllPlaylist =>
      settings[songReplaceAutoRepTragetTrackInAllPlaylistKey];
  set songReplaceAutoRepTragetTrackInAllPlaylist(bool? value) {
    settings[songReplaceAutoRepTragetTrackInAllPlaylistKey] = value;
  }

  static const String disableLyricDownloadKey = 'disableLyricDownload';
  bool get disableLyricDownload => settings[disableLyricDownloadKey] ?? true;
  set disableLyricDownload(bool value) {
    settings[disableLyricDownloadKey] = value;
  }

  static const String disableSongDownloadKey = 'disableSongDownload';
  bool get disableSongDownload => settings[disableSongDownloadKey] ?? true;
  set disableSongDownload(bool value) {
    settings[disableSongDownloadKey] = value;
  }

  static const String windowsCloseBtnCloseOrHideAppKey =
      'windowsCloseBtnCloseOrHideApp';
  final RxnBool windowsCloseBtnCloseOrHideAppRx = RxnBool();
  bool? get windowsCloseBtnCloseOrHideApp =>
      windowsCloseBtnCloseOrHideAppRx.value;
  set windowsCloseBtnCloseOrHideApp(bool? value) {
    settings[windowsCloseBtnCloseOrHideAppKey] = value;
  }

  void completeDioInit() {
    if (!_dioInitCompleter.isCompleted) {
      _dioInitCompleter.complete();
    }
  }

  static const String supabaseBackupPlayListUpdateIdMapKey =
      'supabaseBackupPlayListUpdateIdMap';
  Map<String, String?> get supabaseBackupPlayListUpdateIdMap {
    final value = settings[supabaseBackupPlayListUpdateIdMapKey];
    if (value is Map) {
      return Map<String, String?>.from(value);
    }
    return <String, String?>{};
  }

  set supabaseBackupPlayListUpdateIdMap(Map<String, String?> value) {
    settings[supabaseBackupPlayListUpdateIdMapKey] = value;
  }

  static const String useDebugModeKey = 'useDebugMode';
  bool get useDebugMode {
    return settings[useDebugModeKey] ?? false;
  }

  set useDebugMode(bool value) {
    settings[useDebugModeKey] = value;
  }

  static const String getPreReleaseKey = 'getPreRelease';
  bool get getPreRelease {
    return settings[getPreReleaseKey] ?? false;
  }

  set getPreRelease(bool value) {
    settings[getPreReleaseKey] = value;
  }

  static const String stopOnPlayListEndKey = 'stopOnPlayListEnd';
  bool get stopOnPlayListEnd {
    return settings[stopOnPlayListEndKey] ?? false;
  }

  set stopOnPlayListEnd(bool value) {
    settings[stopOnPlayListEndKey] = value;
  }

  static const String volumnFollowSystemKey = 'volumnFollowSystem';
  final RxBool volumnFollowSystemRx = false.obs;
  bool get volumnFollowSystem => volumnFollowSystemRx.value;
  set volumnFollowSystem(bool? value) {
    settings[volumnFollowSystemKey] = value;
  }

  final RxBool volumnFollowSystemChanging = false.obs;

  static const String eqSettingKey = 'eqSetting';
  final RxString _eqSettingJsonRx = ''.obs;
  final Rx<EqSetting> eqSettingRx = Rx<EqSetting>(EqSetting());
  EqSetting get eqSetting => eqSettingRx.value;

  set eqSetting(EqSetting value) {
    settings[eqSettingKey] = jsonEncode(value.toJson());
  }

  static const String disableSomeEffectWhenInactiveKey =
      'disableSomeEffectWhenInactive';
  final RxBool disableSomeEffectWhenInactiveRx = true.obs;
  bool get disableSomeEffectWhenInactive =>
      disableSomeEffectWhenInactiveRx.value;

  set disableSomeEffectWhenInactive(bool value) {
    settings[disableSomeEffectWhenInactiveKey] = value;
  }

  static const String copyErrorMessageKey = 'copyErrorMessage';
  final RxBool copyErrorMessageRx = false.obs;
  bool get copyErrorMessage => copyErrorMessageRx.value;
  set copyErrorMessage(bool value) {
    settings[copyErrorMessageKey] = value;
  }

  static const String showTimeInNotifyAblKey = 'showTimeInNotify';
  final RxBool showTimeInNotifyRx = false.obs;
  Worker? _showTimeInNotifyWorker;
  int _playbackSettingsBinding = 0;
  bool get showTimeInNotify => showTimeInNotifyRx.value;
  set showTimeInNotify(bool value) {
    settings[showTimeInNotifyAblKey] = value;
  }

  static const String selectAudioQualityOfBLKey = 'selectAudioQualityOfBL';
  final RxInt selectAudioQualityOfBLRx = AudioQualityOfBL.k192.code.obs;
  AudioQualityOfBL get selectAudioQualityOfBL =>
      AudioQualityCode.fromCode(selectAudioQualityOfBLRx.value) ??
      AudioQualityOfBL.k192;

  set selectAudioQualityOfBL(AudioQualityOfBL value) {
    settings[selectAudioQualityOfBLKey] = value.code;
  }

  static const String sendImgWhenOpenImgDialogKey = 'sendImgWhenOpenImgDialog';
  final RxBool sendImgWhenOpenImgDialogRx = true.obs;
  bool get sendImgWhenOpenImgDialog => sendImgWhenOpenImgDialogRx.value;
  set sendImgWhenOpenImgDialog(bool value) {
    settings[sendImgWhenOpenImgDialogKey] = value;
  }

  static const String centerWindowOnStartKey = 'centerWindowOnStart';
  final RxBool centerWindowOnStartRx = false.obs;
  bool get centerWindowOnStart => centerWindowOnStartRx.value;
  set centerWindowOnStart(bool value) {
    settings[centerWindowOnStartKey] = value;
  }

  final String CacheController_localCacheListKey = 'local-cache-list';
  final CacheController_localCacheList = <String, String>{};
  var PlayController_player_settings = <String, dynamic>{};
  var PlayController_current_playing = <Track>[];
  static const String PlayController_play_replaceKey =
      'song_replace_settings_xuan';
  SongReplaceSettings PlayController_play_replace = SongReplaceSettings();
  var MyPlayListController_playerlists = <String, PlayList>{};
  var MyPlayListController_favoriteplayerlists = <String, PlayList>{};
  @override
  void onInit() {
    super.onInit();

    appLogLevel = logLevel;

    ever<Map<String, dynamic>>(settings, (_) {
      appLogLevel = logLevel;
      final nextMini = settings[songReplaceFabMiniKey] as bool? ?? true;
      final nextLocationIndex =
          settings[songReplaceFabLocationKey] as int? ??
          SongReplaceFabLocation.startFloat.index;
      final nextWindowsCloseBtnCloseOrHideApp =
          settings[windowsCloseBtnCloseOrHideAppKey] as bool?;
      final nextDisableOpacityInLyricPage =
          settings[disableOpacityInLyricPageKey] as bool? ?? false;
      final nextLyricBackgroundBlurRadius =
          (settings[lyricBackgroundBlurRadiusKey] as num?)?.toDouble();
      final nextVolumnFollowSystem =
          settings[volumnFollowSystemKey] as bool? ?? false;
      final nextShowSearchAreaWidth =
          (settings[showSearchAreaWidthKey] as num?)?.toDouble() ?? 200.0;
      final copyErrorMessage = settings[copyErrorMessageKey] as bool? ?? false;

      final eqSettingJson = settings[eqSettingKey] as String? ?? '';
      final nextDisableSomeEffectWhenInactive =
          settings[disableSomeEffectWhenInactiveKey] as bool? ?? true;
      final nextShowTimeInNotify =
          settings[showTimeInNotifyAblKey] as bool? ?? false;
      final nextSelectAudioQualityOfBL =
          settings[selectAudioQualityOfBLKey] as int? ??
          AudioQualityOfBL.k192.code;
      final nextSendImgWhenOpenImgDialog =
          settings[sendImgWhenOpenImgDialogKey] as bool? ?? true;
      final nextCenterWindowOnStart =
          settings[centerWindowOnStartKey] as bool? ?? false;

      if (songReplaceFabMiniRx.value != nextMini) {
        songReplaceFabMiniRx.value = nextMini;
      }
      if (songReplaceFabLocationIndexRx.value != nextLocationIndex) {
        songReplaceFabLocationIndexRx.value = nextLocationIndex;
      }
      if (windowsCloseBtnCloseOrHideAppRx.value !=
          nextWindowsCloseBtnCloseOrHideApp) {
        windowsCloseBtnCloseOrHideAppRx.value =
            nextWindowsCloseBtnCloseOrHideApp;
      }
      if (disableOpacityInLyricPageRx.value != nextDisableOpacityInLyricPage) {
        disableOpacityInLyricPageRx.value = nextDisableOpacityInLyricPage;
      }
      if (lyricBackgroundBlurRadiusRx.value != nextLyricBackgroundBlurRadius) {
        lyricBackgroundBlurRadiusRx.value = nextLyricBackgroundBlurRadius;
      }
      if (volumnFollowSystemRx.value != nextVolumnFollowSystem) {
        volumnFollowSystemRx.value = nextVolumnFollowSystem;
      }
      if (showSearchAreaWidthRx.value != nextShowSearchAreaWidth) {
        showSearchAreaWidthRx.value = nextShowSearchAreaWidth;
      }
      if (_eqSettingJsonRx.value != eqSettingJson) {
        _eqSettingJsonRx.value = eqSettingJson;
        try {
          final eqSettingMap =
              jsonDecode(eqSettingJson) as Map<String, dynamic>;
          eqSettingRx.value = EqSetting.fromJson(eqSettingMap);
        } catch (e) {
          logger.e('Failed to parse eqSetting JSON: $e');
        }
      }
      if (disableSomeEffectWhenInactiveRx.value !=
          nextDisableSomeEffectWhenInactive) {
        disableSomeEffectWhenInactiveRx.value =
            nextDisableSomeEffectWhenInactive;
      }
      if (copyErrorMessageRx.value != copyErrorMessage) {
        copyErrorMessageRx.value = copyErrorMessage;
      }
      if (showTimeInNotifyRx.value != nextShowTimeInNotify) {
        showTimeInNotifyRx.value = nextShowTimeInNotify;
      }
      if (selectAudioQualityOfBLRx.value != nextSelectAudioQualityOfBL) {
        selectAudioQualityOfBLRx.value = nextSelectAudioQualityOfBL;
      }
      if (nextSendImgWhenOpenImgDialog != sendImgWhenOpenImgDialogRx.value) {
        sendImgWhenOpenImgDialogRx.value = nextSendImgWhenOpenImgDialog;
      }
      if (nextCenterWindowOnStart != centerWindowOnStartRx.value) {
        centerWindowOnStartRx.value = nextCenterWindowOnStart;
      }
    });

    // 监听 showLyricTranslation 变化并保存到 settings
    ever(showLyricTranslation, (value) {
      settings['showLyricTranslation'] = value;
    });
    ever(settingsPageExpansion, (callback) async {
      settings['settingsPageExpansion'] = callback.toList();
      if (callback.contains(1) &&
          _lastSettingsPageExpansion.contains(1) == false) {
        refreshLoginData();
      }
      _lastSettingsPageExpansion = Set<int>.from(callback); // 创建新的 Set 副本
    });
    debounce(settings, (callback) {
      saveSettings();
    });
  }

  void bindPlaybackSettings(PlayController controller) {
    final binding = ++_playbackSettingsBinding;
    _showTimeInNotifyWorker?.dispose();
    _showTimeInNotifyWorker = debounce<bool>(showTimeInNotifyRx, (enable) {
      if (binding != _playbackSettingsBinding || isClosed || controller.isClosed) return;
      unawaited(controller.showTimeInAlbum(enable));
    });
    unawaited(controller.showTimeInAlbum(showTimeInNotify));
  }

  Future<void> init() async {
    await initFlutterHive();
    await loadSettings();
  }

  Future<void> initFlutterHive() async {
    try {
      // if (isWindows) {
      final path = p.join(
        ((await getApplicationSupportDirectory()).path),
        'hive_data',
      );
      if (!(await Directory(path).exists())) {
        await Directory(path).create(recursive: true);
      }
      logger.i(path);
      Hive.init(path);
      box = await Hive.openBox(SettingsController.hiveStoreKey);
      useHive = true;
      await AudioMetadataStore.instance.open();

      try {
        lyricBox = await Hive.openBox(SettingsController.lyricHiveStoreKey);
      } catch (e) {
        logger.e('Init Hive lyricBox failed:$e');
      }
      // }
    } catch (e) {
      logger.e('Init Hive failed:$e');
    }
  }

  bool get useLyricBox => useHive && lyricBox != null;

  String? getLyricBoxString(String key) {
    if (!useLyricBox) return null;
    if (!lyricBox!.containsKey(key)) return null;
    final value = lyricBox!.get(key);
    return value is String ? value : null;
  }

  Future<void> setLyricBoxString(String key, String value) async {
    if (!useLyricBox) return;
    await lyricBox!.put(key, value);
  }

  /// 导出 lyricBox 的所有数据到字符串（JSON）
  ///
  /// 仅导出 JSON 可编码的数据；遇到不可编码的值会跳过，以避免导出失败。
  Future<String> exportLyricBoxToString() async {
    if (!useLyricBox) return '{}';

    final exportData = <String, dynamic>{};
    for (final key in lyricBox!.keys) {
      final stringKey = key.toString();
      final value = lyricBox!.get(key);
      try {
        jsonEncode(value);
        exportData[stringKey] = value;
      } catch (e) {
        logger.w('Skip non-JSON-encodable lyricBox entry: $stringKey ($e)');
      }
    }

    return jsonEncode({'version': 1, 'data': exportData});
  }

  /// 从字符串（JSON）导入 lyricBox 的所有数据
  ///
  /// 默认会先清空现有 lyricBox 数据再导入。
  Future<void> importLyricBoxFromString(
    String content, {
    bool clearExisting = true,
  }) async {
    if (!useLyricBox) return;

    final decoded = jsonDecode(content);
    Map<String, dynamic>? data;

    if (decoded is Map) {
      if (decoded['data'] is Map) {
        data = Map<String, dynamic>.from(decoded['data'] as Map);
      } else {
        data = Map<String, dynamic>.from(decoded);
      }
    }

    if (data == null) {
      throw 'lyricBox 导入失败：内容不是有效的 JSON 对象';
    }

    if (clearExisting) {
      await lyricBox!.clear();
    }

    await lyricBox!.putAll(data);
  }

  Future<void> loadSettings() async {
    if (kDebugMode) {
      await _loadSettingsDir();
    } else {
      await _loadSettingsAwait();
    }
  }

  Future<Set<String>> getMayUseFulKeys() async {
    Set<String> playlists = {};
    Set<String> k = await getKeys();
    for (var key in k) {
      switch (key) {
        case totpLocalKey:
        case 'local-cache-list':
          continue;
        default:
          if (key.startsWith('flutter.') ||
              key.startsWith('supabase.') ||
              key.contains('token')) {
            continue;
          }
          playlists.add(key);
      }
    }
    return playlists;
  }

  Future<Set<String>> getMyPlayLists() async {
    Set<String> keys = await getMayUseFulKeys();

    return keys.where((key) => key.startsWith('myplaylist_')).toSet();
  }

  Future<Set<String>> getPlayLists() async {
    Set<String> keys = await getMayUseFulKeys();
    Set<String> allPlantformPlaylistKeys = {
      ...BLPlaylistType.values.map((e) => e.prefix),
      ...NePlaylistType.values.map((e) => e.prefix),
      ...KgPlaylistType.values.map((e) => e.prefix),
      ...QQPlaylistType.values.map((e) => e.prefix),
    };
    return keys
        .where((key) => allPlantformPlaylistKeys.contains(key.split('_')[0]))
        .toSet();
  }

  /// 直接顺序加载设置（不使用 compute，用于 debug 模式）
  Future<void> _loadSettingsDir() async {
    // 顺序获取所有字符串数据
    final jsonString = await getString('settings');
    final localCacheListJson = await getString(
      CacheController_localCacheListKey,
    );
    final player_settings = await getString('player-settings');
    final current_playing = await getString('current-playing');
    final playlists = await getStringList('playerlists');
    final favoritePlaylists = await getStringList('favoriteplayerlists');
    final play_replace = await getString(PlayController_play_replaceKey);

    // 直接解析 JSON 数据（不使用 compute）
    if (jsonString != null) {
      settings.value = jsonDecode(jsonString) as Map<String, dynamic>;
    }
    showLyricTranslation.value = settings['showLyricTranslation'] ?? true;

    if (localCacheListJson != null) {
      CacheController_localCacheList.assignAll(
        Map<String, String>.from(
          jsonDecode(localCacheListJson) as Map<String, dynamic>,
        ),
      );
    } else {
      CacheController_localCacheList.clear();
    }

    final expansionValue = settings['settingsPageExpansion'];
    final expansionSet = expansionValue is List
        ? expansionValue.map((e) => e as int).toSet()
        : <int>{};
    settingsPageExpansion.clear();
    settingsPageExpansion.addAll(expansionSet);
    _lastSettingsPageExpansion = Set<int>.from(settingsPageExpansion);

    if (player_settings != null) {
      try {
        PlayController_player_settings =
            jsonDecode(player_settings) as Map<String, dynamic>;
      } catch (_) {
        PlayController_player_settings = <String, dynamic>{};
      }
    }

    if (current_playing != null) {
      try {
        PlayController_current_playing = (jsonDecode(current_playing) as List)
            .map((track) => Track.fromJson(track))
            .toList();
      } catch (_) {
        PlayController_current_playing = <Track>[];
      }
    }

    if (play_replace != null) {
      try {
        PlayController_play_replace = SongReplaceSettings.fromJson(
          jsonDecode(play_replace) as Map<String, dynamic>,
        );
      } catch (_) {
        PlayController_play_replace = SongReplaceSettings();
      }
    }

    // 顺序获取所有播放列表数据
    MyPlayListController_playerlists.clear();
    MyPlayListController_favoriteplayerlists.clear();

    for (var playlist in playlists ?? []) {
      final playlistJson = await getString(playlist);
      if (playlistJson != null) {
        final decoded = jsonDecode(playlistJson);
        MyPlayListController_playerlists[playlist] = PlayList.fromJson(decoded);
      }
    }

    for (var playlist in favoritePlaylists ?? []) {
      final playlistJson = await getString(playlist);
      if (playlistJson != null) {
        final decoded = jsonDecode(playlistJson);
        MyPlayListController_favoriteplayerlists[playlist] = PlayList.fromJson(
          decoded,
        );
      }
    }
  }

  /// 并行异步加载设置（使用 compute，用于 release 模式）
  Future<void> _loadSettingsAwait() async {
    // 第一批：并行获取所有字符串数据
    final results = await Future.wait([
      getString('settings'),
      getString(CacheController_localCacheListKey),
      getString('player-settings'),
      getString('current-playing'),
      getStringList('playerlists'),
      getStringList('favoriteplayerlists'),
      getString(PlayController_play_replaceKey),
    ]);

    final jsonString = results[0] as String?;
    final localCacheListJson = results[1] as String?;
    final player_settings = results[2] as String?;
    final current_playing = results[3] as String?;
    final playlists = results[4] as List<String>?;
    final favoritePlaylists = results[5] as List<String>?;
    final play_replace = results[6] as String?;

    // 第二批：并行解析所有 JSON 数据
    final computeTasks = <Future<dynamic>>[];

    if (jsonString != null) {
      computeTasks.add(
        compute(
          (String jsonStr) => jsonDecode(jsonStr) as Map<String, dynamic>,
          jsonString,
        ),
      );
    } else {
      computeTasks.add(Future.value(null));
    }

    if (localCacheListJson != null) {
      computeTasks.add(
        compute(
          (String jsonStr) => jsonDecode(jsonStr) as Map<String, dynamic>,
          localCacheListJson,
        ),
      );
    } else {
      computeTasks.add(Future.value(null));
    }

    if (player_settings != null) {
      computeTasks.add(
        compute(
          (String jsonStr) => jsonDecode(jsonStr) as Map<String, dynamic>,
          player_settings,
        ).catchError((_) => <String, dynamic>{}),
      );
    } else {
      computeTasks.add(Future.value(null));
    }

    if (current_playing != null) {
      computeTasks.add(
        compute(
          (String jsonStr) => jsonDecode(jsonStr) as List,
          current_playing,
        ).catchError((_) => <dynamic>[]),
      );
    } else {
      computeTasks.add(Future.value(null));
    }
    if (play_replace != null) {
      computeTasks.add(
        compute(
          (String jsonStr) => jsonDecode(jsonStr) as Map<String, dynamic>,
          play_replace,
        ).catchError((_) => <String, dynamic>{}),
      );
    } else {
      computeTasks.add(Future.value(null));
    }
    final computeResults = await Future.wait(computeTasks);

    // 应用解析结果
    if (computeResults[0] != null) {
      settings.value = computeResults[0] as Map<String, dynamic>;
    }
    showLyricTranslation.value = settings['showLyricTranslation'] ?? true;

    if (computeResults[1] != null) {
      CacheController_localCacheList.assignAll(
        Map<String, String>.from(computeResults[1] as Map<String, dynamic>),
      );
    } else {
      CacheController_localCacheList.clear();
    }

    final expansionValue = settings['settingsPageExpansion'];
    final expansionSet = expansionValue is List
        ? expansionValue.map((e) => e as int).toSet()
        : <int>{};
    settingsPageExpansion.clear();
    settingsPageExpansion.addAll(expansionSet);
    _lastSettingsPageExpansion = Set<int>.from(settingsPageExpansion);

    if (computeResults[2] != null) {
      PlayController_player_settings =
          computeResults[2] as Map<String, dynamic>;
    }

    if (computeResults[3] != null) {
      PlayController_current_playing = (computeResults[3] as List)
          .map((track) => Track.fromJson(track))
          .toList();
    }
    if (computeResults[4] != null) {
      PlayController_play_replace = await compute(
        (Map<String, dynamic> json) => SongReplaceSettings.fromJson(json),
        computeResults[4] as Map<String, dynamic>,
      );
    }

    // 第三批：并行获取所有播放列表数据
    MyPlayListController_playerlists.clear();
    MyPlayListController_favoriteplayerlists.clear();

    final playlistFutures = <Future<MapEntry<String, PlayList>?>>[];

    for (var playlist in playlists ?? []) {
      playlistFutures.add(
        getString(playlist).then((playlistJson) async {
          if (playlistJson != null) {
            final decoded = await compute(
              (String jsonStr) => jsonDecode(jsonStr),
              playlistJson,
            );
            return MapEntry(playlist, PlayList.fromJson(decoded));
          }
          return null;
        }),
      );
    }

    for (var playlist in favoritePlaylists ?? []) {
      playlistFutures.add(
        getString(playlist).then((playlistJson) async {
          if (playlistJson != null) {
            final decoded = await compute(
              (String jsonStr) => jsonDecode(jsonStr),
              playlistJson,
            );
            return MapEntry(playlist, PlayList.fromJson(decoded));
          }
          return null;
        }),
      );
    }

    final playlistResults = await Future.wait(playlistFutures);

    // 将结果分配到对应的 Map
    final playlistCount = (playlists ?? []).length;
    for (var i = 0; i < playlistResults.length; i++) {
      final result = playlistResults[i];
      if (result != null) {
        if (i < playlistCount) {
          MyPlayListController_playerlists[result.key] = result.value;
        } else {
          MyPlayListController_favoriteplayerlists[result.key] = result.value;
        }
      }
    }
  }

  Future<void> saveSettings() async {
    String jsonString = jsonEncode(settings);
    await setString('settings', jsonString);
  }

  @override
  void onClose() {
    _showTimeInNotifyWorker?.dispose();
    unawaited(AudioMetadataStore.instance.close());
    box?.close();
    lyricBox?.close();
    super.onClose();
  }

  setSettings(Map<String, dynamic> settings) {
    this.settings.addAll(settings);
  }

  setSetting(String key, dynamic value) {
    settings[key] = value;
  }

  late final readmeDocument = RepositoryDocument(
    dio: dioWithProxyAdapter,
    filename: 'README.md',
  );
  late final changelogDocument = RepositoryDocument(
    dio: dioWithProxyAdapter,
    filename: 'CHANGELOG.md',
  );

  // 登陆管理
  final loginData = <String, dynamic>{}.obs;
  final loginDataLoading = Set().obs;
  Future<void> refreshLoginData() async {
    await dioInitFuture;

    final tasks = Future.wait([
      for (final provider in music_providers.provider.getLoginProviders())
        provider.getUser(),
      Future.microtask(() async {
        loginDataLoading.add(PlantformCodes.github);
        loginData[PlantformCodes.github] = await Github.updateStatus();
        loginDataLoading.remove(PlantformCodes.github);
      }),
    ]);
    await tasks;
  }

  // windows 窗口大小及是否全屏
  static const String windowsWindowWidth = 'windowWidth';
  static const String windowsWindowHeight = 'windowHeight';
  static const String windowsWindowX = 'windowX';
  static const String windowsWindowY = 'windowY';
  static const String windowsWindowIsMaximized = 'isWindowMaximized';
  static const String windowsRememberWindowSizeAndPosition =
      'rememberWindowSizeAndPosition';
  bool get rememberWindowsSizeAndPosition {
    if (isWindows || isMacOS) {
      return settings[windowsRememberWindowSizeAndPosition] ?? true;
    }
    throw 'Not Windows platform';
  }

  set rememberWindowsSizeAndPosition(bool value) {
    if (isWindows || isMacOS) {
      settings[windowsRememberWindowSizeAndPosition] = value;
    } else
      throw 'Not Windows platform';
  }

  bool get isWindowMaximized {
    if (isWindows || isMacOS) {
      return settings[windowsWindowIsMaximized] ?? false;
    }
    throw 'Not Windows platform';
  }

  Rect get windowsWindowBounds {
    if (isWindows || isMacOS) {
      double width = (settings[windowsWindowWidth] ?? 1000).toDouble();
      double height = (settings[windowsWindowHeight] ?? 700).toDouble();
      double x = (settings[windowsWindowX] ?? 100).toDouble();
      double y = (settings[windowsWindowY] ?? 100).toDouble();
      return Rect.fromLTWH(x, y, width, height);
    }
    throw 'Not Windows platform';
  }

  void saveWindowsSizeAndPosition() {
    if (isWindows || isMacOS) {
      windowManager.getBounds().then((bounds) {
        settings[windowsWindowWidth] = bounds.width;
        settings[windowsWindowHeight] = bounds.height;
        settings[windowsWindowX] = bounds.left;
        settings[windowsWindowY] = bounds.top;
      });
    }
  }

  void onWindowMaximize() {
    if (isWindows || isMacOS) {
      settings[windowsWindowIsMaximized] = true;
    }
  }

  void onWindowUnmaximize() {
    if (isWindows || isMacOS) {
      settings[windowsWindowIsMaximized] = false;
    }
  }

  static const String playButtonRotationCurveKey = 'play_button_rotation_curve';
  static const String playVPlayBtnProcessControllerDurationKey =
      'play_v_play_btn_process_controller_duration';
  int get playVPlayBtnProcessControllerDuration {
    return (settings[playVPlayBtnProcessControllerDurationKey] ?? 8280) < 100
        ? 8280
        : (settings[playVPlayBtnProcessControllerDurationKey] ?? 8280);
  }

  set playVPlayBtnProcessControllerDuration(int value) {
    settings[playVPlayBtnProcessControllerDurationKey] = value;
  }

  static const String horPartPercentagesKey = 'hor_part_percentages';
  List<double> get horPartPercentages {
    if (settings[horPartPercentagesKey] == null ||
        (settings[horPartPercentagesKey] is! List) ||
        (settings[horPartPercentagesKey] as List).length != 2) {
      return [0.2, 0.8];
    }
    return settings[horPartPercentagesKey]
        .map<double>((e) => e as double)
        .toList();
  }

  set horPartPercentages(List<double> value) {
    if (value.reduce((v, e) => v + e) == 1.0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        settings[horPartPercentagesKey] = value;
      });
    }
  }

  static const String lyricStyleKey = 'lyric_style';
  String get lyricStyle => settings[lyricStyleKey] ?? '{}';
  set lyricStyle(String value) {
    settings[lyricStyleKey] = value;
  }

  bool get use => useHive && box != null;

  // === HiveBox Or SharedPreferences ===
  Future<String?> getString(String key) async {
    if (use && box!.containsKey(key)) {
      return box!.get(key) as String?;
    } else {
      String? ret = await prefs.getString(key);
      if (use) {
        await box!.put(key, ret);
        await prefs.remove(key);
      }
      return ret;
    }
  }

  Future<bool> containsKey(String key) async {
    if (use && box!.containsKey(key)) {
      return box!.containsKey(key);
    } else {
      bool ret = await prefs.containsKey(key);
      if (use) {
        var value = await prefs.getString(key);
        await box!.put(key, value);
        await prefs.remove(key);
      }
      return ret;
    }
  }

  Future<void> setString(String key, String value) async {
    if (use) {
      await box!.put(key, value);
    } else {
      await prefs.setString(key, value);
    }
  }

  Future<void> setStringList(String key, List<String> value) async {
    if (use) {
      await box!.put(key, value);
    } else {
      await prefs.setStringList(key, value);
    }
  }

  Future<List<String>?> getStringList(String key) async {
    if (use && box!.containsKey(key)) {
      return List<String>.from(box!.get(key) as List);
    } else {
      List<String>? ret = await prefs.getStringList(key);
      if (use) {
        await box!.put(key, ret);
        await prefs.remove(key);
      }
      return ret;
    }
  }

  Future<Set<String>> getKeys({Set<String>? allowList}) async {
    if (use) {
      Set<String> perfsRes = await prefs.getKeys();
      if (allowList != null) {
        return box!.keys
            .where((key) => allowList.contains(key))
            .map((e) => e.toString())
            .toSet()
            .union(perfsRes);
      } else {
        return box!.keys.map((e) => e.toString()).toSet().union(perfsRes);
      }
    } else {
      if (allowList != null) {
        final allKeys = await prefs.getKeys();
        return allKeys.where((key) => allowList.contains(key)).toSet();
      } else {
        return await prefs.getKeys();
      }
    }
  }

  Future<void> remove({String? key, Iterable<String>? keys}) async {
    if (use) {
      if (key != null) {
        await box!.delete(key);
      }
      if (keys != null) {
        for (var k in keys) {
          await box!.delete(k);
        }
      }
    }
    if (key != null) {
      await prefs.remove(key);
    }
    if (keys != null) {
      for (var k in keys) {
        await prefs.remove(k);
      }
    }
  }
}

///歌曲替换按钮位置及大小设置
enum SongReplaceFabLocation {
  startTop(
    'StartTop',
    FloatingActionButtonLocation.startTop,
    FloatingActionButtonLocation.miniStartTop,
  ),
  centerTop(
    'CenterTop',
    FloatingActionButtonLocation.centerTop,
    FloatingActionButtonLocation.miniCenterTop,
  ),
  endTop(
    'EndTop',
    FloatingActionButtonLocation.endTop,
    FloatingActionButtonLocation.miniEndTop,
  ),
  startFloat(
    'StartFloat',
    FloatingActionButtonLocation.startFloat,
    FloatingActionButtonLocation.miniStartFloat,
  ),
  centerFloat(
    'CenterFloat',
    FloatingActionButtonLocation.centerFloat,
    FloatingActionButtonLocation.miniCenterFloat,
  ),
  endFloat(
    'EndFloat',
    FloatingActionButtonLocation.endFloat,
    FloatingActionButtonLocation.miniEndFloat,
  ),
  startDocked(
    'StartDocked',
    FloatingActionButtonLocation.startDocked,
    FloatingActionButtonLocation.miniStartDocked,
  ),
  centerDocked(
    'CenterDocked',
    FloatingActionButtonLocation.centerDocked,
    FloatingActionButtonLocation.miniCenterDocked,
  ),
  endDocked(
    'EndDocked',
    FloatingActionButtonLocation.endDocked,
    FloatingActionButtonLocation.miniEndDocked,
  );

  final String desc;
  final FloatingActionButtonLocation fabLocation;
  final FloatingActionButtonLocation fabMiniLocation;
  const SongReplaceFabLocation(
    this.desc,
    this.fabLocation,
    this.fabMiniLocation,
  );
}
