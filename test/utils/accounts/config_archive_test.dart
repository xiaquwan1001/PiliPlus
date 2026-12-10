import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/utils/config_archive.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

/// 构造一个只含 [entries]（名字 -> 内容）的 zip
Uint8List _buildZip(
  Map<String, String> entries, {
  CompressionType compression = CompressionType.deflate,
}) {
  final archive = Archive();
  entries.forEach((name, content) {
    archive.add(
      ArchiveFile.string(name, content)..compression = compression,
    );
  });
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

/// 把 zip 里第一个条目的数据改一个字节：stored（无压缩）条目改完仍能正常解出，
/// 只是内容与头部记录的 CRC32 不再匹配。
Uint8List _corruptFirstEntryPayload(Uint8List zip) {
  final data = Uint8List.fromList(zip);
  expect(data[0], 0x50); // 'P'
  expect(data[1], 0x4b); // 'K'
  final nameLength = data[26] | (data[27] << 8);
  final extraLength = data[28] | (data[29] << 8);
  final payloadStart = 30 + nameLength + extraLength;
  expect(payloadStart, lessThan(data.length));
  data[payloadStart] ^= 0xff;
  return data;
}

void main() {
  group('decodeVerified', () {
    test('正常归档可以通过校验并读出内容', () {
      final archive = ConfigArchive.decodeVerified(
        _buildZip({'setting.json': '{"a":1}'}),
      );

      expect(utf8.decode(archive.find('setting.json')!.content), '{"a":1}');
    });

    test('内容被篡改（CRC32 不匹配）的归档必须被拒绝', () {
      final broken = _corruptFirstEntryPayload(
        _buildZip({'setting.json': 'x' * 256}, compression: CompressionType.none),
      );

      // 数据仍可解出（stored），只有 CRC32 能发现被改过
      expect(
        () => ConfigArchive.decodeVerified(broken),
        throwsA(isA<ArchiveChecksumException>()),
      );
    });

    test('空字节不是合法归档，必须抛异常', () {
      expect(() => ConfigArchive.decodeVerified(Uint8List(0)), throwsA(anything));
    });
  });

  group('containsCredentials', () {
    test('导出数据含 accessKey 时判定为含凭据', () {
      expect(
        ConfigArchive.containsCredentials({
          '123': {
            'cookies': {'DedeUserID': '123', 'buvid3': 'b'},
            'accessKey': 'token',
            'refresh': null,
          },
        }),
        isTrue,
      );
    });

    test('导出数据含 SESSDATA / bili_jct 时判定为含凭据', () {
      expect(
        ConfigArchive.containsCredentials({
          '123': {
            'cookies': {'DedeUserID': '123', 'SESSDATA': 'sess'},
          },
        }),
        isTrue,
      );
      expect(
        ConfigArchive.containsCredentials({
          '123': {
            'cookies': {'bili_jct': 'jct'},
          },
        }),
        isTrue,
      );
    });

    test('只有匿名标识时判定为不含凭据', () {
      expect(
        ConfigArchive.containsCredentials({
          '123': {
            'cookies': {'DedeUserID': '123', 'buvid3': 'b'},
            'accessKey': null,
            'refresh': '',
          },
        }),
        isFalse,
      );
      expect(ConfigArchive.containsCredentials(<String, dynamic>{}), isFalse);
      expect(ConfigArchive.containsCredentials(null), isFalse);
      expect(ConfigArchive.containsCredentials('not a map'), isFalse);
    });
  });
}
