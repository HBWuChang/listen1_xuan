import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:figma_squircle/figma_squircle.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide CircularProgressIndicator;
import 'dart:async';
import 'package:flutter/rendering.dart';
import 'package:flutter_lyric/core/lyric_model.dart';
import 'package:flutter/material.dart'
    hide CircularProgressIndicator, LinearProgressIndicator;
import 'package:listen1_xuan/bodys.dart';
import 'package:listen1_xuan/controllers/controllers.dart';
import 'package:listen1_xuan/controllers/theme.dart';
import 'package:listen1_xuan/main.dart';
import 'dart:io';
import 'package:extended_image/extended_image.dart';
import 'package:audio_service/audio_service.dart';
import 'package:listen1_xuan/pages/lyric/lyric_page.dart';
import 'package:listen1_xuan/widgets/ext/ext_widget.dart';
import 'package:listen1_xuan/widgets/motor_progress_indicator_xuan.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:motor/motor.dart';
import 'package:rxdart/rxdart.dart' as rxdart;
import 'package:flutter/foundation.dart';
import 'package:smooth_sheets/smooth_sheets.dart';
import 'constants/network_defaults.dart';
import 'funcs.dart';
import 'package:vibration/vibration.dart';
import 'package:logger/logger.dart';
import 'dart:math';
import 'global_settings_animations.dart';
import 'package:smtc_windows/smtc_windows.dart';
import 'package:windows_taskbar/windows_taskbar.dart';
import 'package:get/get.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:listen1_xuan/models/Track.dart';
import 'package:listen1_xuan/models/MediaState.dart';
import 'package:badges/badges.dart' as badges;
import 'package:material_wave_slider/material_wave_slider.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'widgets/container_with_outer_shadow.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:animated_digit/animated_digit.dart';
import 'widgets/showVolumeSlider.dart';
import 'pages/play/play_sheet_edge_drag.dart';
import 'pages/play/play_button_rotation.dart';
import 'utils/curve_utils.dart';

part 'pages/play/play_v2.dart';
part 'pages/play/play_h.dart';
part 'pages/play/play_widgets.dart';

enum PlayVBtns {
  volumeSlider('显示音量滑块'),
  playMode('播放模式'),
  previous('上一曲'),
  playPause('播放/暂停'),
  next('下一曲'),
  nowPlayinglist('正在播放列表'),
  songDialog('歌曲信息');

  final String desc;
  const PlayVBtns(this.desc);
}

// Windows Taskbar API 调用的安全包装器
// 用于处理窗口未初始化的情况
bool _windowsTaskbarInitialized = false;
PlayController _playController = Get.find<PlayController>();
Future<bool> safeCallWindowsTaskbar(
  Future<void> Function() apiCall,
  String operationName,
) async {
  if (!isWindows) return true;

  // 如果已经初始化过,直接调用
  if (_windowsTaskbarInitialized) {
    try {
      await apiCall();
      return true;
    } catch (e) {
      debugPrint('WindowsTaskbar.$operationName 调用失败: $e');
      return false;
    }
  }

  // 首次调用,需要验证
  try {
    await apiCall();
    _windowsTaskbarInitialized = true;
    debugPrint('WindowsTaskbar.$operationName 调用成功，已标记为初始化');
    return true;
  } catch (e) {
    debugPrint('WindowsTaskbar.$operationName 调用失败(窗口可能未初始化): $e');
    return false;
  }
}

class FileLogOutput extends LogOutput {
  final File file;

  FileLogOutput(this.file);

  @override
  void output(OutputEvent event) {
    for (var line in event.lines) {
      file.writeAsStringSync(
        '${DateTime.now()}: $line\n',
        mode: FileMode.append,
      );
    }
  }
}

