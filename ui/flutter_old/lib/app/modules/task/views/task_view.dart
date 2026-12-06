import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as path;

import '../../../../api/model/create_task.dart';
import '../../../../api/model/request.dart';
import '../../../../api/model/task.dart';
import '../../../../util/file_explorer.dart';
import '../../../../util/util.dart';
import '../../../routes/app_pages.dart';
import '../../../views/copy_button.dart';
import '../../redirect/views/redirect_view.dart';
import '../controllers/task_controller.dart';
import '../controllers/task_downloaded_controller.dart';
import '../controllers/task_downloading_controller.dart';
import 'task_downloaded_view.dart';
import 'task_downloading_view.dart';

bool isTorrentFile(String filePath) =>
    filePath.toLowerCase().endsWith('.torrent');

/// Open the create page pre-filled with a local torrent file, so the torrent
/// is downloaded by Gopeed itself instead of an external application.
Future<void> openTorrentInCreate(String filePath) async {
  await Get.rootDelegate.offAndToNamed(Routes.REDIRECT,
      arguments: RedirectArgs(Routes.CREATE,
          arguments: CreateTask(req: Request(url: filePath))));
}

class TaskView extends GetView<TaskController> {
  const TaskView({Key? key}) : super(key: key);

  String? _displayTaskUrl(Task? task) {
    final rawUrl = task?.meta.req.rawUrl;
    if (rawUrl != null && rawUrl.isNotEmpty) {
      return rawUrl;
    }
    return task?.meta.req.url;
  }

  @override
  Widget build(BuildContext context) {
    final selectTask = controller.selectTask;

    return DropTarget(
      onDragDone: (details) {
        // Only .torrent files are accepted here: any other file type would
        // end up as a meaningless "url" in the create form.
        for (final file in details.files) {
          if (isTorrentFile(file.path)) {
            openTorrentInCreate(file.path);
            break;
          }
        }
      },
      child: DefaultTabController(
        length: 2,
        child: Scaffold(
          key: controller.scaffoldKey,
          appBar: PreferredSize(
              preferredSize: const Size.fromHeight(56),
              child: AppBar(
                bottom: TabBar(
                  tabs: [
                    Tab(
                      icon: Obx(() => Badge(
                            isLabelVisible:
                                Get.find<TaskDownloadingController>()
                                    .tasks
                                    .isNotEmpty,
                            backgroundColor:
                                Theme.of(context).colorScheme.primary,
                            label: Text(
                                '${Get.find<TaskDownloadingController>().tasks.length}'),
                            child: const Icon(Icons.file_download),
                          )),
                    ),
                    Tab(
                      icon: Obx(() => Badge(
                            isLabelVisible: Get.find<TaskDownloadedController>()
                                .tasks
                                .isNotEmpty,
                            backgroundColor:
                                Theme.of(context).colorScheme.primary,
                            label: Text(
                                '${Get.find<TaskDownloadedController>().tasks.length}'),
                            child: const Icon(Icons.done),
                          )),
                    ),
                  ],
                  onTap: (index) {
                    if (controller.tabIndex.value != index) {
                      controller.tabIndex.value = index;
                      // Keep both lists polling so the badge counts stay live on
                      // the inactive tab too; start() only triggers an
                      // immediate refresh on the tab being switched to.
                      switch (index) {
                        case 0:
                          Get.find<TaskDownloadingController>().start();
                          break;
                        case 1:
                          Get.find<TaskDownloadedController>().start();
                          break;
                      }
                    }
                  },
                ),
              )),
          body: const TabBarView(
            children: [
              TaskDownloadingView(),
              TaskDownloadedView(),
            ],
          ),
          endDrawer: Drawer(
            // Add a ListView to the drawer. This ensures the user can scroll
            // through the options in the drawer if there isn't enough vertical
            // space to fit everything.
            child: Obx(() => ListView(
                  // Important: Remove any padding from the ListView.
                  padding: EdgeInsets.zero,
                  children: [
                    SizedBox(
                      height: MediaQuery.of(context).padding.top + 65,
                      child: DrawerHeader(
                          child: Text(
                        'taskDetail'.tr,
                        style: Theme.of(context).textTheme.titleLarge,
                      )),
                    ),
                    ListTile(
                        title: Text('taskName'.tr),
                        subtitle: buildTooltipSubtitle(selectTask.value?.name)),
                    ListTile(
                      title: Text('taskUrl'.tr),
                      subtitle: buildTooltipSubtitle(
                          _displayTaskUrl(selectTask.value)),
                      trailing: CopyButton(_displayTaskUrl(selectTask.value)),
                    ),
                    ListTile(
                      title: Text('downloadPath'.tr),
                      subtitle:
                          buildTooltipSubtitle(selectTask.value?.explorerUrl),
                      trailing: IconButton(
                        icon: const Icon(Icons.folder_open),
                        onPressed: () {
                          selectTask.value?.explorer();
                        },
                      ),
                    ),
                  ],
                )),
          ),
        ),
      ),
    );
  }

  Widget buildTooltipSubtitle(String? text) {
    final showText = text ?? "";
    return Tooltip(
      message: showText,
      child: Text(
        showText,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

extension TaskEnhance on Task {
  bool get isFolder {
    return meta.res?.name.isNotEmpty ?? false;
  }

  String get explorerUrl {
    return path.join(Util.safeDir(meta.opts.path), Util.safeDir(name));
  }

  Future<void> explorer() async {
    if (Util.isDesktop()) {
      await FileExplorer.openAndSelectFile(explorerUrl);
    } else {
      Get.rootDelegate.toNamed(Routes.TASK_FILES, parameters: {'id': id});
    }
  }

  Future<void> open() async {
    if (status != Status.done) {
      return;
    }

    if (isFolder) {
      await explorer();
    } else if (isTorrentFile(explorerUrl)) {
      // A downloaded .torrent opened from within Gopeed should be handled by
      // Gopeed itself regardless of the system file association.
      await openTorrentInCreate(explorerUrl);
    } else {
      await OpenFilex.open(explorerUrl);
    }
  }
}
