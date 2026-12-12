import 'package:piliplusplus/utils/extension/iterable_ext.dart';
import 'package:piliplusplus/utils/parse_int.dart';

class SimpleVoteInfo {
  int? choiceCnt;
  int? defaultShare;
  String? desc;
  int? endTime;
  int? status;
  int? uid;
  int? voteId;
  late int joinNum;

  SimpleVoteInfo({
    this.choiceCnt,
    this.defaultShare,
    this.desc,
    this.endTime,
    this.status,
    this.uid,
    this.voteId,
    this.joinNum = 0,
  });

  SimpleVoteInfo.fromJson(Map<String, dynamic> json) {
    choiceCnt = safeToInt(json['choice_cnt']);
    defaultShare = safeToInt(json['default_share']);
    desc = json['desc'];
    endTime = safeToInt(json['end_time']);
    status = safeToInt(json['status']);
    uid = safeToInt(json['uid']);
    voteId = safeToInt(json['vote_id']);
    joinNum = safeToInt(json['join_num']) ?? 0;
  }
}

class VoteInfo extends SimpleVoteInfo {
  String? title;
  int? ctime;
  List<int>? myVotes;
  late List<Option> options;
  int? optionsCnt;
  int? voterLevel;
  String? face;
  String? name;
  // 0 文字, 1 图片
  int? type;
  int? votePublisher;
  int? duration;
  int? onlyFansLevel;

  VoteInfo({
    super.choiceCnt,
    super.defaultShare,
    super.desc,
    super.endTime,
    super.status,
    super.uid,
    super.voteId,
    super.joinNum = 0,
    this.title,
    this.ctime,
    this.myVotes,
    List<Option>? options,
    this.optionsCnt,
    this.voterLevel,
    this.face,
    this.name,
    this.type,
    this.votePublisher,
    this.duration,
    this.onlyFansLevel,
  }) : options = options ?? <Option>[];

  VoteInfo.fromJson(Map<String, dynamic> json) : super.fromJson(json) {
    title = json['title'];
    // 投票接口里作者 id 叫 `vote_publisher`，动态列表里叫 `uid`：两个都可能缺。
    // 不能直接赋值（旧写法会把 `super.fromJson` 算好的 uid 用动态值覆盖掉，
    // 类型漂移时又是隐式 downcast）。
    votePublisher = safeToInt(json['vote_publisher']);
    uid = safeToInt(json['uid']) ?? votePublisher;
    ctime = safeToInt(json['ctime']);
    myVotes = (json['my_votes'] as List?)?.fromCast(); // doVote
    options =
        (json['options'] as List?)?.map((v) => Option.fromJson(v)).toList() ??
        <Option>[];
    optionsCnt = safeToInt(json['options_cnt']);
    voterLevel = safeToInt(json['voter_level']);
    face = json['face'];
    name = json['name'];
    type = safeToInt(json['type']);
  }

  factory VoteInfo.fromSeparatedJson(Map<String, dynamic> json) {
    return VoteInfo.fromJson(json['vote_info'])
      ..myVotes = (json['my_votes'] as List?)?.fromCast(); // voteInfo
  }

  /// 出站请求体（`DynamicsHttp.createVote` / `updateVote` 的 `vote_info`）。
  ///
  /// 只发接口要的键：响应侧的 `uid / ctime / my_votes / options_cnt /
  /// voter_level / face / name / end_time / status` 不进请求体（本仓没有
  /// “从响应重建再发出去”的场景，多塞字段只是换服务端行为，无收益）。
  Map<String, dynamic> toJson() => {
    'title': title,
    'desc': desc,
    'type': type,
    'choice_cnt': choiceCnt,
    'duration': duration,
    'options': options.map((e) => e.toJson()).toList(),
    'only_fans_level': onlyFansLevel,
    'vote_publisher': votePublisher,
    if (voteId != null) 'vote_id': voteId,
  };
}

class Option {
  int? optIdx;
  String? optDesc;

  /// 票数。构造 UI 新建选项（`dynamics_create_vote/controller.dart:20`、
  /// `view.dart:144` 的 `Option(optDesc: '', imgUrl: '')`）不传它：`late int`
  /// 下这些选项一被读就抛 `LateInitializationError`（修前 `toJson()` 读 cnt，
  /// 发布 / 更新投票在发请求前就崩；本批把请求体恢复成不带 cnt 之后，余下
  /// 的读点是 `pages/dynamics/widgets/vote.dart:455` 的 `sum + opt.cnt`）。
  int cnt = 0;
  String? imgUrl;

  Option({
    this.optDesc,
    this.imgUrl,
  });

  Option.fromJson(Map<String, dynamic> json) {
    optIdx = safeToInt(json['opt_idx']);
    optDesc = json['opt_desc'];
    cnt = safeToInt(json['cnt']) ?? 0;
    imgUrl = json['img_url'];
  }

  /// 出站请求体（选项形状）：只发 `opt_desc` / `img_url`。
  Map<String, dynamic> toJson() => {
    'opt_desc': optDesc,
    'img_url': imgUrl,
  };
}