var playmode = 1.obs;
List<Track> randommodetemplist = [];
bool randomTrackInsertAtHead = false;
Future<void> onPlaybackCompleted({
  bool force_next = false,
  bool start = true,
}) async {
  await fresh_playmode();
  final current_playing = await get_current_playing();
  final nowplaying_track = await getnowplayingsong();
  debugPrint('onPlaybackCompleted');
  debugPrint(nowplaying_track.toString());
  if (current_playing.length == 1 && force_next) {
    return;
  }
  if (_playController.nextTrack != null) {
    await playsong(_playController.nextTrack!, start: start);
    _playController.nextTrack = null;
    return;
  }
  if (nowplaying_track['index'] != -1) {
    final index = nowplaying_track['index'];
    switch (playmode.value) {
      case 0:
        if (index + 1 < current_playing.length) {
          await playsong(current_playing[index + 1], start: start);
        } else {
          if (Get.find<SettingsController>().stopOnPlayListEnd) {
            await globalPause();
            await globalSeek(Duration.zero);
          } else {
            await playsong(current_playing[0], start: start);
          }
        }
        break;
      case 1:
        int t = randommodetemplist
            .map((e) => e.id)
            .toList()
            .indexOf(nowplaying_track['track'].id);
        if (t != randommodetemplist.length - 1 && t != -1) {
          Track tt = randommodetemplist[t + 1];
          if (current_playing.any((element) => element.id == tt.id)) {
            await playsong(tt, start: start);
            return;
          }
        }
        final randomIndex = Get.find<PlayController>().random.nextInt(
          current_playing.length,
        );
        Track track = current_playing[randomIndex];
        randommodetemplist.removeWhere((element) => element.id == track.id);
        await playsong(track, start: start);
        break;
      case 2:
        if (force_next) {
          index + 1 < current_playing.length
              ? await playsong(current_playing[index + 1], start: start)
              : await playsong(current_playing[0], start: start);
          break;
        }
        await _playController.music_player.seek(Duration.zero);
        if (start) {
          await _playController.activateAudioSession();
          await _playController.music_player.play();
        }
        break;
      default:
        break;
    }
  }
}

Future<String> get_local_cache(String id) async {
  return await Get.find<CacheController>().getLocalCache(id);
}

Future<void> set_local_cache(String id, String path) async {
  Get.find<CacheController>().setLocalCache(id, path);
}

// Future<void> clean_local_cache([bool all = false]) async {
Future<void> clean_local_cache([bool all = false, String id = '']) async {
  await Get.find<CacheController>().cleanLocalCache(all, id);
}

void add_current_playing(List<Track> tracks) {
  _playController.add_current_playing(tracks);
}

void set_current_playing(List<Track> tracks) async {
  _playController.set_current_playing(tracks);
}

List<Track> get_current_playing() {
  return _playController.current_playing;
}

Future<Map<String, dynamic>> getnowplayingsong() async {
  final nowplaying_track_id = _playController.nowPlayingTrackId;
  final current_playing = await get_current_playing();
  for (var track in current_playing) {
    if (track.id == nowplaying_track_id) {
      return {'track': track, 'index': current_playing.indexOf(track)};
    }
  }
  return {'track': {}, 'index': -1};
}

Future<void> bind_smtc() async {
  try {
    if (isWindows) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          smtc.buttonPressStream.listen((event) {
            switch (event) {
              case PressedButton.play:
                smtc.setPlaybackStatus(PlaybackStatus.playing);
                globalPlay();
                break;
              case PressedButton.pause:
                smtc.setPlaybackStatus(PlaybackStatus.paused);
                globalPause();
                break;
              case PressedButton.next:
                print('Next');
                globalSkipToNext();
                break;
              case PressedButton.previous:
                print('Previous');
                globalSkipToPrevious();
                break;
              case PressedButton.stop:
                globalChangePlayMode();
                break;
              default:
                break;
            }
          });
        } catch (e) {
          debugPrint("Error: $e");
        }
      });
    }
  } catch (e) {
    debugPrint('绑定SMTC失败');
    debugPrint(e.toString());
  }
}

