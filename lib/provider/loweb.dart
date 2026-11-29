import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:listen1_xuan/controllers/controllers.dart';
import 'package:listen1_xuan/models/Playlist.dart';
import 'package:listen1_xuan/models/Track.dart';
import 'package:listen1_xuan/models/bootStrapTrackRes.dart';
import 'base.dart';
import 'bilibili.dart';
import 'netease.dart';
import 'myplaylist.dart';
import 'qq.dart';
import 'kugou.dart';

Provider get provider => Get.find<Provider>();
List<BaseProvider> get providers => Get.find<Provider>().getAllProviders();
List<BaseProvider> get supportShowPlaylistProviders => Get.find<Provider>()
    .getAllProviders()
    .where((p) => p.supportShowPlaylist)
    .toList();
List<BaseProvider> get supportShowPlaylistProvidersH => Get.find<Provider>()
    .getAllProviders()
    .where((p) => p.supportShowPlaylist && p.isLocal == false)
    .toList();

class Provider extends GetxService {
  final List<BaseProvider> providers = [];
  @override
  void onInit() {
    super.onInit();
    // providers.addAll([Netease(), MyPlaylist()]);
    // 注意：必须显式写出类型参数。
    // 若写成 `providers.addAll([Get.put(Netease()), ...])`，列表字面量的上下文类型是
    // `List<BaseProvider>`，Dart 会把泛型实参推断为 `BaseProvider`（`Get.put<BaseProvider>`）。
    // 而 GetX 的 `put<S>` 内部是 `_insert(...)` 后 `return find<S>()`：五个实例会共用同一个
    // 注册键 `BaseProvider`，且已存在的单例不会被覆盖，于是 `find<BaseProvider>()` 每次都返回
    // 第一个实例（Netease），列表变成 5 个 Netease，同时 `Get.find<Bilibili>()` 等全部失败。
    providers.addAll([
      Get.put<MyPlaylist>(MyPlaylist()),
      Get.put<Bilibili>(Bilibili()),
      Get.put<Netease>(Netease()),
      Get.put<QQ>(QQ()),
      Get.put<Kugou>(Kugou()),
    ]);
    // B 站返回风控（412 / -352）时先换一组匿名 buvid，再由拦截器重试。
    DioController.onBilibiliRiskControl = () => Bilibili.ensureBuvid(force: true);
  }

  Bilibili get bilibili =>
      providers.firstWhere((i) => i is Bilibili) as Bilibili;

  int get indexOfFirstOnH {
    return supportShowPlaylistProvidersH.indexWhere((i) => i.isFirstOnH);
  }

  int get indexOfFirstOnV {
    return supportShowPlaylistProviders.indexWhere((i) => i.isFirstOnV);
  }

  MyPlaylist get myplaylist =>
      providers.firstWhere((i) => i.id == 'my') as MyPlaylist;

  BaseProvider getProviderByName(String name) {
    return providers.firstWhere((i) => i.name == name);
  }

  /// 与 [getProviderByName] 类似，但找不到时返回 null 而不是抛异常。
  BaseProvider? tryGetProviderByName(String name) {
    for (final provider in providers) {
      if (provider.name == name) return provider;
    }
    return null;
  }

  List<BaseProvider> getAllProviders() {
    return providers.where((i) => i.hidden != true).toList();
  }

  List<BaseProvider> getAllSearchProviders() {
    return providers.where((i) => i.searchable).toList();
  }

  String getProviderNameByItemId(String id) {
    if (id.length < 2) {
      throw Exception('Invalid id: $id');
    }
    final prefix = id.substring(0, 2);
    return providers.firstWhere((i) => i.id == prefix).name;
  }

  BaseProvider getProviderByItemId(String id) {
    return getProviderByName(getProviderNameByItemId(id));
  }

  // function queryStringify(options) {
  //   const query = JSON.parse(JSON.stringify(options));
  //   return new URLSearchParams(query).toString();
  // }
  String queryStringify(Map<String, dynamic> options) {
    // 移除值为 null 的键值对
    options.removeWhere((key, value) => value == null);
    debugPrint('options: $options');
    // 使用 Uri 来生成查询字符串
    // return Uri(queryParameters: options).query;
    return options.entries.map((e) => '${e.key}=${e.value}').join('&');
  }

  BaseProvider? tryGetProviderByCredentialKey(String key) {
    for (final provider in getLoginProviders()) {
      if (provider.credentialKey == key) return provider;
    }
    return null;
  }

  List<BaseProvider> getLoginProviders() {
    return providers.where((i) => i.hidden != true && i.supportLogin).toList();
  }

  void removeMyPlaylist(String id, String type) {
    return myplaylist.removeMyPlaylist(type, id);
  }

  PlayList? addMyPlaylist(String id, dynamic track) {
    return myplaylist.addTrackToMyPlaylist(id, track);
  }

  PlayList? insertTrackToMyPlaylist(
    String id,
    dynamic track,
    dynamic toTrack,
    String direction,
  ) {
    return myplaylist.insertTrackToMyPlaylist(id, track, toTrack, direction);
  }

  dynamic removeTrackFromMyPlaylist(String id, dynamic track) {
    return myplaylist.removeTrackFromMyPlaylist(id, track);
  }

  dynamic editMyPlaylist(String id, String title, String coverImgUrl) {
    return myplaylist.editMyPlaylist(id, title, coverImgUrl);
  }

