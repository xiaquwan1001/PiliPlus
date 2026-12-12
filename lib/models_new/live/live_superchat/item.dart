import 'package:piliplusplus/models_new/live/live_medal_wall/uinfo_medal.dart';
import 'package:piliplusplus/models_new/live/live_superchat/user_info.dart';
import 'package:piliplusplus/utils/bili_utils.dart';
import 'package:piliplusplus/utils/global_data.dart';
import 'package:piliplusplus/utils/parse_int.dart';
import 'package:piliplusplus/utils/parse_string.dart';
import 'package:piliplusplus/utils/utils.dart';

class SuperChatItem {
  int id;
  int uid;
  int price;
  String? backgroundImage;
  String backgroundColor;
  String backgroundBottomColor;
  String backgroundPriceColor;
  String messageFontColor;
  int startSime;
  int endTime;
  String message;
  String token;
  int ts;
  UserInfo userInfo;
  late bool expired = false;
  late bool deleted = false;
  UinfoMedal? medalInfo;
  int roomid;

  SuperChatItem({
    required this.id,
    required this.uid,
    required this.price,
    this.backgroundImage,
    required this.backgroundColor,
    required this.backgroundBottomColor,
    required this.backgroundPriceColor,
    required this.messageFontColor,
    required this.startSime,
    required this.endTime,
    required this.message,
    required this.token,
    required this.ts,
    required this.userInfo,
    this.medalInfo,
    required this.roomid,
  });

  static SuperChatItem get random {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return SuperChatItem.fromJson(
      {
        "id": Utils.random.nextInt(2147483647),
        "uid": 0,
        "price": 66,
        "start_time": now,
        "end_time": now + 5,
        "message": Utils.generateRandomString(55),
        "user_info": {
          "face": "",
          'face_frame': BiliUtils.liveGuardPendant(Utils.random.nextInt(4)),
          "uname": "UNAME",
        },
        'token': '',
        'ts': now,
        'uinfo': {
          'medal': {
            "name": "Medal",
            "level": Utils.random.nextInt(40),
            "id": 123,
            "ruid": 456,
            "v2_medal_color_start": "#4C7DFF99",
            "v2_medal_color_text": "#FFFFFF",
          },
        },
      },
      Utils.random.nextInt(2147483647),
    );
  }

  /// `id` / `uid` / `start_time` / `end_time` / `ts` 缺失时不能炸（直播 SuperChat
  /// 推送里这些字段偶尔不全）：缺的 id 按 payload 内容派生，同一 payload 两次
  /// 解析得到同一个 id —— 随机兜底会让 `ValueKey(item.id)` 与「按 id 撤回」
  /// 对不上，同一笔 SuperChat 在列表里成为两条。
  factory SuperChatItem.fromJson(Map<String, dynamic> json, int roomid) =>
      SuperChatItem(
        id: safeToInt(json['id']) ?? _derivedId(json, roomid),
        uid: safeToInt(json['uid']) ?? 0,
        price: safeToInt(json['price']) ?? 0,
        backgroundImage: nonNullOrEmptyString(json['background_image']),
        backgroundColor: json['background_color'] ?? '#EDF5FF',
        backgroundBottomColor: json['background_bottom_color'] ?? '#2A60B2',
        backgroundPriceColor: json['background_price_color'] ?? '#7497CD',
        messageFontColor: json['message_font_color'] ?? '#FFFFFF',
        startSime: safeToInt(json['start_time']) ?? 0,
        endTime: safeToInt(json['end_time']) ?? 0,
        message: json['message'] is String ? json['message'] : '',
        token: json['token'] is String ? json['token'] : '',
        ts: safeToInt(json['ts']) ?? 0,
        userInfo: json['user_info'] is Map
            ? UserInfo.fromJson(Map<String, dynamic>.from(json['user_info']))
            : UserInfo(
                face: '',
                faceFrame: null,
                uname: '',
                nameColor: '#666666',
              ),
        medalInfo: GlobalData().showMedal
            ? UinfoMedal.lightMedal(json['uinfo']?['medal'])
            : null,
        roomid: roomid,
      );

  /// 服务端没给 `id` 时的稳定兜底：同一笔 SuperChat（同房间 + 同内容）必须
  /// 得到同一个值，不能每次解析都换一个随机数。
  static int _derivedId(Map<String, dynamic> json, int roomid) =>
      Object.hash(roomid, json['uid'], json['ts'], json['message']) &
      0x7fffffff;

  SuperChatItem copyWith({
    int? id,
    int? uid,
    int? price,
    String? backgroundColor,
    String? backgroundBottomColor,
    String? backgroundPriceColor,
    String? messageFontColor,
    int? startSime,
    int? endTime,
    String? message,
    String? token,
    int? ts,
    UserInfo? userInfo,
    bool? expired,
    UinfoMedal? medalInfo,
  }) {
    return SuperChatItem(
      id: id ?? this.id,
      uid: uid ?? this.uid,
      price: price ?? this.price,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      backgroundBottomColor:
          backgroundBottomColor ?? this.backgroundBottomColor,
      backgroundPriceColor: backgroundPriceColor ?? this.backgroundPriceColor,
      messageFontColor: messageFontColor ?? this.messageFontColor,
      startSime: startSime ?? this.startSime,
      endTime: endTime ?? this.endTime,
      message: message ?? this.message,
      token: token ?? this.token,
      ts: ts ?? this.ts,
      userInfo: userInfo ?? this.userInfo,
      medalInfo: medalInfo ?? this.medalInfo,
      roomid: roomid,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'uid': uid,
    'price': price,
    'background_image': backgroundImage,
    'background_color': backgroundColor,
    'background_bottom_color': backgroundBottomColor,
    'background_price_color': backgroundPriceColor,
    'message_font_color': messageFontColor,
    'start_time': startSime,
    'end_time': endTime,
    'message': message,
    'token': token,
    'ts': ts,
    'user_info': userInfo.toJson(),
    'medal': ?medalInfo?.toJson(),
    'roomid': roomid,
  };
}