MediaItem? _currentMediaItem;
MediaItem? _currentShowMediaItem;
MediaItem? get showItem => _currentShowMediaItem ?? _currentMediaItem;
int lastSec = 0;
String get fSec => formatDuration(Duration(seconds: lastSec));
Future<void> change_playback_state(
  Track? track, {
  LyricLine? lyric,
  bool onDisableLyricUpdate = false,
  int? sec,
}) async {
  try {
    if (onDisableLyricUpdate && _currentMediaItem != null) {
      (Get.find<AudioHandlerController>().audioHandler as AudioPlayerHandler)
          .change_playbackstate(_currentMediaItem!);
    }
    if (lyric != null) {
      if (showItem == null) return;
      // 用原始曲目元数据做基准：_currentShowMediaItem 每次显示歌词都会被覆盖，
      // 直接复用会把上一句歌词累加进 artist。
      final base = _currentMediaItem ?? showItem!;
      bool show = Get.find<SettingsController>().tryShowLyricInNotification;
      bool showInTitle =
          Get.find<SettingsController>().tryShowLyricInNotificationInTitle;
      bool showTra = Get.find<SettingsController>().showLyricTranslation.value;
      if (!show && !showInTitle) return;
      if (((isAndroid && show) || !isAndroid) && showInTitle) {
        MediaItem _item = base.copyWith(
          title:
              '${lyric.text}${!isEmpty(lyric.translation) && showTra ? '\n${lyric.translation}' : ''}',
          artist: isEmpty(base.artist)
              ? base.title
              : '${base.title} - ${base.artist}',
        );
        (Get.find<AudioHandlerController>().audioHandler as AudioPlayerHandler)
            .change_playbackstate(_item);
      } else if (isAndroid && show) {
        MediaItem _item = showItem!.copyWith(displayTitle: lyric.text);
        if (showTra) {
          _item = _item.copyWith(
            displaySubtitle: !isEmpty(lyric.translation)
                ? lyric.translation
                : null,
          );
        }
        (Get.find<AudioHandlerController>().audioHandler as AudioPlayerHandler)
            .change_playbackstate(_item);
      }

      return;
    }
    if (sec != null) {
      lastSec = sec;
      if (showItem == null) return;
      MediaItem _item = showItem!.copyWith(album: fSec);
      (Get.find<AudioHandlerController>().audioHandler as AudioPlayerHandler)
          .change_playbackstate(_item);
      return;
    }
    if (track == null) return;
    debugPrint('开始更新播放状态');
    // broadcastWs();
    // 使用 Completer 来等待 _duration 被赋值
    final Completer<void> completer = Completer<void>();
    _playController.music_player.stream.duration.listen((duration) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    });

    // 等待 _duration 被赋值
    await completer.future;
    // 获取音频文件的时长

    final _duration = await _playController.music_player.state.duration;
    MediaItem _item;
    _item = MediaItem(
      id: track.id,
      title: track.title!,
      artist: track.artist,
      album: track.album,
      artUri: Uri.parse(
        track.img_url == null
            ? 'https://s.040905.xyz/d/v/business-spirit-unit.gif?sign=uDy2k6zQMaZr8CnNBem03KTPdcQGX-JVOIRcEBcVOhk=:0'
            : track.img_url!,
      ),
      duration: _duration,
      artHeaders: kGlobalDefaultHeaders,
    );
    _currentMediaItem = _item;
    (Get.find<AudioHandlerController>().audioHandler as AudioPlayerHandler)
        .change_playbackstate(_item);
    if (isWindows) {
      safeCallWindowsTaskbar(
        () =>
            WindowsTaskbar.setWindowTitle('${track.title!} - ${track.artist!}'),
        'setWindowTitle',
      );
      try {
        smtc.updateMetadata(
          MusicMetadata(
            title: track.title,
            album: track.album,
            albumArtist: track.artist,
            artist: track.artist,
            thumbnail: track.img_url,
          ),
        );
      } catch (e) {
        smtc = SMTCWindows(
          metadata: MusicMetadata(
            title: track.title,
            album: track.album,
            albumArtist: track.artist,
            artist: track.artist,
            thumbnail: track.img_url,
          ),
        );
      }
    }
    debugPrint('更新播放状态成功');
  } catch (e) {
    debugPrint('更新播放状态失败');
    debugPrint(e.toString());
  }
}

Future<void> playsong(
  Track track, {
  bool start = true,
  bool onBootstrapTrackSuccessCallback = false,
  bool isByClick = false,
}) async {
  await _playController.playsong(
    track,
    start: start,
    onBootstrapTrackSuccessCallback: onBootstrapTrackSuccessCallback,
    isByClick: isByClick,
  );
}

