// ignore_for_file: non_constant_identifier_names
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:listen1_xuan/controllers/cache_controller.dart';
import 'package:listen1_xuan/funcs.dart';
import 'package:listen1_xuan/main.dart';
import 'package:listen1_xuan/models/OnlineCacheItem.dart';
import '../models/audio_metadata.dart';
import 'package:listen1_xuan/models/Track.dart';
import 'package:listen1_xuan/models/SupaContinuePlay.dart';
import 'package:listen1_xuan/models/bootStrapTrackRes.dart';
import 'package:smtc_windows/smtc_windows.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:listen1_xuan/services/app_logger.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:smooth_sheets/smooth_sheets.dart';
import 'package:rxdart/rxdart.dart' as rxdart;
import '../global_settings_animations.dart';
import '../models/MediaState.dart';
import '../models/SongReplaceSettings.dart';
import '../utils/curve_utils.dart';
import '../utils/play_sheet_offsets.dart';
import 'lyric_controller.dart';
import 'routeController.dart';
import 'settings_controller.dart';
import 'websocket_card_controller.dart';
import 'supabase_auth_controller.dart';
import 'BroadcastWsController.dart';
import 'package:windows_taskbar/windows_taskbar.dart';
import '../play.dart'; // 导入 safeCallWindowsTaskbar
import '../provider/loweb.dart';

