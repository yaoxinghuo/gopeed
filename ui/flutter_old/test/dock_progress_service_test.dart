import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gopeed/api/model/meta.dart';
import 'package:gopeed/api/model/options.dart';
import 'package:gopeed/api/model/request.dart';
import 'package:gopeed/api/model/resource.dart';
import 'package:gopeed/api/model/task.dart';
import 'package:gopeed/app/services/dock_progress_service.dart';

Task _task({
  String id = 'task',
  Status status = Status.running,
  int downloaded = 0,
  int? totalSize,
}) {
  return Task(
    id: id,
    name: 'task',
    meta: Meta(
      req: Request(url: 'https://example.com/file'),
      opts: Options(),
    )..res = totalSize == null ? null : Resource(size: totalSize, files: []),
    status: status,
    uploading: false,
    progress: Progress(
      used: 0,
      speed: 0,
      downloaded: downloaded,
      uploadSpeed: 0,
      uploaded: 0,
    ),
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('aggregateDockProgress', () {
    test('returns empty state when no tasks are running', () {
      final snapshot = aggregateDockProgress([
        _task(status: Status.done, downloaded: 100, totalSize: 100),
        _task(status: Status.pause, downloaded: 50, totalSize: 100),
      ]);

      expect(snapshot.taskCount, 0);
      expect(snapshot.progress, isNull);
    });

    test('counts running tasks and weights progress by bytes', () {
      final snapshot = aggregateDockProgress([
        _task(downloaded: 50, totalSize: 100),
        _task(downloaded: 100, totalSize: 1000),
        _task(status: Status.done, downloaded: 1000, totalSize: 1000),
      ]);

      expect(snapshot.taskCount, 2);
      expect(snapshot.progress, closeTo(150 / 1100, 0.000001));
    });

    test('counts unknown-size tasks without adding them to the denominator',
        () {
      final snapshot = aggregateDockProgress([
        _task(downloaded: 25, totalSize: 100),
        _task(downloaded: 500),
      ]);

      expect(snapshot.taskCount, 2);
      expect(snapshot.progress, 0.25);
    });

    test('uses indeterminate progress when all running sizes are unknown', () {
      final snapshot = aggregateDockProgress([
        _task(downloaded: 500),
        _task(totalSize: 0),
      ]);

      expect(snapshot.taskCount, 2);
      expect(snapshot.progress, isNull);
    });

    test('clamps progress to the valid range', () {
      final snapshot = aggregateDockProgress([
        _task(downloaded: 200, totalSize: 100),
      ]);

      expect(snapshot.progress, 1.0);
    });
  });

  testWidgets('DockProgressBridge sends count and progress to macOS',
      (tester) async {
    const channel = MethodChannel('gopeed.com/dock_progress');
    MethodCall? lastCall;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        lastCall = call;
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await DockProgressBridge.update(const DockProgressSnapshot(
      taskCount: 2,
      progress: 0.5,
    ));

    expect(lastCall?.method, 'update');
    expect(lastCall?.arguments, {'taskCount': 2, 'progress': 0.5});

    await DockProgressBridge.update(DockProgressSnapshot.empty);

    expect(lastCall?.arguments, {'taskCount': 0, 'progress': null});

    await DockProgressBridge.showCompletion();

    expect(lastCall?.method, 'showCompletion');
    expect(lastCall?.arguments, isNull);
  });

  testWidgets('service polls independently and clears the Dock on stop',
      (tester) async {
    var tasks = [_task(downloaded: 50, totalSize: 100)];
    final snapshots = <DockProgressSnapshot>[];
    final service = DockProgressService(
      fetchTasks: () async => tasks,
      write: (snapshot) async => snapshots.add(snapshot),
    );
    addTearDown(service.stop);

    service.onInit();
    await tester.pump();

    expect(snapshots.single.taskCount, 1);
    expect(snapshots.single.progress, 0.5);

    tasks = [];
    await tester.pump(const Duration(seconds: 1));

    expect(snapshots.last.taskCount, 0);
    expect(snapshots.last.progress, isNull);

    await service.stop();
    expect(snapshots.last, same(DockProgressSnapshot.empty));

    final countAfterStop = snapshots.length;
    await tester.pump(const Duration(seconds: 2));
    expect(snapshots.length, countAfterStop);
  });

  testWidgets('service ignores downloads completed before startup',
      (tester) async {
    var completionCount = 0;
    final service = DockProgressService(
      fetchTasks: () async => [
        _task(id: 'old', status: Status.done, downloaded: 100, totalSize: 100),
      ],
      write: (_) async {},
      showCompletion: () async => completionCount++,
    );
    addTearDown(service.stop);

    service.onInit();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(completionCount, 0);
    await service.stop();
  });

  testWidgets('service reports a newly completed download once',
      (tester) async {
    var tasks = [_task(id: 'active', downloaded: 50, totalSize: 100)];
    var completionCount = 0;
    final snapshots = <DockProgressSnapshot>[];
    final service = DockProgressService(
      fetchTasks: () async => tasks,
      write: (snapshot) async => snapshots.add(snapshot),
      showCompletion: () async => completionCount++,
    );
    addTearDown(service.stop);

    service.onInit();
    await tester.pump();
    expect(completionCount, 0);

    tasks = [
      _task(id: 'active', status: Status.done, downloaded: 100, totalSize: 100),
    ];
    await tester.pump(const Duration(seconds: 1));
    expect(completionCount, 1);
    expect(snapshots.last.taskCount, 0);

    await tester.pump(const Duration(seconds: 1));
    expect(completionCount, 1);

    tasks = [
      ...tasks,
      _task(id: 'next', status: Status.done, downloaded: 100, totalSize: 100),
    ];
    await tester.pump(const Duration(seconds: 1));
    expect(completionCount, 2);

    await service.stop();
  });

  testWidgets('service keeps the last Dock state when a refresh fails',
      (tester) async {
    var fail = false;
    final snapshots = <DockProgressSnapshot>[];
    final service = DockProgressService(
      fetchTasks: () async {
        if (fail) throw Exception('API unavailable');
        return [_task(downloaded: 50, totalSize: 100)];
      },
      write: (snapshot) async => snapshots.add(snapshot),
    );
    addTearDown(service.stop);

    service.onInit();
    await tester.pump();
    expect(snapshots.single.progress, 0.5);

    fail = true;
    await tester.pump(const Duration(seconds: 1));

    expect(snapshots.length, 1);
    expect(snapshots.single.progress, 0.5);

    await service.stop();
  });
}