Future<void> fresh_playmode() async {
  try {
    playmode.value = _playController.getPlayerSettings("playmode");
  } catch (e) {
    playmode.value = 0;
    _playController.setPlayerSetting("playmode", playmode.value);
  }
}

bool change_p = false;

/// 打开歌词页面
void _openLyricPage() {
  if (!globalHorizon) {
    if (!_playController.sheetController.hasClient ||
        _playController.sheetController.metrics == null) {
      return;
    }
    _playController.sheetController.animateTo(
      _playController.playVMaxOffset,
      duration: const Duration(milliseconds: 600),
    );
    return;
  }
  // 使用路由导航到歌词页面
  if (Get.find<RouteController>().inLyricPage.value) {
    Get.back(id: 1);
  } else {
    Get.toNamed(RouteName.lyricPage, id: 1);
  }
}

void _openNowPlayListPage() {
  // 使用路由导航到歌词页面
  if (Get.find<RouteController>().inNowPlayListPage.value) {
    if (Get.find<PlayController>().tryCollapseSheet()) return;
    Get.back(id: 1);
  } else {
    Get.toNamed(RouteName.nowPlayingPage, id: 1);
  }
}

class Play extends StatefulWidget {
  final bool horizon;
  Play({this.horizon = false});
  @override
  _PlayState createState() => _PlayState();
}

late SMTCWindows smtc;
Offset? position;

class _PlayState extends State<Play> {
  @override
  Widget build(BuildContext context) {
    Widget ctx_bu = GetBuilder<AudioHandlerController>(
      builder: (controller) {
        if (controller.loading.value) {
          return Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: widget.horizon
                  ? EdgeInsets.zero
                  : EdgeInsets.only(bottom: max((256.w - 64) / 2, 0)),
              child: globalLoadingAnime,
            ),
          );
        } else {
          if (widget.horizon) return playH().sbh(60);
          final player = playV2;
          return isIos
              ? PlaySheetEdgeDrag(
                  controller: _playController.sheetController,
                  child: player,
                )
              : player;
        }
      },
    );

    return ctx_bu;
  }
}

Stream<MediaState> get _mediaStateStream => _playController.mediaState.stream;
Stream<int> get _mediaPositionHourStream =>
    _mediaStateStream.map((state) => state.position.inHours).distinct();
Stream<int> get _mediaPositionMinuteStream => _mediaStateStream
    .map((state) => state.position.inMinutes.remainder(60))
    .distinct();
Stream<int> get _mediaPositionSecondStream => _mediaStateStream
    .map((state) => state.position.inSeconds.remainder(60))
    .distinct();

Stream<int> get _mediaDurationHourStream =>
    _mediaStateStream.map((state) => state.duration.inHours).distinct();
Stream<int> get _mediaDurationMinuteStream => _mediaStateStream
    .map((state) => state.duration.inMinutes.remainder(60))
    .distinct();
Stream<int> get _mediaDurationSecondStream => _mediaStateStream
    .map((state) => state.duration.inSeconds.remainder(60))
    .distinct();

Stream<int> get _mediaBufferHourStream =>
    _mediaStateStream.map((state) => state.buffer.inHours).distinct();
Stream<int> get _mediaBufferMinuteStream => _mediaStateStream
    .map((state) => state.buffer.inMinutes.remainder(60))
    .distinct();
Stream<int> get _mediaBufferSecondStream => _mediaStateStream
    .map((state) => state.buffer.inSeconds.remainder(60))
    .distinct();
Stream<bool> get _mediaBufferingStream =>
    _mediaStateStream.map((state) => state.buffering).distinct();

IconButton _button(
  IconData iconData,
  VoidCallback onPressed, {
  bool h = false,
}) => IconButton(
  icon: Icon(iconData),
  iconSize: h ? 32 : 100.0.w,
  alignment: Alignment.center,
  onPressed: onPressed,
);

Future<void> globalPlayOrPause() async {
  if (!_playController.music_player.state.playing) {
    await _playController.activateAudioSession();
  }
  await _playController.music_player.playOrPause();
}

