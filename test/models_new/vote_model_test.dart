// B3-10：`VoteInfo` 的解析（响应形状）+ 出站请求体（`toJson`）形状。
//
// 解析侧修的是：`uid = json['vote_publisher']` 把 `super.fromJson` 已经按
// `safeToInt` 算好的 `uid` 用动态值覆盖掉（缺 `vote_publisher` 时 uid 变 null，
// 类型漂移时是隐式 downcast）。
//
// 序列化侧必须认清：`VoteInfo.toJson()` / `Option.toJson()` 全仓**唯一**的消费者
// 是出站请求体（`DynamicsHttp.createVote` `http/dynamics.dart:614`、
// `updateVote` `:627` 的 `data: {'vote_info': voteInfo.toJson()}`），没有缓存 /
// 落盘消费者。所以它**只能**是接口要的键：多塞 `uid` / `ctime` / `my_votes` /
// `options_cnt` / `voter_level` / `face` / `name` / `end_time` / `status` 就是
// 直接改变真实 API 请求体（本 lane 不联网，无法验证服务端接受）。
//
// P0：`Option.cnt` 由 `late int` 改成 `int cnt = 0`。UI 新建选项
// （`dynamics_create_vote/controller.dart:20`、`view.dart:144` 的
// `Option(optDesc: '', imgUrl: '')`）不传 cnt，`late` 会在 `toJson()` 时抛
// `LateInitializationError` ⇒ 发布 / 更新投票在发请求前就崩。

import 'package:piliplusplus/models/dynamics/vote_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VoteInfo.fromJson', () {
    test('只有 vote_publisher（投票接口形状）：uid 回落成发起人', () {
      final info = VoteInfo.fromJson(<String, dynamic>{
        'vote_publisher': '123',
        'title': 't',
      });

      expect(info.votePublisher, 123);
      expect(info.uid, 123, reason: '旧写法这里直接是动态值（字符串），不是 int');
    });

    test('uid 与 vote_publisher 都在：uid 取接口的 uid，不被发起人覆盖', () {
      final info = VoteInfo.fromJson(<String, dynamic>{
        'uid': 7,
        'vote_publisher': 123,
      });

      expect(info.uid, 7);
      expect(info.votePublisher, 123);
    });

    test('类型漂移不抛：数字字符串 / 浮点都能解析', () {
      final info = VoteInfo.fromJson(<String, dynamic>{
        'choice_cnt': '2',
        'options_cnt': 3.0,
        'voter_level': '6',
        'end_time': '1700000000',
        'status': 1,
      });

      expect(info.choiceCnt, 2);
      expect(info.optionsCnt, 3);
      expect(info.voterLevel, 6);
      expect(info.endTime, 1700000000);
      expect(info.status, 1);
    });
  });

  group('出站请求体形状（唯一消费者是 createVote/updateVote）', () {
    test('VoteInfo.toJson 只发接口要的 9 个键，不夹带响应侧字段', () {
      final info = VoteInfo(
        title: '投票',
        desc: '说明',
        type: 0,
        choiceCnt: 2,
        duration: 604800,
        votePublisher: 123,
        voteId: 456,
        uid: 7,
        ctime: 1700000000,
        myVotes: [1],
        optionsCnt: 2,
        voterLevel: 6,
        face: 'f',
        name: 'n',
        endTime: 1700000600,
        status: 1,
        onlyFansLevel: 0,
        options: [Option(optDesc: 'A', imgUrl: 'i0')],
      );

      expect(info.toJson(), {
        'title': '投票',
        'desc': '说明',
        'type': 0,
        'choice_cnt': 2,
        'duration': 604800,
        'options': [
          {'opt_desc': 'A', 'img_url': 'i0'},
        ],
        'only_fans_level': 0,
        'vote_publisher': 123,
        'vote_id': 456,
      });
    });

    test('未发布（voteId == null）时不带 vote_id 键', () {
      final info = VoteInfo(title: 't');

      expect(info.toJson().containsKey('vote_id'), isFalse);
    });

    test('Option.toJson 只发 opt_desc / img_url（请求形状）', () {
      final option = Option.fromJson({
        'opt_idx': 3,
        'opt_desc': 'C',
        'cnt': 9,
        'img_url': 'i3',
      });

      expect(option.toJson(), {'opt_desc': 'C', 'img_url': 'i3'});
    });
  });

  group('P0：UI 新建选项（不经 fromJson）不得抛', () {
    test('Option(optDesc:) 的 cnt 默认 0，toJson 不抛 LateInitializationError', () {
      final option = Option(optDesc: '', imgUrl: '');

      expect(option.cnt, 0, reason: 'UI 不传 cnt，late int 会在这里抛');
      expect(() => option.toJson(), returnsNormally);
      expect(option.toJson(), {'opt_desc': '', 'img_url': ''});
    });

    test('发布投票的完整请求体：两个空选项也能序列化', () {
      final info = VoteInfo(
        title: '新投票',
        options: [
          Option(optDesc: '', imgUrl: ''),
          Option(optDesc: '', imgUrl: ''),
        ],
      );

      final json = info.toJson();
      expect(json['options'], hasLength(2));
      expect(json['options'], [
        {'opt_desc': '', 'img_url': ''},
        {'opt_desc': '', 'img_url': ''},
      ]);
    });
  });
}
