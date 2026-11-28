part of '../bodys.dart';

class Searchlistinfo extends StatefulWidget {
  Searchlistinfo();

  @override
  State<Searchlistinfo> createState() => _SearchlistinfoState();
}

class _SearchlistinfoState extends State<Searchlistinfo>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  XSearchController? controller;

  @override
  void initState() {
    super.initState();
    controller = Get.find<XSearchController>();

    // 使用保存的 tab 索引初始化 TabController
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: controller!.currentTabIndex.value,
    );
    // 监听 TabController 的变化
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        controller?.switchTab(_tabController.index);
      }
    });

    // 每次进入页面时刷新平台设置
    controller?.refreshFromSettings();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!controller!.showSearchArea.value) {
        controller!.focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: routerPop),
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Obx(
                () => !controller!.showSearchArea.value
                    ? TabBar(
                        controller: _tabController,
                        tabs: const [
                          Tab(text: '歌曲'),
                          Tab(text: '歌单'),
                          Tab(text: '播客'),
                        ],
                      )
                    : ValueListenableBuilder<String?>(
                        valueListenable: startupTipsService.searchHint,
                        builder: (context, tip, _) => Obx(
                          () => TextField(
                            focusNode: controller!.focusNode,
                            decoration: InputDecoration(
                              hintText: startupTipsService.searchHintText(
                                showTips:
                                    Get.find<SettingsController>().showSomeTips,
                                tip: tip,
                              ),
                              border: InputBorder.none,
                            ),
                            controller: controller!.searchTextController,
                            onSubmitted: (_) => controller!.onSubmitted(),
                            autofocus: true,
                          ),
                        ),
                      ),
              ),
            ),

            Obx(
              () => DropdownButton<BaseProvider>(
                value: controller!.selectedProvider,
                icon: const Icon(Icons.arrow_drop_down_rounded),
                onChanged: (BaseProvider? newValue) {
                  if (newValue != null) {
                    controller!.updateSelectedProvider(newValue);
                  }
                },
                items: controller!.searchProviders
                    .map<DropdownMenuItem<BaseProvider>>((provider) {
                      return DropdownMenuItem<BaseProvider>(
                        value: provider,
                        child: Text(provider.shortDisplayName),
                      );
                    })
                    .toList(),
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Obx(
            () => controller!.showSearchArea.value
                ? AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: controller!.showTabBar.value ? 48 : 0,
                    child: controller!.showTabBar.value
                        ? TabBar(
                            controller: _tabController,
                            tabs: const [
                              Tab(text: '歌曲'),
                              Tab(text: '歌单'),
                              Tab(text: '播客'),
                            ],
                          )
                        : const SizedBox.shrink(),
                  )
                : const SizedBox.shrink(),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildSongList(controller!),
                _buildPlaylistList(controller!),
                _buildDjList(controller!),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErr(String err) {
    return AbsorbPointer(
      child: SizedBox.expand(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '搜索失败,点击重试',
                style: TextStyle(fontSize: 16, color: Colors.grey[600]),
              ),
              const SizedBox(height: 8),
              Text(
                err,
                style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSongList(XSearchController controller) {
    return Obx(() {
      if (controller.loading.value) {
        return Center(child: globalLoadingAnime);
      }

      if (controller.resultErr != null) {
        return GestureDetector(
          onTap: () => controller.refreshSongSearch(),
          child: _buildErr(controller.resultErr!),
        );
      }

      return RefreshIndicator(
        onRefresh: () => controller.refreshSongSearch(),
        child: PageScrollToTop(scrollController: controller.songScrollController, enabled: controller.currentTabIndex.value == 0, superList: true, builder: (context, pageScrollController, pageListController) => SuperListView.builder(
          listController: pageListController,
          key: const PageStorageKey<String>('songList'),
          controller: pageScrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount:
              controller.tracks.length + (controller.loadingMore.value ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= controller.tracks.length) {
              return Padding(
                padding: const EdgeInsets.all(16.0),
                child: Center(child: globalLoadingAnime),
              );
            }

            final key = GlobalKey();
            final track = controller.tracks[index];

            return ListTile(
              title: Text(track.title ?? ''),
              subtitle: Text(
                '${track.artist} - ${track.album}${track.totalDurMsg != null ? ' | ${track.totalDurMsg}' : ''}',
              ),
              trailing: IconButton(
                key: key,
                icon: const Icon(Icons.more_vert),
                onPressed: () {
                  song_dialog(
                    context,
                    track,
                    position: Offset(
                      MediaQuery.of(context).size.width,
                      (key.currentContext!.findRenderObject() as RenderBox)
                          .localToGlobal(Offset.zero)
                          .dy,
                    ),
                  );
                },
              ),

              onTap: () {
                playsong(track, isByClick: true);
              },
            );
          },
        )),
      );
    });
  }

  Widget _buildPlaylistList(XSearchController controller) {
    return Obx(() {
      if (controller.playlistLoading.value) {
        return Center(child: globalLoadingAnime);
      }
      if (controller.playlistResultErr != null) {
        return GestureDetector(
          onTap: () => controller.refreshPlaylistSearch(),
          child: _buildErr(controller.playlistResultErr!),
        );
      }
      return RefreshIndicator(
        onRefresh: () => controller.refreshPlaylistSearch(),
        child: PageScrollToTop(scrollController: controller.playlistScrollController, enabled: controller.currentTabIndex.value == 1, superList: true, builder: (context, pageScrollController, pageListController) => SuperListView.builder(
          listController: pageListController,
          key: const PageStorageKey<String>('playlistList'),
          controller: pageScrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount:
              controller.playlists.length +
              (controller.playlistLoadingMore.value ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= controller.playlists.length) {
              return Padding(
                padding: const EdgeInsets.all(16.0),
                child: Center(child: globalLoadingAnime),
              );
            }

            final playlist = controller.playlists[index];

            return ListTile(
              leading: playlist.imgUrl != null && playlist.imgUrl!.isNotEmpty
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: ExtendedImage.network(
                        playlist.imgUrl!,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                        cache: true,
                        cacheWidth: coverDecodeWidth(56),
                        loadStateChanged: (state) {
                          if (state.extendedImageLoadState ==
                              LoadState.failed) {
                            return const Icon(Icons.image_not_supported);
                          }
                          if (state.extendedImageLoadState ==
                              LoadState.loading) {
                            return globalLoadingAnimeOfExtendedImage;
                          }
                          return null;
                        },
                      ),
                    )
                  : Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: Colors.grey[300],
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Icon(Icons.music_note),
                    ),
              title: Text(
                playlist.title ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: playlist.author != null && playlist.author!.isNotEmpty
                  ? Text(
                      playlist.author!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    )
                  : null,
              trailing: playlist.count != null || playlist.totalDurMsg != null
                  ? Text(
                      '${playlist.count != null ? '${playlist.count} 首歌曲' : ''}${playlist.count != null && playlist.totalDurMsg != null ? ' | ' : ''}${playlist.totalDurMsg != null ? '${playlist.totalDurMsg}' : ''}',
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    )
                  : null,

              onTap: () {
                if (playlist.id != null) {
                  controller.toListByIDOrSearch(playlist.id!);
                }
              },
            );
          },
        )),
      );
    });
  }

  Widget _buildDjList(XSearchController controller) {
    return Obx(() {
      if (controller.source.value != 'netease') {
        return Center(
          child: Text(
            '当前平台不支持搜索播客',
            style: TextStyle(fontSize: 16, color: Colors.grey[600]),
          ),
        );
      }
      if (controller.djLoading.value) {
        return Center(child: globalLoadingAnime);
      }
      if (controller.djResultErr != null) {
        return GestureDetector(
          onTap: () => controller.refreshDjSearch(),
          child: _buildErr(controller.djResultErr!),
        );
      }
      return RefreshIndicator(
        onRefresh: () => controller.refreshDjSearch(),
        child: PageScrollToTop(scrollController: controller.djScrollController, enabled: controller.currentTabIndex.value == 2, superList: true, builder: (context, pageScrollController, pageListController) => SuperListView.builder(
          listController: pageListController,
          key: const PageStorageKey<String>('djList'),
          controller: pageScrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount:
              controller.djs.length + (controller.djLoadingMore.value ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= controller.djs.length) {
              return Padding(
                padding: const EdgeInsets.all(16.0),
                child: Center(child: globalLoadingAnime),
              );
            }

            final dj = controller.djs[index];

            return ListTile(
              leading: dj.imgUrl != null && dj.imgUrl!.isNotEmpty
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: ExtendedImage.network(
                        dj.imgUrl!,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                        cache: true,
                        cacheWidth: coverDecodeWidth(56),
                        loadStateChanged: (state) {
                          if (state.extendedImageLoadState ==
                              LoadState.failed) {
                            return const Icon(Icons.image_not_supported);
                          }
                          if (state.extendedImageLoadState ==
                              LoadState.loading) {
                            return globalLoadingAnimeOfExtendedImage;
                          }
                          return null;
                        },
                      ),
                    )
                  : Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: Colors.grey[300],
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Icon(Icons.music_note),
                    ),
              title: Text(
                dj.title ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: dj.author != null && dj.author!.isNotEmpty
                  ? Text(
                      dj.author!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    )
                  : null,
              trailing: dj.count != null
                  ? Text(
                      '${dj.count} 首歌曲',
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    )
                  : null,

              onTap: () {
                if (dj.id != null) {
                  controller.toListByIDOrSearch(dj.id!);
                }
              },
            );
          },
        )),
      );
    });
  }
}