Future<void> globalPlay() async {
  await _playController.activateAudioSession();
  _playController.music_player.play();
}

Future<void> globalPause() async {
  _playController.onUserPause();
  _playController.music_player.pause();
}

Future<void> globalSeek(Duration? position, {double? process}) async {
  if (position == null && process != null) {
    position = Duration(
      milliseconds:
          (process *
                  (_playController
                          .music_player
                          .state
                          .duration
                          ?.inMilliseconds ??
                      0))
              .round(),
    );
  }
  if (position == null) return;
  _playController.music_player.seek(position);
  if (_playController.needUpdatePosToAudioService.value > 10000) {
    _playController.needUpdatePosToAudioService.value = 0;
  } else {
    _playController.needUpdatePosToAudioService.value++;
  }
}

Future<void> globalSeekToNext({
  Duration time = const Duration(seconds: 3),
}) async {
  var now_pos = _playController.music_player.state.position;
  var next_pos = now_pos + time;
  var max_pos = _playController.music_player.state.duration ?? now_pos;
  if (next_pos > max_pos) {
    next_pos = max_pos;
  }
  _playController.music_player.seek(next_pos);
}

Future<void> globalSeekToPrevious({
  Duration time = const Duration(seconds: 3),
}) async {
  var now_pos = _playController.music_player.state.position;
  var next_pos = now_pos < time ? Duration.zero : now_pos - time;
  _playController.music_player.seek(next_pos);
}

Future<void> globalVolumeUp({double step = 2}) async {
  var now_pos = _playController.currentVolume;
  var next_pos = now_pos + step;
  if (next_pos > 100) {
    next_pos = 100;
  }
  _playController.currentVolume = next_pos;
}

Future<void> globalVolumeDown({double step = 2}) async {
  var now_pos = _playController.currentVolume;
  var next_pos = now_pos - step;
  if (next_pos < 0) {
    next_pos = 0;
  }
  _playController.currentVolume = next_pos;
}

Future<void> globalSkipToPrevious() async {
  await fresh_playmode();

  final current_playing = await get_current_playing();
  final nowplaying_track = await getnowplayingsong();
  if (nowplaying_track['index'] != -1) {
    final index = nowplaying_track['index'];
    switch (playmode.value) {
      case 0:
        index - 1 >= 0
            ? await playsong(current_playing[index - 1])
            : await playsong(current_playing[current_playing.length - 1]);
        break;
      case 1:
        try {
          int t = randommodetemplist
              .map((e) => e.id)
              .toList()
              .indexOf(nowplaying_track['track'].id);
          if (t > 0) {
            Track tt = randommodetemplist[t - 1];
            if (current_playing.any((element) => element.id == tt.id)) {
              await playsong(tt);
              return;
            }
          }
        } catch (e) {
          print(e);
        }
        final randomIndex = Get.find<PlayController>().random.nextInt(
          current_playing.length,
        );
        Track track = current_playing[randomIndex];
        randommodetemplist.removeWhere((element) => element.id == track.id);
        randomTrackInsertAtHead = true; // 下次插入到头部
        await playsong(track);
        break;
      case 2:
        await playsong(current_playing[index]);
        break;
      default:
        break;
    }
  }
}

Future<void> globalSkipToNext() async {
  await onPlaybackCompleted(force_next: true);
}

Future<int> globalChangePlayMode() async {
  change_p = true;
  await fresh_playmode();
  playmode.value = (playmode.value + 1) % 3;
  _playController.setPlayerSetting("playmode", playmode.value);
  broadcastWs();
  return playmode.value;
}

Player get _music_player => _playController.music_player;

class AudioPlayerHandler extends BaseAudioHandler with SeekHandler {
  /// 浏览树根节点 id，与 AudioService.java 的 BROWSABLE_ROOT_ID 一致
  static const String browseRootId = 'root';

  /// 最近播放根节点 id，与 AudioService.java 的 RECENT_ROOT_ID 一致。
  /// 客户端（Android Auto / 系统助理）带 EXTRA_RECENT 请求时会拿到该 parentId
  static const String browseRecentId = 'recent';

  /// 浏览树中「当前播放列表」分类 id，是 root 下唯一的入口
  static const String browseCurrentPlayingId = 'current_playing';

