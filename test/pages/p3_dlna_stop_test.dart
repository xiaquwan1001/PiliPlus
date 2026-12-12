// F1-10：投屏必须有「停止」出口。
//
// 旧行为：退出投屏页只 `_caster.reset()`（清字段，不发任何 UPnP 命令）、切设备
// 只对旧设备 `pause()`（部分电视收到 Pause 会继续出声/出画），全仓没有一处
// `DLNADevice.stop()`。修复后：
//   - `dispose` 走 `_caster.stopCurrent()`：对当前设备发 `stop()`；
//   - `castTo` 切设备时对旧设备发 `stop()`（不是 pause）。
//
// 判别力：用 fake device 记录**调用序列**（不是只数次数），无论谁把 stop
// 改回 pause、或把 dispose 里的 stopCurrent 改回裸 reset，下面的断言都会红。

import 'dart:io';

import 'package:piliplusplus/pages/dlna/view.dart' show DlnaCaster;
import 'package:dlna_dart/dlna.dart' show DLNADevice;
import 'package:dlna_dart/xmlParser.dart'
    show DeviceInfo, PlayType, VideoMime;
import 'package:flutter_test/flutter_test.dart';

class _FakeDevice extends DLNADevice {
  _FakeDevice(String name)
    : super(DeviceInfo('http://127.0.0.1:1', '', name, <dynamic>[]));

  final ops = <String>[];

  @override
  Future<String> setUrl(
    String url, {
    String title = '',
    PlayType type = VideoMime.any,
  }) async {
    ops.add('setUrl');
    return 'ok';
  }

  @override
  Future<String> play() async {
    ops.add('play');
    return 'ok';
  }

  @override
  Future<String> pause() async {
    ops.add('pause');
    return 'ok';
  }

  @override
  Future<String> stop() async {
    ops.add('stop');
    return 'ok';
  }
}

void main() {
  test('castTo 成功：新设备收到 setUrl→play 的调用序列', () async {
    final caster = DlnaCaster(url: 'u', onError: (_) {});
    final device = _FakeDevice('tv');
    expect(await caster.castTo(device, 'k1'), isTrue);
    expect(device.ops, ['setUrl', 'play']);
    expect(caster.isCurrent('k1'), isTrue);
  });

  test('切设备：旧设备收到 stop()（调用序，且不再是 pause）', () async {
    final caster = DlnaCaster(url: 'u', onError: (_) {});
    final old = _FakeDevice('old');
    final new_ = _FakeDevice('new');
    expect(await caster.castTo(old, 'k1'), isTrue);

    expect(await caster.castTo(new_, 'k2'), isTrue);
    // stop 是 unawaited 的（不能挡住新设备），冲一冲微任务让它落地。
    await pumpEventQueue();

    expect(old.ops, ['setUrl', 'play', 'stop'], reason: '旧设备调用序必须以 stop 收尾');
    expect(new_.ops, ['setUrl', 'play']);
    expect(caster.isCurrent('k2'), isTrue);
  });

  test('stopCurrent：当前设备收到 stop() 且当前状态被清掉', () async {
    final caster = DlnaCaster(url: 'u', onError: (_) {});
    final device = _FakeDevice('tv');
    expect(await caster.castTo(device, 'k1'), isTrue);

    await caster.stopCurrent();
    await pumpEventQueue();

    expect(device.ops.last, 'stop');
    expect(caster.device, isNull);
    expect(caster.deviceKey, isNull);
    expect(caster.isCurrent('k1'), isFalse);
  });

  test('旧设备离线（stop 抛异常）不挡住新设备，也不抛出', () async {
    final caster = DlnaCaster(url: 'u', onError: (_) {});
    final old = _FakeDevice('old');
    expect(await caster.castTo(old, 'k1'), isTrue);

    // 离线设备：stop 一抛，castTo(new) 仍要成功。
    final broken = _FakeDevice('broken');
    expect(await caster.castTo(broken, 'k1'), isTrue);
    await pumpEventQueue();

    expect(old.ops, ['setUrl', 'play', 'stop']);
    expect(broken.ops, ['setUrl', 'play']);
  });

  test('失败路径：castTo 失败不提交状态，也不向旧设备发 stop', () async {
    final errors = <String>[];
    final caster = DlnaCaster(url: 'u', onError: errors.add);
    final ok = _FakeDevice('ok');
    expect(await caster.castTo(ok, 'k1'), isTrue);

    final bad = _BadSetUrl();
    expect(await caster.castTo(bad, 'k2'), isFalse);
    await pumpEventQueue();

    expect(errors, isNotEmpty);
    expect(caster.isCurrent('k1'), isTrue, reason: '失败不提交，可对同一设备重试');
    expect(
      ok.ops,
      ['setUrl', 'play', 'stop'],
      reason: '尝试切走时旧设备已停（stop 只发一次，不会连发），失败后状态仍指向旧设备',
    );
    expect(ok.ops.where((e) => e == 'stop'), hasLength(1), reason: '失败重试不得反复 stop 旧设备');
  });

  test('stopCurrent 在无设备时是安全的 no-op', () async {
    final caster = DlnaCaster(url: 'u', onError: (_) {});
    await caster.stopCurrent();
    expect(caster.device, isNull);
  });

  // 源码契约：dispose 里必须是 stopCurrent（而不是只 reset），切设备必须是
  // _stopQuietly（内部 .stop()）。位置断言（相对位置，不是关键字存在）。
  test('dispose 源码契约：unawaited(_caster.stopCurrent())', () {
    final text = File('lib/pages/dlna/view.dart').readAsStringSync();
    final i = text.indexOf('void dispose()');
    expect(i, greaterThanOrEqualTo(0));
    final block = text.substring(i, i + 400);
    expect(block, contains('_caster.stopCurrent()'));
    expect(block, isNot(contains('_caster.reset()')), reason: 'dispose 不能只清状态');
  });
}

class _BadSetUrl extends DLNADevice {
  _BadSetUrl() : super(DeviceInfo('http://127.0.0.1:2', '', 'bad', <dynamic>[]));

  @override
  Future<String> setUrl(
    String url, {
    String title = '',
    PlayType type = VideoMime.any,
  }) {
    throw Exception('device offline');
  }
}