class PlayController extends GetxController
    with GetSingleTickerProviderStateMixin {
  // late AndroidEqualizer equalizer;
  static const String nowPlayingTrackIdKey = 'nowplaying_track_id';
  static const String nowPlayingTrackKey = 'nowplaying_track';
  late Player music_player;
  late Random random;
  CacheController cacheController = Get.find<CacheController>();
  final _player_settings = <String, dynamic>{}.obs;
  final currentPlayingRx = <Track>[].obs;
  bool songReplaceSettingsSkipOnceSave = false;
  final songReplaceSettings = SongReplaceSettings().obs;
  // 歌曲替换临时变量：源歌曲和替换歌曲
  final Rx<Track?> songReplaceSourceTrack = Rx<Track?>(null);
  final Rx<Track?> songReplaceTargetTrack = Rx<Track?>(null);
  final RxBool songReplaceAdding = false.obs;
  final RxBool isSongReplacingSource = true.obs;
  final logger = createAppLogger();
  final updatePosToAudioServiceNow = 0.obs;
  final needUpdatePosToAudioService = 0.obs; // 新增：触发位置更新的流
  final _next_tracks = RxList<Track>([]);
  List<MediaControl> get androidControls => [
    if (isplaying.value) MediaControl.pause else MediaControl.play,
    // MediaControl.pause,
    MediaControl.skipToNext,
    MediaControl.skipToPrevious,
    // MediaControl.stop,
  ];
  List<MediaControl> get sortedAndroidControls {
    List<int> androidActionSort =
        Get.find<SettingsController>().androidActionSort;
    List<MediaControl> controls = androidControls;
    List<MediaControl> sortedControls = [];
    for (var index in androidActionSort) {
      sortedControls.add(controls[index]);
    }
    return sortedControls;
  }

  bool get loading {
    return bootStraping.containsKey(nowPlayingTrackId);
  }

  Rx<Track?> nowPlayingTrackRx = Rx<Track?>(null);
  String get nowPlayingTrackId =>
      nowPlayingTrackRx.value?.id ??
      _player_settings[nowPlayingTrackIdKey] ??
      '';
  Track? get nowPlayingTrackSReplaceTrack =>
      songReplaceSettings.value.getReplacedTrack(nowPlayingTrackId);
  bool get nowPlayingTrackHasReplaceTrack =>
      nowPlayingTrackSReplaceTrack != null;

  ///用于记录正在引导播放的曲目id及下载文件名
  final bootStraping = RxMap<String, String>();
  final bootStrapDownloading = RxMap<String, String>();

  // Windows任务栏进度 (0-100)
  final taskbarProgress = 0.obs;

  /// 获取或设置下一首曲目
  /// 设置为 null 时表示使用了（移除）下一首曲目
  Track? get nextTrack => _next_tracks.isNotEmpty
      ? (Get.find<SettingsController>().nextTrackQueueOrStackMethod
            ? _next_tracks.first
            : _next_tracks.last)
      : null;
  set nextTrack(Track? track) {
    if (track == null) {
      Get.find<SettingsController>().nextTrackQueueOrStackMethod
          ? _next_tracks.removeAt(0)
          : _next_tracks.removeLast();
    } else {
      _next_tracks.add(track);
    }
  }

  final mediaState = Rx<MediaState>(
    MediaState(
      position: Duration.zero,
      duration: Duration.zero,
      buffer: Duration.zero,
      buffering: false,
      playing: false,
    ),
  );

  var isplaying = false.obs;

  Future<void> setEq() async {
    String? eqString = Get.find<SettingsController>().eqSetting
        .toFilterStringOfNowSelected();
    if (isEmpty(eqString)) eqString = '';
    await (music_player.platform as NativePlayer).setProperty('af', eqString!);
    nowEq.value = await (music_player.platform as NativePlayer).getProperty(
      'af',
    );
  }

  Future<void> test() async {
    await (music_player.platform as NativePlayer).setProperty(
      'af',
      'lavfi=help',
    );
  }

  RxString nowEq = ''.obs;

  Future<void> initSysVolAndSet() async {
    if (settingsController.volumnFollowSystem) {
      await Get.find<PlayController>().getSysVolAndSet();
      await applyPlaybackVolume();
    }
  }

  /// 初始化音频会话：配置播放类别，并在 Android 上监听蓝牙断开等系统音频事件。
  /// iOS 必须显式声明 playback 类别，否则控制中心不会把本应用当成 Now Playing。
  Future<void> _initAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(
        isAndroid
            ? const AudioSessionConfiguration(
                androidAudioAttributes: AndroidAudioAttributes(
                  contentType: AndroidAudioContentType.music,
                  usage: AndroidAudioUsage.media,
                ),
                androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
                androidWillPauseWhenDucked: true,
              )
            : const AudioSessionConfiguration(
                avAudioSessionCategory: AVAudioSessionCategory.playback,
                avAudioSessionMode: AVAudioSessionMode.defaultMode,
              ),
      );
      debugPrint('Audio session configured: ${session.configuration}');
      if (isAndroid) {
        // 监听蓝牙/耳机断开事件 -> 自动暂停播放
        session.becomingNoisyEventStream.listen((_) {
          if (isplaying.value) {
            globalPause();
          }
        });
        session.devicesChangedEventStream.listen((event) {
          if (event.devicesRemoved.any(
            (device) =>
                device.type == AudioDeviceType.bluetoothA2dp ||
                device.type == AudioDeviceType.wiredHeadphones,
          )) {
            if (isplaying.value) {
              globalPause();
            }
          }
        });
      }
      session.interruptionEventStream.listen((event) {
        debugPrint('Audio session interruption event: $event');
      });
    } catch (e) {
      logger.e('初始化音频会话失败: $e');
    }
  }


  /// iOS 上是否已配置「换曲不重建音频输出」
  bool _iosKeepAudioOutput = false;

  Future<void> _configureIosKeepAudioOutput() async {
    try {
      final native = music_player.platform as NativePlayer;
      await native.setProperty('gapless-audio', 'yes');
      _iosKeepAudioOutput = true;
    } catch (e) {
      logger.e('配置 mpv gapless-audio 失败: $e');
      _iosKeepAudioOutput = false;
    }
  }

  /// 加载待播放音频。
  /// [Player.open] 会先调用 `stop`，mpv 随之销毁并重建音频输出：
  /// iOS 上这会导致 AVAudioSession 被 deactivate、类别被改成可混音，
  /// 系统因此把 Now Playing 归属让给其它播放器（如 Apple Music）且不再收回。
  /// 所以 iOS 上改用 mpv 的 `loadfile ... replace`，音频输出与会话都保持不动。
  Future<void> _loadMediaForPlayback(
    Media media, {
    Map<String, String>? httpHeaders,
  }) async {
    if (!isIos || !_iosKeepAudioOutput) {
      await music_player.open(media, play: false);
      return;
    }
    final native = music_player.platform as NativePlayer;
    // 保持暂停，后续由 play() 决定是否出声（与 open(play:false) 行为一致）
    await native.setProperty('pause', 'yes');
    final headers = httpHeaders;
    if (headers != null && headers.isNotEmpty) {
      final fields = headers.entries
          .map((e) => '${e.key}: ${e.value}')
          .join(',');
      await native.setProperty('http-header-fields', fields);
    }
    await native.command(['loadfile', media.uri, 'replace']);
  }

  /// 换曲窗口内对外仍报告 playing，避免系统把 Now Playing 归属让给其它应用
  bool _isInTrackSwitchWindow = false;
  bool get isInTrackSwitchWindow => _isInTrackSwitchWindow;
  Timer? _trackSwitchWindowTimer;

  /// 原生会话守护开关：播放（含换曲窗口）期间开启，暂停后关闭。
  /// iOS 上 mpv 换曲时会 deactivate 会话、并把类别改成可混音，
  /// 两者都会让 MediaRemote 把 Now Playing 归属永久让给别的应用；
  /// 由原生侧持续把会话压回「不混音的 playback 且保持 active」才能守住。
  static const MethodChannel _iosSessionGuardChannel = MethodChannel(
    'listen1_xuan/audio_session_guard',
  );
  bool _iosSessionGuardEnabled = false;

  void _syncIosSessionGuard() {
    if (!isIos) return;
    final enabled = isplaying.value || _isInTrackSwitchWindow;
    if (enabled == _iosSessionGuardEnabled) return;
    _iosSessionGuardEnabled = enabled;
    _iosSessionGuardChannel
        .invokeMethod('setEnabled', {'enabled': enabled})
        .catchError((Object e) {
          logger.e('切换 iOS 音频会话守护失败: $e');
          return null;
        });
  }

  void _beginTrackSwitchWindow() {
    _isInTrackSwitchWindow = true;
    _syncIosSessionGuard();
    _trackSwitchWindowTimer?.cancel();
    // 兼底：异常情况下不能永远卡在播放态
    _trackSwitchWindowTimer = Timer(const Duration(seconds: 5), () {
      _isInTrackSwitchWindow = false;
      _syncIosSessionGuard();
    });
  }

  void _endTrackSwitchWindow() {
    _trackSwitchWindowTimer?.cancel();
    _isInTrackSwitchWindow = false;
    _syncIosSessionGuard();
  }

  /// 用户主动暂停：立即结束换曲窗口，让 paused 正常上报给系统
  void onUserPause() => _endTrackSwitchWindow();

  Future<void>? _audioSessionReady;

  /// 开始出声前先激活音频会话。
  /// iOS 上若会话未激活就开始播放，系统不会把本应用认定为当前 Now Playing，
  /// 控制中心媒体卡片会一直是别的应用或空白；Android 的会话由 audio_service 管。
  Future<void> activateAudioSession() async {
    await _audioSessionReady;
    if (!isIos) return;
    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (e) {
      logger.e('激活音频会话失败: $e');
    }
  }

  Future<void> updSysVolAndSet() async {
    if (settingsController.volumnFollowSystem) {
      await Get.find<PlayController>().getSysVolAndSet();
      await applyPlaybackVolume();
    } else {
      Get.find<PlayController>().currentVolume = 100;
    }
  }

  Future<void> getSysVolAndSet() async {
    try {
      double? sysVol = await FlutterVolumeController.getVolume();
      if (sysVol != null) {
        double t_volume = sysVol * 100.0;
        _skipForVolChange = true;
        currentVolume = t_volume;
      }
    } catch (e) {
      logger.e('Error getting system volume: $e');
    }
  }

  double get currentVolume => _player_settings['volume'] ?? 50.0;
  int _volumeApplyRevision = 0;
  Future<void> applyPlaybackVolume() async {
    final revision = ++_volumeApplyRevision;
    var metadata = currentPlayingOnlineCacheItem.value?.audioMetadata;
    final loadedId = _loadedTrackId;
    if (metadata == null && loadedId != null) {
      final sourceId = songReplaceSettings.value.getReplacementId(loadedId) ?? loadedId;
      metadata = AudioMetadata(platform: sourceId.startsWith('bitrack_') ? 'bilibili' : null);
    }
    final gain = metadata?.gain(settingsController.loudnessNormalization,
        otherPlatformGain: settingsController.otherPlatformLoudnessGain) ?? 1.0;
    final base = settingsController.volumnFollowSystem ? 100.0 : currentVolume;
    // mpv applies (volume / 100)^3, so convert linear gain to its volume scale.
    final volume = base * pow(gain, 1 / 3).toDouble();
    if (volume > 100 && music_player.platform is NativePlayer) {
      await (music_player.platform as NativePlayer).setProperty('volume-max', '1000');
    }
    if (revision != _volumeApplyRevision) return;
    await music_player.setVolume(volume);
  }

  String? _loadedTrackId;
  Future<void> refreshCurrentLoudness() async {
    if (!settingsController.loudnessNormalization) return;
    final id = _loadedTrackId;
    final metadata = currentPlayingOnlineCacheItem.value?.audioMetadata;
    if (metadata?.hasWebLoudnessParams == true || id == null || id.isEmpty) return;
    final item = await cacheController.ensureBilibiliLoudness(id);
    if (_loadedTrackId != id) return;
    currentPlayingOnlineCacheItem.value = item;
    await applyPlaybackVolume();
  }

  bool _skipForVolChange = true;
  set currentVolume(double value) {
    _player_settings['volume'] = value;
    if (settingsController.volumnFollowSystem) {
      if (_skipForVolChange) {
        _skipForVolChange = false;
        return;
      }
      setSystemVolume(value);
    } else {
      unawaited(applyPlaybackVolume());
    }
  }

  void _setShowSystemUI(bool value, Function callback) {
    FlutterVolumeController.updateShowSystemUI(
      value,
    ).then((_) => callback()).catchError((e) {
      logger.e('Error updating show system UI: $e');
      callback();
    });
  }

  void setSystemVolume(double volume) {
    final toSet = volume / 100.0;
    if (settingSystemVolume) {
      toSetSystemVolume = volume;
      return;
    }
    settingSystemVolume = true;
    unawaited(applyPlaybackVolume());
    _setShowSystemUI(false, () {
      FlutterVolumeController.setVolume(toSet)
          .then((_) {
            _setShowSystemUI(true, () {
              settingSystemVolume = false;
              if (toSetSystemVolume != null) {
                setSystemVolume(toSetSystemVolume!);
                toSetSystemVolume = null;
              }
            });
          })
          .catchError((e) {
            logger.e('Error setting system volume: $e');
            _setShowSystemUI(true, () {
              settingSystemVolume = false;
              if (toSetSystemVolume != null) {
                setSystemVolume(toSetSystemVolume!);
                toSetSystemVolume = null;
              }
            });
          });
    });
  }

  bool settingSystemVolume = false;
  double? toSetSystemVolume;

  Set<String> get playingIds {
    return currentPlayingRx.map((track) => track.id).toSet();
  }

  Track get currentTrack => currentPlayingRx.isNotEmpty
      ? currentPlayingRx.firstWhere((track) => track.id == nowPlayingTrackId)
      : Track(id: '');

  static const String positionInMillisecondsKey = 'positionInMilliseconds';
  static const String lastPositionUpdateTimeKey = 'lastPositionUpdateTime';
  RxInt positionInMilliseconds = 0.obs;
  @override
  void onInit() {
    super.onInit();
    music_player = Player(
      configuration: PlayerConfiguration(logLevel: MPVLogLevel.debug),
    );
    // (music_player.platform as NativePlayer).setProperty(property, value);
    random = Random(DateTime.now().hashCode);
    // music_player.setAudioDevice()
    logger.d('PlayController initialized');
    logger.d(music_player.state.audioDevices);
    logger.d(music_player.state.audioParams);
    music_player.stream.error.listen((error) => processMusicPlayerError(error));
    music_player.stream.log.listen((log) => debugPrint('$log'));
    // 初始化音频会话（配置类别/注册系统事件监听）
    _audioSessionReady = _initAudioSession();
    if (isIos) {
      // iOS 上换曲不再让 media_kit 走 open()（内部先 stop()），
      // mpv 因此不会销毁音频输出：音频会话不被 deactivate、类别也不被重置，
      // 控制中心/锁屏的 Now Playing 归属才不会在换曲时丢给别的应用。
      // gapless-audio=yes 让 mpv 在参数变化时也复用同一个音频输出。
      unawaited(_configureIosKeepAudioOutput());
    }
    // 初始化播放按钮旋转动画控制器
    playVPlayBtnProcessControllerInit();
    // androidEQEnabled =
    //     Get.find<SettingsController>().settings[androidEQEnabledKey] ?? false;
    // if (!isAndroid || !androidEQEnabled) {
    //   music_player = AudioPlayer();
    // } else {
    //   equalizer = AndroidEqualizer();
    //   music_player = AudioPlayer(
    //     audioPipeline: AudioPipeline(androidAudioEffects: [equalizer]),
    //   );
    //   initAndroidEqualizer();
    // }

    ever(nowPlayingTrackRx, (callback) {
      _player_settings[nowPlayingTrackKey] = nowPlayingTrackRx.value?.toJson();
      _player_settings[nowPlayingTrackIdKey] =
          nowPlayingTrackRx.value?.id ?? '';
    });
    debounce(_player_settings, (event) {
      _saveSingleSetting('player-settings');
    });
    debounce(currentPlayingRx, (event) {
      _saveSingleSetting('current-playing');
    });
    music_player.stream.playing.listen((event) {
      isplaying.value = event;
      if (event) {
        _endTrackSwitchWindow();
      }
      _syncIosSessionGuard();
    });
    interval(isplaying, (callback) {
      broadcastWs();
      updateContinuePlay();
    }, time: Duration(milliseconds: 300));
    debounce(isplaying, (callback) {
      broadcastWs();
      updateContinuePlay();
      // iOS 暂停时不关会话，避免丢掉控制中心的 Now Playing 归属；
      // 恢复播放前由 activateAudioSession() 保证会话处于 active。
      // Android 的会话开关仍由这里同步。
      if (isAndroid) {
        AudioSession.instance.then((session) {
          session.setActive(isplaying.value);
        });
      }
    }, time: Duration(milliseconds: 300));
    debounce(showPlayVInlineLyricVisible, (value) {
      if (value && !showPlayVInlineLyricOp.value) {
        showPlayVInlineLyricOp.value = true;
      }
    }, time: Duration(milliseconds: 100));
    debounce(showPlayVInlineLyricOp, (value) {
      if (!value) {
        if (showPlayVInlineLyricVisible.value) {
          showPlayVInlineLyricVisible.value = false;
        }
      }
    }, time: Duration(milliseconds: 300));
    // 使用 interval 控制任务栏进度更新频率(每500ms最多更新一次)
    if (isWindows) {
      interval(taskbarProgress, (progress) {
        safeCallWindowsTaskbar(
          () => WindowsTaskbar.setProgress(progress, 100),
          'setProgress',
        );
      }, time: Duration(milliseconds: 500));
    }
    // 监听 isplaying 状态
    ever(isplaying, (playing) {
      try {
        if (playing) {
          // 开始旋转
          if (!playVPlayBtnProcessController.isAnimating) {
            playVPlayBtnProcessController.repeat();
          }
        } else {
          // 停止旋转
          playVPlayBtnProcessController.stop();
        }
      } catch (e) {
        logger.e("播放按钮旋转动画错误：$e");
      }
    });
    ever(playButtonRotationCurve, (curveName) {
      try {
        playButtonRotationCurveValue = CurveUtils.getCurveByName(curveName);
        settingsController.settings[SettingsController
                .playButtonRotationCurveKey] =
            curveName;
      } catch (e) {
        logger.e("播放按钮旋转曲线设置错误：$e");
      }
    });

    // 监听 music_player.position 和 needUpdatePosToAudioService
    // 当两个流都至少更新一次时，更新 updatePosToAudioServiceNow
    rxdart.Rx.combineLatest3<Duration, Duration, int, void>(
      music_player.stream.position,
      music_player.stream.buffer,
      needUpdatePosToAudioService.stream,
      (position, buffer, needUpdate) => null,
    ).listen((_) {
      updatePosToAudioServiceNow.value++;
      if (updatePosToAudioServiceNow.value > 2e9) {
        updatePosToAudioServiceNow.value = 0;
      }
    });

    playButtonRotationCurve.value =
        settingsController.settings[SettingsController
            .playButtonRotationCurveKey] ??
        'easeInSine';

    /// 恢复上次播放位置
    music_player.stream.position.listen((position) {
      positionInMilliseconds.value = position.inMilliseconds;
    });
    positionInMilliseconds.value =
        settingsController.settings[positionInMillisecondsKey] ?? 0;

    toSeek = isEmpty(positionInMilliseconds.value)
        ? null
        : positionInMilliseconds.value;
    interval(positionInMilliseconds, (pos) {
      settingsController.settings[positionInMillisecondsKey] = pos;
      settingsController.settings[lastPositionUpdateTimeKey] = DateTime.now()
          .toUtc()
          .millisecondsSinceEpoch;
    }, time: Duration(milliseconds: 2000));

    ///歌曲替换保存
    debounce(songReplaceSettings, (value) async {
      if (songReplaceSettingsSkipOnceSave) {
        songReplaceSettingsSkipOnceSave = false;
        return;
      }
      await Get.find<SettingsController>().setString(
        SettingsController.PlayController_play_replaceKey,
        kDebugMode
            ? jsonEncode(value.toJson())
            : await compute(
                (SongReplaceSettings s) => jsonEncode(s.toJson()),
                value,
              ),
      );
    });

    music_player.stream.position.listen((position) {
      // 更新 mediaState 的 position
      mediaState.update((state) {
        state?.position = position;
      });
      if (isWindows) {
        // 计算进度并更新到 PlayController 的响应式变量
        final durationMs = mediaState.value.duration.inMilliseconds;
        final progress =
            (position.inMilliseconds / (durationMs == 0 ? 1 : durationMs) * 100)
                .toInt();
        taskbarProgress.value = progress;
      }
    });
    music_player.stream.playing.listen((playing) {
      // 更新 mediaState 的 playing 状态
      mediaState.update((state) {
        state?.playing = playing;
      });
    });
    music_player.stream.duration.listen((duration) {
      // 更新 mediaState 的 duration
      mediaState.update((state) {
        state?.duration = duration;
      });
    });
    music_player.stream.buffer.listen((buffer) {
      mediaState.update((state) {
        state?.buffer = buffer;
      });
    });
    music_player.stream.buffering.listen((buffering) {
      // 更新 mediaState 的 buffering 状态
      mediaState.update((state) {
        state?.buffering = buffering;
      });
    });
    if (isWindows) {
      interval(mediaState, (state) {
        smtc.setPlaybackStatus(
          state.playing ? PlaybackStatus.playing : PlaybackStatus.paused,
        );
        smtc.updateTimeline(
          PlaybackTimeline(
            startTimeMs: 0,
            endTimeMs: state.duration.inMilliseconds,
            positionMs: state.position.inMilliseconds,
            minSeekTimeMs: 0,
            maxSeekTimeMs: state.duration.inMilliseconds,
          ),
        );
      }, time: Duration(milliseconds: 500));
    }
    FlutterVolumeController.addListener((volume) {
      _onSysVolumeChanged(volume);
    });
  }

  void _onSysVolumeChanged(double volume) {
    // debugPrint('Volume changed: $volume');
    if (!settingsController.volumnFollowSystem) return;
    _skipForVolChange = true;
    // if (!globalHorizon) continueshowVolumeSlider();
    currentVolume = volume * 100.0;
  }

  @override
  void onClose() {
    FlutterVolumeController.removeListener();
    playVPlayBtnProcessController.dispose();
    music_player.dispose();
    super.onClose();
  }

  void setNowPlayingTrack() {
    final t = _player_settings[nowPlayingTrackKey];
    if (t != null) {
      nowPlayingTrackRx.value = Track.fromJson(t as Map<String, dynamic>);
    } else {
      nowPlayingTrackRx.value = getTrackById(
        _player_settings[nowPlayingTrackIdKey] ?? '',
      );
    }
  }

  /// 是否跳过Supabase 同步
  /// 目前设想在第一次播放完成前且未获取云端时为true
  bool receivedContinuePlay = false;
  int? toSeek;
  Rxn<OnlineCacheItem> currentPlayingOnlineCacheItem = Rxn<OnlineCacheItem>();

  /// 由系统媒体按键（通知栏/耳机/锁屏/车机）触发的播放意图。
  /// 冷启动或引导播放期间音频源可能尚未就绪，此时先记录意图，
  /// 等音频源加载完成后再真正播放，避免 media_kit 在无源时
  /// 把状态置为 playing 却不出声。
  bool pendingPlay = false;

  /// 系统媒体按键「播放」入口。
  /// 音频源已就绪则直接播放；否则记录意图并触发（重新）加载。
  Future<void> requestPlay() async {
    if (music_player.state.playlist.medias.isNotEmpty) {
      pendingPlay = false;
      await activateAudioSession();
      await music_player.play();
      return;
    }
    // 冷启动时音频源可能还没加载（历史曲目尚未恢复），
    // 先只记录意图，由后续 playsong 消费。
    pendingPlay = true;
    final track = nowPlayingTrackRx.value;
    if (track == null) return;
    if (!bootStraping.containsKey(track.id)) {
      await playsong(track, start: true);
    }
  }

  /// 在音频源加载完成后调用，消费待播放意图。
  Future<void> consumePendingPlay() async {
    if (!pendingPlay) return;
    pendingPlay = false;
    await activateAudioSession();
    music_player.play();
  }

  /// 车机/系统通过 mediaId 点播曲目（MediaBrowserService 的 onPlayFromMediaId）。
  /// 优先使用浏览树 extras 携带的完整曲目，其次查当前播放列表，
  /// 都不命中时按 id 前缀定位 provider 走网络解析（bootstrapTrack）。
  Future<void> playTrackById(String mediaId, {Track? hintedTrack}) async {
    if (isEmpty(mediaId)) return;
    final track = hintedTrack ?? getTrackById(mediaId);
    if (track != null) {
      // 与用户手动点播一致：入列沿用 add_current_playing 的去重尾部追加
      await playsong(track, start: true);
      return;
    }
    // 只拿到 id，title/artist 等元数据留空，由 provider 解析出播放地址后再播放
    if (bootStraping.containsKey(mediaId)) return;
    bootStraping[mediaId] = '';
    try {
      provider.bootstrapTrack(Track(id: mediaId), start: true);
    } catch (e) {
      bootStraping.remove(mediaId);
      logger.e('车机点播解析失败: $mediaId', error: e);
      showErrorSnackbar('播放失败', mediaId);
    }
  }

  Future<void> playsong(
    Track track, {
    bool start = true,
    bool onBootstrapTrackSuccessCallback = false,
    bool isByClick = false,
  }) async {
    try {
      if (songReplaceAdding.value && isByClick) {
        selectReplaceSong(track);
        return;
      }
      if (isByClick) {
        showInfoSnackbar('尝试播放：${track.title}', null);
      }
      // 换曲期间 mpv 会先 stop 再 loadfile，中间必然出现一个短暂的 paused 态。
      // 若把这个 paused 上报给系统，MediaRemote 会把「Active Now Playing App」
      // 永久让给其它（已暂停的）播放器（如 Apple Music），
      // 之后即使恢复播放也不会自动收回。所以换曲窗口内继续上报 playing。
      if (start || pendingPlay) _beginTrackSwitchWindow();
      //若引导成功，但用户最终意图播放的不是该曲目，则返回
      //若意图播放的曲目已经在引导中，则返回
      if ((onBootstrapTrackSuccessCallback && nowPlayingTrackId != track.id) ||
          bootStraping.containsKey(track.id)) {
        // 若已在引导，但为点击播放，则更新当前播放id
        if (isByClick) {
          nowPlayingTrackRx.value = track;
        }
        return;
      }
      nowPlayingTrackRx.value = track;
      add_current_playing([track]);
      // Get.find<NowPlayingPageController>().scrollToCurrentTrack?.call();
      final tdir = await Get.find<CacheController>().getLocalCache(track.id);

      debugPrint('playsong');
      debugPrint(track.toJson().toString());
      debugPrint(tdir);
      if (tdir == "") {
        // 无本地文件，引导播放
        bootStraping[track.id] = "";
        provider.bootstrapTrack(
          track,
          start: start || pendingPlay,
        );
        return;
      }
      Map<String, String>? httpHeaders = Get.find<CacheController>()
          .httpHeadersOfOnlineCache(track.id);
      final cacheItem = Get.find<CacheController>()
          .getLocalCacheOnlineCacheItem(track.id);
      // 有缓存，直接播放
      Media media = Media(tdir, httpHeaders: httpHeaders);
      await _loadMediaForPlayback(media, httpHeaders: httpHeaders);
      _loadedTrackId = track.id;
      currentPlayingOnlineCacheItem.value = cacheItem;
      if (!randommodetemplist.any((element) => element.id == track.id)) {
        if (randomTrackInsertAtHead) {
          randommodetemplist.insert(0, track);
          randomTrackInsertAtHead = false;
        } else {
          randommodetemplist.add(track);
        }
      } else if (isByClick) {
        // 如果是点击播放，且当前歌曲已经在随机列表中，则将其移动到列表头部
        randommodetemplist.removeWhere((element) => element.id == track.id);
        randommodetemplist.add(track);
      }

      Get.find<XLyricController>().loadLyric();
      if (!settingsController.volumnFollowSystem) {
        _player_settings['volume'] ??= 100.0;
      }
      await applyPlaybackVolume();
      unawaited(refreshCurrentLoudness());
      if (toSeek != null) {
        try {
          music_player.stream.duration
              .firstWhere((duration) => duration.inMilliseconds > 0)
              .then((duration) {
                if (toSeek != null && toSeek! < duration.inMilliseconds) {
                  music_player.seek(Duration(milliseconds: toSeek!));
                }
                toSeek = null;
              });
        } catch (e) {
          logger.e('seek error: $e');
        }
      }
      if (start) {
        await activateAudioSession();
        music_player.play();
        pendingPlay = false;
      } else {
        await consumePendingPlay();
      }
      await change_playback_state(track);
    } catch (e, stackTrace) {
      debugPrint('播放失败!!!!');
      debugPrint(e.toString());
      debugPrint(stackTrace.toString());
    }
  }

  void processMusicPlayerError(String error) {
    showErrorSnackbar('播放器错误', error);
    logger.e('Audio Player Error: $error');
    logger.d(music_player.state.audioParams);
    if (error.startsWith('Failed to open') && error.contains('http')) {
      String? id = currentTrack.id;
      if (isEmpty(id)) return;
      cacheController.cleanLocalCache(false, id, true).then((_) {
        toSeek = mediaState.value.position.inMilliseconds;
        playsong(currentTrack, start: true);
      });
    }
  }

  Future<void> bootstrapTrackSuccess(
    BootSuccessRes res,
    Track track, {
    bool start = true,
    Track? sTrack,
  }) async {
    try {
      if (isEmpty(await cacheController.getLocalCache(track.id))) {
        await cacheController.downloadAndCacheFile(res, track, sTrack: sTrack);
      }
      // 此时应正在缓存本地文件
      bootStraping.remove(sTrack?.id ?? track.id);
      unawaited(
        playsong(
          sTrack ?? track,
          start: start || pendingPlay,
          onBootstrapTrackSuccessCallback: true,
        ),
      );
    } catch (e) {
      logger.e('Error downloading or playing audio', error: e);
      bootstrapTrackFail(sTrack ?? track, error: e);
    }
  }

  Future<void> bootstrapTrackFail(
    Track track, {
    bool start = true,
    Object? error,
  }) async {
    logger.e('引导播放失败: ${track.title}', error: error);
    debugPrint(track.toJson().toString());
    // {id: netrack_2084034562, title: Anytime Anywhere, artist: milet, artist_id: neartist_31464106, album: Anytime Anywhere, album_id: nealbum_175250775, source: netease, source_url: https://music.163.com/#/song?id=2084034562, img_url: https://p1.music.126.net/11p2mKi5CMKJvAS43ulraQ==/109951168930518368.jpg, sourceName: 网易, $$hashKey: object:2884, disabled: false, index: 365, playNow: true, bitrate: 320kbps, platform: netease, platformText: 网易}\
    //去除引导状态
    bootStraping.remove(track.id);
    pendingPlay = false;
    showErrorSnackbar('播放失败', track.title);
    // 若用户欲播放的曲目就是当前曲目，则触发播放完成逻辑
    if (nowPlayingTrackId != track.id) {
      return;
    }
    var connectivityResult = await (Connectivity().checkConnectivity());
    debugPrint(connectivityResult.toString());
    while (connectivityResult == ConnectivityResult.none) {
      connectivityResult = await (Connectivity().checkConnectivity());
      debugPrint(connectivityResult.toString());
      // 等待三秒
      await Future.delayed(Duration(seconds: 3));
    }
    onPlaybackCompleted(force_next: true, start: start);
  }

  // final RxMap<int, AndroidEQBand> _bands = RxMap<int, AndroidEQBand>();
  // final androidEQInited = false.obs;

  // // Getter 用于访问频段数据
  // Map<int, AndroidEQBand> get bands => _bands;
  // double minGain = -1.0;
  // double maxGain = 1.0;
  // bool androidEQEnabled = false;
  // static const String androidEQEnabledKey = 'android_equalizer_enabled';
  // Future<void> initAndroidEqualizer() async {
  //   // 从设置中加载保存的频段数据
  //   final savedBands =
  //       Get.find<SettingsController>().settings['android_equalizer_bands'];
  //   if (savedBands != null && savedBands is List) {
  //     // 将 List 转换为 Map
  //     _bands.value = Map<int, AndroidEQBand>.fromEntries(
  //       savedBands.map<MapEntry<int, AndroidEQBand>>(
  //         (value) => MapEntry(
  //           value['index'] as int,
  //           AndroidEQBand.fromJson(value as Map<String, dynamic>),
  //         ),
  //       ),
  //     );
  //   }

  //   await equalizer.setEnabled(true);
  //   final parameters = await equalizer.parameters;
  //   minGain = parameters.minDecibels;
  //   maxGain = parameters.maxDecibels;
  //   for (var band in _bands.values) {
  //     band.gain = band.gain.clamp(minGain, maxGain);
  //   }
  //   final bands = parameters.bands;
  //   for (var band in bands) {
  //     if (_bands.containsKey(band.index)) {
  //       await band.setGain(_bands[band.index]!.gain);
  //       _bands[band.index]!.upperFrequency = band.upperFrequency;
  //       _bands[band.index]!.lowerFrequency = band.lowerFrequency;
  //       _bands[band.index]!.centerFrequency = band.centerFrequency;
  //     } else {
  //       _bands[band.index] = AndroidEQBand.fromAndroidEqualizerBand(band);
  //     }
  //   }
  //   androidEQInited.value = true;
  //   debounce(_bands, (callback) {
  //     _saveEqualizerBands();
  //   }, time: Duration(milliseconds: 100));
  // }

  // // 设置特定频段的增益
  // void setBandGain(int bandIndex, double gain) {
  //   if (!_bands.containsKey(bandIndex)) return;

  //   // 更新本地数据
  //   _bands[bandIndex]!.gain = gain;
  //   _bands.refresh();
  // }

  // // 保存均衡器频段设置
  // Future<void> _saveEqualizerBands() async {
  //   // 应用到均衡器
  //   final parameters = await equalizer.parameters;
  //   final bands = parameters.bands;
  //   for (var band in bands) {
  //     final bandData = _bands[band.index];
  //     if (bandData != null) {
  //       await band.setGain(bandData.gain);
  //     }
  //   }
  //   final bandsList = _bands.values.map((band) => band.toJson()).toList();
  //   Get.find<SettingsController>().settings['android_equalizer_bands'] =
  //       bandsList;
  //   logger.d('Saved equalizer bands: $bandsList');

  //   bool isPlayingBefore = music_player.playing;
  //   if (isPlayingBefore) await music_player.stop();
  //   // await music_player.load();
  //   if (isPlayingBefore) await music_player.play();
  // }

  Future<void> _saveSingleSetting(String key) async {
    final s = Get.find<SettingsController>();

    switch (key) {
      case 'player-settings':
        String jsonString = jsonEncode(_player_settings);
        await s.setString(key, jsonString);
        break;
      case 'current-playing':
        String jsonString = jsonEncode(currentPlayingRx);
        await s.setString(key, jsonString);
        break;
      default:
        throw Exception('Unknown key: $key');
    }
  }

  dynamic getPlayerSettings(String key) {
    return _player_settings[key];
  }

  void setPlayerSetting(String key, dynamic value) {
    if (key == 'playmode') {
      switch (value) {
        case 0:
          showInfoSnackbar('循环', null);
          break;
        case 1:
          showInfoSnackbar('随机', null);
          break;
        case 2:
          showInfoSnackbar('单曲', null);
          break;
        default:
          break;
      }
    }
    _player_settings[key] = value;
    if (key == nowPlayingTrackKey) setNowPlayingTrack();
  }

  void loadDatas({bool fromSettings = false}) {
    _player_settings.value =
        Get.find<SettingsController>().PlayController_player_settings;
    setNowPlayingTrack();
    currentPlayingRx.value =
        Get.find<SettingsController>().PlayController_current_playing;
    songReplaceSettingsSkipOnceSave = true;
    songReplaceSettings.value =
        Get.find<SettingsController>().PlayController_play_replace;
    if (fromSettings) {
      if (nowPlayingTrackRx.value != null) {
        playsong(nowPlayingTrackRx.value!, start: music_player.state.playing);
      }
    }
    initSysVolAndSet();
    setEq().catchError((e) {
      showErrorSnackbar('设置均衡器失败', e.toString());
    });
  }

  List<Track> get current_playing => currentPlayingRx.toList();
  void add_current_playing(List<Track> tracks) {
    for (var track in tracks) {
      if (!currentPlayingRx.any((element) => element.id == track.id)) {
        currentPlayingRx.add(track);
      }
    }
  }

  void set_current_playing(List<Track> tracks) {
    currentPlayingRx.value = tracks;
  }

  Track? getTrackById(String id) {
    return currentPlayingRx.firstWhereOrNull((track) => track.id == id);
  }

  void replaceTrack(Track newTrack, String repTrackId) {
    if (!playingIds.contains(newTrack.id)) {
      currentPlayingRx.value = currentPlayingRx.map((track) {
        if (track.id == repTrackId) {
          return newTrack;
        }
        return track;
      }).toList();
      return;
    }
    currentPlayingRx.removeWhere((track) => track.id == repTrackId);
  }

  /// 更新当前播放状态到 Supabase
  /// 将当前曲目、播放状态等信息同步到云端
  Future<void> updateContinuePlay({bool onlyPlaying = false}) async {
    try {
      if (settingsController.supabaseSubPlay == false) {
        logger.d('用户设置不同步播放状态，跳过同步');
        return;
      }
      if (onlyPlaying && !isplaying.value) {
        logger.d('仅在播放时同步，当前未播放，跳过同步');
        return;
      }
      if (receivedContinuePlay == false) {
        logger.d('未接收到继续播放状态，跳过同步播放状态');
        return;
      }
      // 检查是否已登录
      final authController = Get.find<SupabaseAuthController>();
      if (!authController.isLoggedIn.value) {
        logger.w('用户未登录，跳过同步播放状态');
        return;
      }

      // 获取当前曲目
      if (currentPlayingRx.isEmpty) {
        logger.w('当前播放列表为空，跳过同步');
        return;
      }

      final track = currentTrack;
      if (track.id.isEmpty) {
        logger.w('当前曲目ID为空，跳过同步');
        return;
      }

      // 获取设备ID
      final broadcastController = Get.find<BroadcastWsController>();
      final deviceId = broadcastController.deviceId;

      // 创建 SupaContinuePlay 对象
      final continuePlay = SupaContinuePlay(
        track: track,
        playing: isplaying.value,
        deviceId: deviceId,
        ext: {
          'volume': _player_settings['volume'],
          'playmode': _player_settings['playmode'],
          'pos': music_player.state.position.inMilliseconds,
        },
      );

      // 使用 upsert 操作（insert on conflict update）
      final supabase = Supabase.instance.client;
      final userId = authController.currentUser.value?.id;

      await supabase.from('continue_play').upsert(
        {
          'user_id': userId,
          'track': continuePlay.track.toJson(),
          'playing': continuePlay.playing,
          'ext': continuePlay.ext,
          'device_id': continuePlay.deviceId,
        },
        onConflict: 'user_id', // 根据 user_id 冲突时更新
      );

      logger.d('成功同步播放状态到 Supabase');
    } catch (e) {
      logger.e('同步播放状态失败: $e');
    }
  }

  /// 从 Supabase 查询当前用户的播放状态
  /// 返回 SupaContinuePlay 对象，如果没有数据返回 null
  Future<SupaContinuePlay?> getContinuePlay() async {
    try {
      // 检查是否已登录
      final authController = Get.find<SupabaseAuthController>();
      if (!authController.isLoggedIn.value) {
        logger.w('用户未登录，无法查询播放状态');
        return null;
      }

      final supabase = Supabase.instance.client;
      final userId = authController.currentUser.value?.id;

      final response = await supabase
          .from('continue_play')
          .select()
          .eq('user_id', userId!)
          .maybeSingle();

      if (response == null) {
        logger.d('当前用户没有播放状态数据');
        return null;
      }

      // 解析数据
      final continuePlay = SupaContinuePlay(
        track: Track.fromJson(response['track'] as Map<String, dynamic>),
        updTime: DateTime.parse(response['upd_time'] as String),
        playing: response['playing'] as bool,
        ext: response['ext'] as Map<String, dynamic>?,
        deviceId: response['device_id'] as String,
      );

      logger.d('成功获取播放状态: ${continuePlay.track.title}');
      return continuePlay;
    } catch (e) {
      logger.e('查询播放状态失败: $e');
      return null;
    }
  }

  // Sheet 控制相关
  final SheetController sheetController = SheetController();
  double get sheetMinHeight => 256.0.w;
  SheetOffset get sheetMinOffset => playSheetMinOffset;
  double get sheetMidHeight => 0.8.sw;
  SheetOffset get sheetMidOffset => playSheetMidOffset;
  double get playVMaxHeight => _playVMaxHeight ?? 0.8.sh;
  double? _playVMaxHeight;
  SheetOffset get playVMaxOffset => SheetOffset(1);
  set playVMaxHeight(double value) {
    _playVMaxHeight = value;
  }

  SettingsController settingsController = Get.find<SettingsController>();
  late AnimationController playVPlayBtnProcessController;

  // 播放按钮旋转曲线（默认为正弦缓入）
  final playButtonRotationCurve = 'easeInSine'.obs;
  Curve playButtonRotationCurveValue = CurveUtils.getCurveByName('easeInSine');

  void playVPlayBtnProcessControllerInit() {
    playVPlayBtnProcessController = AnimationController(
      vsync: this, // 使用 GetSingleTickerProviderStateMixin 提供的 vsync
      duration: Duration(
        milliseconds: settingsController.playVPlayBtnProcessControllerDuration,
      ),
    )..repeat(); // 无限循环旋转
  }

  RxBool showPlayVInlineLyricOp = false.obs;
  RxBool showPlayVInlineLyricVisible = false.obs;
  final sheetExpandRatio = 0.0.obs; // 展开比例 0.0-1.0
  Future<void> expandSheet() async {
    if (globalHorizon ||
        !sheetController.hasClient ||
        sheetController.metrics == null) {
      return;
    }
    await sheetController.animateTo(
      playVMaxOffset,
      duration: Duration(milliseconds: 300),
    );
  }

  Future<void> expandSheetToMid() async {
    if (globalHorizon ||
        !sheetController.hasClient ||
        sheetController.metrics == null) {
      return;
    }
    await sheetController.animateTo(
      sheetMidOffset,
      duration: Duration(milliseconds: 300),
    );
  }

  Future<void> collapseSheet() async {
    if (globalHorizon ||
        !sheetController.hasClient ||
        sheetController.metrics == null) {
      return;
    }
    await sheetController.animateTo(
      sheetMinOffset,
      duration: Duration(milliseconds: 300),
    );
  }

  /// Whether a route below the play sheet may handle a back gesture directly.
  ///
  /// The play sheet is stacked above the nested navigator instead of being a
  /// route in it. While the sheet is raised, nested routes must not claim the
  /// Android predictive-back gesture before the root back coordinator can
  /// collapse the sheet.
  bool get canPopInnerRoute {
    if (globalHorizon) return true;

    final metrics = sheetController.metrics;
    if (metrics == null) return true;

    const precisionTolerance = 1.0;
    return metrics.offset <= metrics.minOffset + precisionTolerance;
  }

  bool tryCollapseSheet() {
    if (globalHorizon ||
        !sheetController.hasClient ||
        sheetController.metrics == null) {
      return false;
    }
    if ((sheetController.metrics?.offset ?? sheetMinHeight) >
        (sheetMidHeight + playVMaxHeight) / 2) {
      expandSheetToMid();
      return true;
    } else if ((sheetController.metrics?.offset ?? sheetMinHeight) >
        (sheetMinHeight + sheetMidHeight) / 2) {
      collapseSheet();
      return true;
    }
    return false;
  }

  /// 处理 continue_play 更新事件
  /// [continuePlay] 播放状态数据
  /// [updateDeviceId] 触发更新的设备ID
  /// 由 SupabaseAuthController 调用
  void handleContinuePlayUpdate(
    SupaContinuePlay continuePlay,
    String updateDeviceId,
  ) {
    try {
      // 获取当前设备ID
      final broadcastController = Get.find<BroadcastWsController>();
      final currentDeviceId = broadcastController.deviceId;

      // 忽略自我设备触发的更新
      if (updateDeviceId == currentDeviceId && receivedContinuePlay) {
        logger.d('忽略自我设备触发的更新');
        return;
      }
      receivedContinuePlay = true;

      logger.i(
        '收到其他设备的播放状态更新: '
        '曲目=${continuePlay.track.title}, '
        '播放状态=${continuePlay.playing}, '
        '设备ID=${continuePlay.deviceId}',
      );

      // TODO: 这里可以添加处理逻辑，例如：
      // - 显示通知提示用户其他设备正在播放
      // - 根据用户设置自动同步播放状态
      // - 更新UI显示其他设备的播放信息等
      if (!bootStraping.containsKey(continuePlay.track.id) &&
          nowPlayingTrackId == continuePlay.track.id) {
        if (music_player.state.playing == false) {
          if ((continuePlay.updTime ?? DateTime.fromMillisecondsSinceEpoch(0))
              .isBefore(
                DateTime.fromMillisecondsSinceEpoch(
                  settingsController.settings[PlayController
                          .lastPositionUpdateTimeKey] ??
                      0,
                  isUtc: true,
                ),
              )) {
            return;
          }
          music_player.seek(
            Duration(milliseconds: (continuePlay.ext?['pos'] as int?) ?? 0),
          );
        }
        return;
      }
      if (music_player.state.playing) {
        showInfoSnackbar(
          '其他设备正在播放',
          '${continuePlay.track.title}',
          onTap: () {
            toSeek = continuePlay.ext?['pos'] as int?;
            playsong(continuePlay.track, start: true, isByClick: true);
          },
        );
        return;
      }
      toSeek = continuePlay.ext?['pos'] as int?;
      playsong(continuePlay.track, start: false, isByClick: false);
    } catch (e) {
      logger.e('处理 continue_play 更新失败: $e');
    }
  }

  void selectReplaceSong(Track source) {
    if (isSongReplacingSource.value) {
      songReplaceSourceTrack.value = source;
      showInfoSnackbar('已选择 ${source.title} 作为歌曲信息及歌词来源', null);
    } else {
      songReplaceTargetTrack.value = source;
      showInfoSnackbar('已选择 ${source.title} 作为音频数据来源', null);
    }
    songReplaceAdding.value = false;
    if (!Get.find<RouteController>().inSongReplacePage.value) {
      Get.toNamed(RouteName.songReplacePage, id: 1);
    }
  }

  Stream<int> get secStr =>
      mediaState.stream.map((state) => state.position.inSeconds).distinct();
  StreamSubscription<int>? showTimeInAlbumSub;
  Future<void> showTimeInAlbum(bool enable) async {
    if (enable) {
      await showTimeInAlbumSub?.cancel();
      showTimeInAlbumSub = secStr.listen((time) {
        change_playback_state(null, sec: time);
      });
    } else {
      await showTimeInAlbumSub?.cancel();
    }
  }
}