  /// 车机点播时携带完整曲目的 extras 键
  static const String trackExtrasKey = 'track';

  /// 曲目没有封面时的兜底图
  static const String fallbackArtUri =
      'https://s.040905.xyz/d/v/business-spirit-unit.gif?sign=uDy2k6zQMaZr8CnNBem03KTPdcQGX-JVOIRcEBcVOhk=:0';

  /// 浏览树与播放队列共用的 Track -> MediaItem 转换。
  /// id 直接使用 Track.id，供 playFromMediaId 反查曲目；
  /// extras 里带一份压缩后的 Track，使车机点播命中浏览树内容时无需重走网络解析。
  MediaItem _trackToMediaItem(Track track) => MediaItem(
    id: track.id,
    title: track.title ?? '',
    artist: track.artist,
    album: track.album,
    artUri: Uri.parse(track.img_url ?? fallbackArtUri),
    artHeaders: kGlobalDefaultHeaders,
    playable: true,
    extras: {trackExtrasKey: track.toBase64WithGzip()},
  );

  /// 从 playFromMediaId 的 extras 里取回完整曲目，id 不匹配则视为无效
  Track? _trackFromExtras(String mediaId, Map<String, dynamic>? extras) {
    final raw = extras?[trackExtrasKey];
    if (raw is! String || raw.isEmpty) return null;
    try {
      final track = Track.fromBase64MaybeGzip(raw);
      return track.id == mediaId ? track : null;
    } catch (e) {
      debugPrint('[AudioPlayerHandler] 解析曲目 extras 失败: $e');
      return null;
    }
  }

  /// 把当前播放列表同步给系统，车机的队列视图依赖它
  void _publishQueue() {
    if (queue.isClosed) return;
    queue.add(_playController.current_playing.map(_trackToMediaItem).toList());
  }

  /// 已订阅的子节点变更提醒。
  /// 冷启动时车机可能在 Dart 侧就绪前就查过浏览树（此时原生侧只能返回空列表），
  /// 靠这个流把后续的内容变化推给客户端，否则车机需重新绑定才能刷新。
  final Map<String, rxdart.BehaviorSubject<Map<String, dynamic>>>
  _childrenChangedSubjects = {};

  /// 停止播放后多久释放媒体会话（控制中心卡片随之消失）
  static const Duration sessionIdleReleaseDelay = Duration(minutes: 30);

  /// 手动触发一次播放状态重算并发布。
  /// playbackState 已被 Rx.merge(...).pipe() 接管（处于 addStream 状态），
  /// 直接 add 会报 "You cannot add items while items are being added from
  /// addStream"，所以只能从这个流参与合并后再由 _transformEvent 产出。
  final rxdart.BehaviorSubject<int> _stateSync = rxdart.BehaviorSubject<int>();
  int _stateSyncTicks = 0;

  /// 请求重算并发布一次播放状态
  void _publishStateNow() {
    if (_stateSync.isClosed) return;
    _stateSync.add(++_stateSyncTicks);
  }

  /// 会话已进入空闲释放态（已发布过 idle，原生侧会 deactivate + stopSelf）
  bool _sessionIdle = false;

  /// 启动后是否已用真实曲目激活过会话，只做一次
  bool _sessionActivatedOnce = false;

  Timer? _idleReleaseTimer;

