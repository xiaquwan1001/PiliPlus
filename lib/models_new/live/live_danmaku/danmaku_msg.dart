import 'package:piliplusplus/models/model_owner.dart';
import 'package:piliplusplus/models_new/live/live_danmaku/live_emote.dart';
import 'package:piliplusplus/models_new/live/live_medal_wall/uinfo_medal.dart';
import 'package:piliplusplus/pages/danmaku/danmaku_model.dart';
import 'package:piliplusplus/utils/global_data.dart';

class DanmakuMsg {
  final String name;
  final String text;
  final Map<String, BaseEmote>? emots;
  final BaseEmote? uemote;
  final Owner? reply;
  final LiveDanmaku extra;
  final UinfoMedal? medalInfo;

  const DanmakuMsg({
    required this.name,
    required this.text,
    this.emots,
    this.uemote,
    this.reply,
    required this.extra,
    this.medalInfo,
  });

  factory DanmakuMsg.fromPrefetch(Map<String, dynamic> obj) {
    final user = obj['user'];
    BaseEmote? uemote;
    if ((obj['emoticon']?['emoticon_unique'] as String?)?.isNotEmpty == true) {
      uemote = BaseEmote.fromJson(obj['emoticon']);
    }
    final checkInfo = obj['check_info'];
    Owner? reply;
    if (obj['reply'] case final Map map) {
      final replyMid = map['reply_mid'];
      if (replyMid != null && replyMid != 0) {
        reply = Owner(
          mid: replyMid,
          name: map['reply_uname'],
        );
      }
    }
    return DanmakuMsg(
      name: user['base']['name'],
      text: obj['text'],
      emots: (obj['emots'] as Map<String, dynamic>?)?.map(
        (k, v) => MapEntry(k, BaseEmote.fromJson(v)),
      ),
      uemote: uemote,
      reply: reply,
      extra: LiveDanmaku(
        id: obj['id_str'],
        mid: user['uid'],
        dmType: obj['dm_type'],
        ts: checkInfo['ts'],
        ct: checkInfo['ct'],
      ),
      medalInfo: GlobalData().showMedal
          ? UinfoMedal.lightMedal(user['medal'])
          : null,
    );
  }

  /// `emots` 的 value 必须显式 `toJson()` 成 Map：`BaseEmote` 本身有 `toJson`，
  /// 所以 `jsonEncode(msg.toJson())` 在旧写法（直接塞对象）下也**不会**抛 ——
  /// dart:convert 的默认 `toEncodable` 会隐式回落调 `o.toJson()`。不能靠这个
  /// 隐式回转：结果 Map 里躺着的是活对象，`Isolate.run` 传它、或任何不经
  /// `toEncodable` 的严格编码器都会拿到不可发送对象。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'text': text,
    'emots': ?emots?.map((k, v) => MapEntry(k, v.toJson())),
    'uemote': ?uemote?.toJson(),
    'reply': ?reply?.toJson(),
    'extra': extra.toJson(),
    'medal': ?medalInfo?.toJson(),
  };
}