  Future<dynamic> mergePlaylist(String source, String target) async {
    // final tarData = localStorage.getObject(target)['tracks'];
    // final srcData = localStorage.getObject(source)['tracks'];
    // for (var tarTrack in tarData) {
    //   if (!srcData.any((srcTrack) => srcTrack['id'] == tarTrack['id'])) {
    //     myplaylist.addTrackToMyPlaylist(source, tarTrack);
    //   }
    // }
    // return {
    //   'success': (Function fn) => fn(),
    // };
    // shared_preferences
    final SettingsController settingsController =
        Get.find<SettingsController>();
    final tarData = jsonDecode(
      (await settingsController.getString(target))!,
    )['tracks'];
    final srcData = jsonDecode(
      (await settingsController.getString(source))!,
    )['tracks'];
    for (var tarTrack in tarData) {
      if (!srcData.any((srcTrack) => srcTrack['id'] == tarTrack['id'])) {
        myplaylist.addTrackToMyPlaylist(source, tarTrack);
      }
    }
  }

  /// 引导播放：处理歌曲替换、选择 provider，并在网易云无权限时换源重试。
  void bootstrapTrack(Track track, {bool start = true}) {
    final requestedTrack = track;
    Track? sTrack;

    void successCallback(BootSuccessRes res, Track _) {
      // 换源只替换实际音频 URL；缓存和播放队列仍使用用户请求的原曲 ID。
      _playController.bootstrapTrackSuccess(
        res,
        sTrack ?? requestedTrack,
        start: start,
        sTrack: sTrack,
      );
    }

    final repTrack = _playController.songReplaceSettings.value.getReplacedTrack(
      track.id,
    );
    if (repTrack != null) {
      sTrack = track;
      track = repTrack;
    }

    // 优先根据 track.id 的前缀定位 provider，失败时再回退到 track.source。
    BaseProvider? targetProvider;
    try {
      targetProvider = tryGetProviderByName(getProviderNameByItemId(track.id));
    } catch (_) {
      targetProvider = null;
    }
    targetProvider ??= tryGetProviderByName(track.source ?? '');
    if (targetProvider == null) {
      _playController.bootstrapTrackFail(
        sTrack ?? track,
        start: start,
        error: Exception(
          'No provider found for track id: ${track.id}, source: ${track.source}',
        ),
      );
      return;
    }

    final originalTrack = track;
    targetProvider.bootStrapTrack(
      track,
      successCallback,
      (failedTrack, error) async {
        final replacement = await _findPlayableReplacement(
          originalTrack,
          targetProvider!,
          error,
        );
        if (replacement != null) {
          final resolvedSource = sTrack;
          replacement.provider.bootStrapTrack(
            replacement.track,
            (res, _) => _playController.bootstrapTrackSuccess(
              res,
              resolvedSource ?? requestedTrack,
              start: start,
              sTrack: resolvedSource,
            ),
            (fallbackTrack, fallbackError) => _playController.bootstrapTrackFail(
              resolvedSource ?? requestedTrack,
              start: start,
              error: fallbackError,
            ),
          );
          return;
        }
        _playController.bootstrapTrackFail(
          sTrack ?? failedTrack,
          start: start,
          error: error,
        );
      },
    );
  }

  bool _isNeteaseUnavailable(BaseProvider source, Object? error) {
    if (source.name != 'netease') return false;
    final text = error?.toString() ?? '';
    return text.contains('code: -110') ||
        text.contains('code=-110') ||
        text.contains('网易云音乐未返回播放地址');
  }

  String _normaliseForMatch(String? value) {
    return (value ?? '')
        .toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)|\[[^]]*\]|\{[^}]*\}'), '')
        .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]+'), '');
  }

  bool _sameSong(Track wanted, Track candidate) {
    final wantedTitle = _normaliseForMatch(wanted.title);
    final candidateTitle = _normaliseForMatch(candidate.title);
    if (wantedTitle.isEmpty || candidateTitle.isEmpty) return false;
    if (wantedTitle != candidateTitle &&
        !wantedTitle.contains(candidateTitle) &&
        !candidateTitle.contains(wantedTitle)) {
      return false;
    }
    final wantedArtists = _normaliseForMatch(wanted.artist)
        .split(RegExp(r'and|、|/|,'))
        .where((v) => v.isNotEmpty)
        .toList();
    final candidateArtist = _normaliseForMatch(candidate.artist);
    return (wantedArtists.isEmpty ||
        wantedArtists.any(
          (artist) => artist.length >= 2 && candidateArtist.contains(artist),
        ));
  }

  Future<({BaseProvider provider, Track track})?> _findPlayableReplacement(
    Track wanted,
    BaseProvider source,
    Object? error,
  ) async {
    if (!_isNeteaseUnavailable(source, error)) return null;
    final alternatives = getAllSearchProviders()
        .where((candidate) => candidate.name != source.name)
        .where((candidate) => candidate.name == 'kugou' || candidate.name == 'qq')
        .toList();
    final keywords = [wanted.title, wanted.artist]
        .whereType<String>()
        .where((value) => value.trim().isNotEmpty)
        .join(' ');
    if (keywords.isEmpty) return null;

    for (final candidate in alternatives) {
      try {
        final result = await candidate.searchSong(keywords, 1);
        final candidates = result?.result.where((item) => _sameSong(wanted, item));
        final match = candidates == null || candidates.isEmpty
            ? null
            : candidates.first;
        if (match == null) continue;
        return (provider: candidate, track: match);
      } catch (searchError) {
        debugPrint('换源搜索失败(${candidate.name}): $searchError');
      }
    }
    return null;
  }

  PlayController get _playController => Get.find<PlayController>();
}