  /// Initialise our audio handler.
  static final _item = MediaItem(
    id: 'https://s.040905.xyz/d/v/temp/%E5%91%A8%E6%9D%B0%E4%BC%A6%20-%20%E6%9C%80%E4%BC%9F%E5%A4%A7%E7%9A%84%E4%BD%9C%E5%93%81%20%5Bmqms2%5D.mp3?sign=fNa5fJ-EtPzcIs_UlZYKYrjNgKhbYy7pKAgpcLEKC6M=:0',
    // album: "Science Friday",
    title: "test",
    // artist: "Science Friday and WNYC Studios",
    // duration: Duration(milliseconds: 5739820),
    artUri: Uri.parse(
      'https://s.040905.xyz/d/v/business-spirit-unit.gif?sign=uDy2k6zQMaZr8CnNBem03KTPdcQGX-JVOIRcEBcVOhk=:0',
    ),
  );
  AudioPlayerHandler() {
    // So that our clients (the Flutter UI and the system notification) know
    // what state to display, here we set up our audio handler to broadcast all
    // playback state changes as they happen via playbackState...

    // 使用 merge 替代 combineLatest2，任一流更新即立即发出
    rxdart.Rx.merge([
          _playController.music_player.stream.playing,
          _playController.updatePosToAudioServiceNow.stream.cast<int>(),
          _stateSync,
        ])
        .map((_) => _playController.music_player.state.playing)
        .map(_transformEvent)
        .pipe(playbackState);
    // _playController.music_player.stream.duration
    //     .map(_transformEvent)
    //     .pipe(playbackState);
    // ... and also the current media item via mediaItem.
    // 占位曲目只给 Android/macOS 用：iOS 一旦发布占位元数据，
    // 控制中心会直接把“test”这种假卡片当成当前播放。
    if (!isIos) mediaItem.add(_item);

    // Load the player.
    // TODO 初始化问题
    // if (_playController.music_player.state.track == null) {
    //   _playController.music_player.setAudioSource(
    //     AudioSource.uri(Uri.parse(_item.id)),
    //     preload: false,
    //   );
    // }
    _playController.music_player.stream.completed.listen((finish) {
      if (finish) {
        onPlaybackCompleted();
      }
    });

    // 当前播放列表变化时同步系统播放队列，车机才能显示出可切换的曲目列表
    _playController.currentPlayingRx.listen((_) => _publishQueue());
    _publishQueue();

    // 暂停后开始计时，长时间不播放就把会话交还给系统
    _playController.music_player.stream.playing.listen((playing) {
      if (playing) {
        _idleReleaseTimer?.cancel();
        _sessionIdle = false;
        return;
      }
      _scheduleIdleRelease();
    });
  }

  /// 停止播放 [sessionIdleReleaseDelay] 后释放会话，避免长期占用控制中心槽位
  void _scheduleIdleRelease() {
    _idleReleaseTimer?.cancel();
    _idleReleaseTimer = Timer(sessionIdleReleaseDelay, () {
      if (_music_player.state.playing) return;
      releaseSession();
    });
  }

  /// 启动时用当前曲目把会话置为 active，并发布真实的暂停态元数据，
  /// 使控制中心的媒体卡片立刻归属本应用（用户可再点一次直接播放），
  /// 硬件媒体按键也从这时起才开始定向路由到本应用。
  /// 没有历史曲目时什么都不做，避免出现占位卡片。
  Future<void> activateSessionWithCurrentTrack() async {
    if (_sessionActivatedOnce) return;
    final track = _playController.nowPlayingTrackRx.value;
    if (track == null) return;
    _sessionActivatedOnce = true;
    final current = mediaItem.hasValue ? mediaItem.value : null;
    if (current?.id != track.id) {
      change_playbackstate(_trackToMediaItem(track));
    }
    // 等 mediaItem 先送达原生侧，再发布状态触发会话激活
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _sessionIdle = false;
    _publishStateNow();
  }

  /// 释放会话：发布 idle 状态，原生侧会 deactivateMediaSession + stopSelf，
  /// 控制中心卡片消失；下次播放会自动重新激活。
  void releaseSession() {
    if (_sessionIdle) return;
    if (_music_player.state.playing) return;
    _sessionIdle = true;
    _publishStateNow();
  }

  // void change_playbackstate(PlaybackState _playbackState) {
  void change_playbackstate(MediaItem _item) {
    // All options shown:
    // playbackState.add(_playbackState);
    _currentShowMediaItem = _item;
    mediaItem.add(_item);
  }
  // In this simple example, we handle only 4 actions: play, pause, seek and
  // stop. Any button press from the Flutter UI, notification, lock screen or
  // headset will be routed through to these 4 methods so that you can handle
  // your audio playback logic in one place.

  // @override
  // Future<void> play() => _player.play();
  @override
  Future<void> play() => _playController.requestPlay();

  // @override
  // Future<void> pause() => _playController.music_player.pause();
  @override
  Future<void> pause() => globalPause();

