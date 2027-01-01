import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../api/api.dart' as api;
import '../../api/model/task.dart';

/// The state displayed by the macOS Dock icon.
class DockProgressSnapshot {
  final int taskCount;
  final double? progress;

  const DockProgressSnapshot({
    required this.taskCount,
    required this.progress,
  });

  static const empty = DockProgressSnapshot(taskCount: 0, progress: null);
}

/// Computes byte-weighted progress from the currently running tasks.
///
/// Tasks whose total size is not known yet still contribute to the badge count,
/// but are excluded from the progress calculation. If none of the running tasks
/// has a known size, [DockProgressSnapshot.progress] is null and macOS shows an
/// indeterminate progress indicator.
DockProgressSnapshot aggregateDockProgress(List<Task> tasks) {
  final running = tasks.where((task) => task.status == Status.running);
  if (running.isEmpty) return DockProgressSnapshot.empty;

  var knownTotal = 0;
  var knownDownloaded = 0;
  for (final task in running) {
    final total = task.meta.res?.size ?? 0;
    if (total <= 0) continue;

    final downloaded = task.progress.downloaded;
    knownTotal += total;
    knownDownloaded += downloaded < 0
        ? 0
        : downloaded > total
            ? total
            : downloaded;
  }

  return DockProgressSnapshot(
    taskCount: running.length,
    progress: knownTotal == 0
        ? null
        : (knownDownloaded / knownTotal).clamp(0.0, 1.0).toDouble(),
  );
}

class DockProgressBridge {
  static const _channel = MethodChannel('gopeed.com/dock_progress');

  static Future<void> update(DockProgressSnapshot snapshot) async {
    await _channel.invokeMethod<void>('update', {
      'taskCount': snapshot.taskCount,
      'progress': snapshot.progress,
    });
  }

  static Future<void> showCompletion() async {
    await _channel.invokeMethod<void>('showCompletion');
  }
}

/// Keeps the Dock badge and progress ring in sync, independently of the task UI.
class DockProgressService extends GetxService {
  DockProgressService({
    Future<List<Task>> Function()? fetchTasks,
    Future<void> Function(DockProgressSnapshot snapshot)? write,
    Future<void> Function()? showCompletion,
    this.refreshInterval = const Duration(seconds: 1),
  })  : _fetchTasks =
            fetchTasks ?? (() => api.getTasks([Status.running, Status.done])),
        _write = write ?? DockProgressBridge.update,
        _showCompletion = showCompletion ?? DockProgressBridge.showCompletion;

  final Future<List<Task>> Function() _fetchTasks;
  final Future<void> Function(DockProgressSnapshot snapshot) _write;
  final Future<void> Function() _showCompletion;
  final Duration refreshInterval;

  Timer? _timer;
  Set<String>? _knownCompletedTaskIds;
  bool _refreshing = false;
  bool _stopped = false;

  @override
  void onInit() {
    super.onInit();
    unawaited(refresh());
    _timer = Timer.periodic(refreshInterval, (_) {
      unawaited(refresh());
    });
  }

  Future<void> refresh() async {
    if (_stopped || _refreshing) return;
    _refreshing = true;
    try {
      final tasks = await _fetchTasks();
      if (_stopped) return;

      final completedTaskIds = tasks
          .where((task) => task.status == Status.done)
          .map((task) => task.id)
          .toSet();
      final previousCompletedTaskIds = _knownCompletedTaskIds;
      _knownCompletedTaskIds = completedTaskIds;
      if (previousCompletedTaskIds != null &&
          completedTaskIds.difference(previousCompletedTaskIds).isNotEmpty) {
        try {
          await _showCompletion();
        } catch (_) {
          // A progress-only native side should still receive regular updates.
        }
      }

      await _write(aggregateDockProgress(tasks));
    } catch (_) {
      // Keep the last known Dock state if the local API is temporarily busy.
    } finally {
      _refreshing = false;
    }
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    try {
      await _write(DockProgressSnapshot.empty);
    } catch (_) {
      // The native side may already be tearing down.
    }
  }

  @override
  void onClose() {
    unawaited(stop());
    super.onClose();
  }
}
