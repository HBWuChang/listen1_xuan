part of '../../play.dart';

final GlobalKey _buttonKey = GlobalKey();
final materialWaveSliderStateKeyH = GlobalKey<MaterialWaveSliderState>();
Widget playH() {
  return Center(
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Container(
          width: 50,
          height: 50,
          child: Center(
            // 上一首
            child: Obx(
              () => _button(
                Icons.skip_previous,
                _playController.nowPlayingTrackRx.value == null
                    ? null
                    : globalSkipToPrevious,
                h: true,
              ),
            ),
          ),
        ),
        Container(
          width: 50,
          height: 50,
          child: Center(
            // 上一首
            child: Obx(() {
              final hasTrack = _playController.nowPlayingTrackRx.value != null;
              return PlayPauseBtn(
                isPlaying: _playController.isplaying,
                size: 50,
                onPlayPressed: hasTrack ? globalPlay : null,
                onPausePressed: hasTrack ? globalPause : null,
              );
            }),
          ),
        ),
        Container(
          width: 50,
          height: 50,
          child: Center(
            // 上一首
            child: Obx(
              () => _button(
                Icons.skip_next,
                _playController.nowPlayingTrackRx.value == null
                    ? null
                    : globalSkipToNext,
                h: true,
              ),
            ),
          ),
        ),
        Obx(() {
          Track? mediaItem = _playController.nowPlayingTrackRx.value;
          if (mediaItem == null) {
            return Container(width: 50, height: 50);
          }
          return GestureDetector(
            onTap: () {
              // 点击封面打开歌词页面
              _openLyricPage();
            },
            child: Container(
              width: 50,
              height: 50,
              child: ExtendedImage.network(
                mediaItem.img_url ?? '',
                fit: BoxFit.cover,
                cache: true,
                cacheWidth: coverDecodeWidth(50),
                loadStateChanged: (state) {
                  if (state.extendedImageLoadState == LoadState.failed) {
                    return Icon(
                      Icons.music_note,
                      size: globalHorizon ? 50 : 168.w,
                    );
                  }
                  if (state.extendedImageLoadState == LoadState.loading) {
                    return globalLoadingAnimeOfExtendedImage;
                  }
                },
              ),
            ),
          );
        }),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                height: 20,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(
                      flex: 5,
                      child: Obx(() {
                        Track? mediaItem =
                            _playController.nowPlayingTrackRx.value;
                        return AnimatedSwitcher(
                          duration: Duration(milliseconds: 200),
                          transitionBuilder: horTitleTextTra,
                          layoutBuilder: horTitleLayout,
                          child: Text(
                            key: ValueKey(mediaItem?.id ?? 'no-song'),
                            mediaItem == null
                                ? '暂无播放'
                                : '${mediaItem.title ?? '未知歌曲'}  -  ${mediaItem.artist ?? '未知艺人'}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }),
                    ),
                    Container(
                      width: 120,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: StreamBuilder(
                            stream: _playController.bootStraping.stream,
                            builder: (context, snapshot) => AnimatedSwitcher(
                              duration: Duration(milliseconds: 200),
                              transitionBuilder: horTitleTextTra,
                          layoutBuilder: horTitleLayout,
                              child: playController.loading
                                  ? Obx(
                                      () => Text(
                                        key: ValueKey('loading-media-state'),
                                        (playController
                                                    .bootStraping[playController
                                                    .nowPlayingTrackRx
                                                    .value
                                                    ?.id] ??
                                                '加载中...')
                                            .toString(),
                                        style: TextStyle(fontSize: 20.0),
                                      ),
                                    )
                                  : KeyedSubtree(
                                      key: ValueKey('playing-media-state'),
                                      child: formatMediaStateByParts(),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Obx(() => _playController.nowPlayingTrackRx.value == null
                  ? const SizedBox.shrink()
                  : Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Obx(
                  () => _playController.loading
                      ? SizedBox(
                          height: 20,
                          child: Center(
                            child: SizedBox(
                              height: 3,
                              child: LinearProgressIndicator(
                                minHeight: 3,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  AdaptiveTheme.of(
                                    Get.context!,
                                  ).theme.colorScheme.primary,
                                ),
                                backgroundColor: AdaptiveTheme.of(
                                  Get.context!,
                                ).theme.colorScheme.onSurface.withOpacity(0.3),
                              ),
                            ),
                          ),
                        )
                      : Obx(() {
                          final mediaState = _playController.mediaState.value;
                          final durationMs =
                              mediaState.duration.inMilliseconds.toDouble();
                          if (_playController.nowPlayingTrackRx.value == null ||
                              durationMs <= 0) {
                            return const SizedBox(height: 20);
                          }
                          final maxMs = durationMs > 0 ? durationMs : 1.0;
                          final value = mediaState.position.inMilliseconds
                              .toDouble()
                              .clamp(0.0, maxMs)
                              .toDouble();
                          return MaterialWaveSlider(
                            key: materialWaveSliderStateKeyH,
                            height: 20,
                            paused:
                                !mediaState.playing ||
                                Get.find<ThemeController>().disSomeEffect,
                            value: value,
                            max: maxMs,
                            onChanged: (value) {
                              globalSeek(Duration(milliseconds: value.toInt()));
                            },
                          );
                        }),
                ),
              )),
            ],
          ),
        ),
        IconButton(
          key: _buttonKey,
          tooltip: '歌曲弹窗',
          icon: Icon(Icons.list),
          onPressed: () async {
            final track = await getnowplayingsong();

            var ret = await song_dialog(
              Get.context!,
              track['track'],
              position:
                  (_buttonKey.currentContext!.findRenderObject() as RenderBox)
                      .localToGlobal(Offset.zero),
            );
          },
        ),
        Obx(
          () => badges.Badge(
            position: badges.BadgePosition.topEnd(top: -4, end: -4),
            ignorePointer: true,
            showBadge: _playController.current_playing.isNotEmpty,
            badgeContent: Text(
              '${_playController.current_playing.length}',
              style: TextStyle(
                color: AdaptiveTheme.of(
                  Get.context!,
                ).theme.colorScheme.onPrimaryContainer,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
            badgeStyle: badges.BadgeStyle(
              shape: badges.BadgeShape.square,
              borderRadius: BorderRadius.circular(8),
              badgeColor: AdaptiveTheme.of(
                Get.context!,
              ).theme.colorScheme.primaryContainer,
              padding: EdgeInsets.symmetric(horizontal: 3, vertical: 1),
            ),
            child: IconButton(
              tooltip: '正在播放列表',
              icon: Icon(Icons.playlist_play_rounded),
              onPressed: _openNowPlayListPage,
            ),
          ),
        ),
        Obx(() {
          return IconButton(
            tooltip: switch (playmode.value) {
              0 => '循环播放',
              1 => '随机播放',
              2 => '单曲循环',
              _ => '未知模式',
            },
            icon: switch (playmode.value) {
              0 => Icon(Icons.repeat),
              1 => Icon(Icons.shuffle),
              2 => Icon(Icons.repeat_one),
              _ => Icon(Icons.error), // 默认情况
            },
            onPressed: () {
              globalChangePlayMode();
            },
          );
        }),
        Stack(
          children: [
            // 强行移动的图标
            Positioned(
              top: 18,
              left: 0,
              child: Icon(
                Icons.volume_up,
                size: 24, // 图标大小
              ),
            ),
            Listener(
              onPointerSignal: onVolumePointerSignal,
              child: Stack(
                children: [
                  Obx(
                    () => Slider(
                      min: 0,
                      max: 100,
                      value: _playController.currentVolume,
                      onChanged: (value) {
                        _playController.currentVolume = value;
                      },
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 20, // 死区
                    child: GestureDetector(
                      behavior: .opaque,
                      onPanDown: (details) => {},
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: 20, // 死区
                    child: GestureDetector(
                      behavior: .opaque,
                      onPanDown: (details) => {},
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

void Function(PointerSignalEvent)? onVolumePointerSignal(
  PointerSignalEvent pointerSignal,
) {
  if (pointerSignal is PointerScrollEvent) {
    // 获取滚轮的滚动方向
    final scrollDelta = pointerSignal.scrollDelta.dy;
    final stepSize = 1; // 每次滚动的音量步长

    double newVolume = _playController.currentVolume;
    if (scrollDelta > 0) {
      // 向下滚动，减小音量
      newVolume = (newVolume - stepSize);
    } else if (scrollDelta < 0) {
      // 向上滚动，增大音量
      newVolume = (newVolume + stepSize);
    }
    newVolume = newVolume.clamp(0.0, 100.0); // 确保音量在 0.0 到 100.0 之间
    _playController.currentVolume = newVolume; // 更新音量
  }
  if (!globalHorizon) {
    continueshowVolumeSlider();
  }
  return null;
}