  @override
  Future<void> seek(Duration position) => globalSeek(position);
  @override
  Future<void> skipToPrevious() => globalSkipToPrevious();

  @override
  Future<void> skipToNext() => globalSkipToNext();

  /// MediaBrowserService 浏览树。
  /// root 只暴露「当前播放列表」一个分类；recent 分支返回同源内容，
  /// 以满足 Android Auto / 系统助理带 EXTRA_RECENT 的请求。
  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    switch (parentMediaId) {
      case browseRootId:
        // playable 为 false 时原生侧会标记为 FLAG_BROWSABLE，即可下钻的分类
        return const [
          MediaItem(
            id: browseCurrentPlayingId,
            title: '当前播放列表',
            playable: false,
          ),
        ];
      case browseCurrentPlayingId:
      case browseRecentId:
        return _playController.current_playing.map(_trackToMediaItem).toList();
      default:
        return const [];
    }
  }

  /// 车机/系统按 mediaId 点播。mediaId 为 Track.id，
  /// 未命中当前播放列表时由 PlayController 走 provider 网络解析。
  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    await _playController.playTrackById(
      mediaId,
      hintedTrack: _trackFromExtras(mediaId, extras),
    );
  }

  /// 车机在队列里直接选曲（索引基于已发布的 queue，即当前播放列表）
  @override
  Future<void> skipToQueueItem(int index) async {
    final list = _playController.current_playing;
    if (index < 0 || index >= list.length) return;
    await _playController.playsong(list[index], start: true);
  }

  @override
  rxdart.ValueStream<Map<String, dynamic>> subscribeToChildren(
    String parentMediaId,
  ) {
    if (parentMediaId != browseCurrentPlayingId &&
        parentMediaId != browseRecentId) {
      return super.subscribeToChildren(parentMediaId);
    }
    return _childrenChangedSubjects.putIfAbsent(parentMediaId, () {
      final subject = rxdart.BehaviorSubject<Map<String, dynamic>>.seeded(
        <String, dynamic>{},
      );
      _playController.currentPlayingRx.listen(
        (_) => subject.add(<String, dynamic>{}),
      );
      return subject;
    });
  }

  /// 当前播放曲目在已发布队列中的下标，供车机高亮正在播放的项
  int? get _currentQueueIndex {
    final id = _playController.nowPlayingTrackId;
    if (id.isEmpty) return null;
    final index = _playController.current_playing.indexWhere(
      (track) => track.id == id,
    );
    return index < 0 ? null : index;
  }

  PlaybackState _transformEvent(bool playing) {
    if (_music_player.state.playing) _sessionIdle = false;
    // 换曲时 mpv 会先停后载，这里把短暂 paused 吞掉：
    // 一旦把 paused 上报给系统，MediaRemote 会把 Now Playing 归属让给其它应用
    // （如已暂停的 Apple Music），且恢复播放后也不会自动收回。
    final playingForSystem =
        _music_player.state.playing ||
        _playController.isInTrackSwitchWindow;
    // 没有任何曲目时上报 idle：既不会激活会话，也会让已激活的会话被释放，
    // 避免控制中心出现点不动的占位卡片
    final noTrack = _playController.nowPlayingTrackRx.value == null;
    return PlaybackState(
      controls: _playController.sortedAndroidControls,
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices:
          Get.find<SettingsController>().androidActionSort,
      // 空闲释放后持续上报 idle，原生侧才不会因为普通状态更新又把会话激活
      processingState: ((_sessionIdle || noTrack) && !isIos)
          ? AudioProcessingState.idle
          : (_music_player.state.completed
                ? AudioProcessingState.completed
                : AudioProcessingState.ready),
      updatePosition: _music_player.state.position,
      playing: playingForSystem,
      bufferedPosition: _music_player.state.buffer,
      queueIndex: _currentQueueIndex,
    );
  }
}

/// 格式化时长
String formatDuration(Duration duration) {
  String twoDigits(int n) => n.toString().padLeft(2, '0');
  String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
  String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
  if (duration.inHours > 0) {
    return '${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds';
  }
  return '$twoDigitMinutes:$twoDigitSeconds';
}
