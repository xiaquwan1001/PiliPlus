// B3-16（url 侧）：字幕语言的标题不能把 null 渲染成字符串 "null"。
//
// `LanguageItem.fromJson` 旧写法 `'${json['title']}${isAi ? '（AI）' : ''}'`：
// 接口不给 `title` 时列表里直接显示 "null" / "null（AI）"。

import 'package:piliplusplus/models/video/play/url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('缺 title：留 null，不拼成 "null"', () {
    final item = LanguageItem.fromJson({'lang': 'zh-CN'});

    expect(item.title, isNull, reason: '旧写法这里是 "null"');
    expect(item.lang, 'zh-CN');
    expect(item.isAi, isFalse);
  });

  test('缺 title + AI（production_type == 2）：留 null，不拼成 "null（AI）"', () {
    final item = LanguageItem.fromJson({'lang': 'ai-zh', 'production_type': 2});

    expect(item.title, isNull);
    expect(item.isAi, isTrue);
  });

  test('不缺 title：AI 标记照旧追加', () {
    final ai = LanguageItem.fromJson({
      'lang': 'ai-zh',
      'title': '中文',
      'production_type': 2,
    });
    final normal = LanguageItem.fromJson({'lang': 'zh-CN', 'title': '中文'});

    expect(ai.title, '中文（AI）');
    expect(ai.isAi, isTrue);
    expect(normal.title, '中文');
    expect(normal.isAi, isFalse);
  });

  test('subtitle_lang 透传（标题为空也不影响其它字段）', () {
    final item = LanguageItem.fromJson({'subtitle_lang': 'zh'});

    expect(item.subtitleLang, 'zh');
    expect(item.lang, isNull);
    expect(item.title, isNull);
  });
}
