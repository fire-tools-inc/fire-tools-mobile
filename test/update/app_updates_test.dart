import 'package:fire_tools_mobile/src/update/app_updates.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.mbconsulting.firetools/updates');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('reads what Android reports', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'automatic': false,
        'notifications': true,
        'phase': 'ready',
        'version': '0.1.7',
        'size': 1000001,
        'done': 0,
        'checkedAt': 1000,
        'problem': 'network',
        'detail': null,
      },
    );
    final status = (await PlatformAppUpdates().status())!;
    expect(status.automatic, isFalse);
    expect(status.phase, UpdatePhase.ready);
    expect(status.version, '0.1.7');
    expect(status.megabytes, 2);
    expect(status.checkedAt, DateTime.fromMillisecondsSinceEpoch(1000));
    expect(status.problem, UpdateProblem.network);
  });

  test('a build without updates, or without the Android side, has no status', () async {
    expect(await PlatformAppUpdates().status(), isNull);
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await PlatformAppUpdates().status(), isNull);
  });
}
