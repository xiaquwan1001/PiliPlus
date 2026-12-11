// B3-10：`VoteInfo` / `Option` 的解析与序列化对称性。
//
// 旧实现有两个问题：
// 1. `uid = json['vote_publisher']` 把 `super.fromJson` 已经按 `safeToInt` 算好的
//    `uid`（接口里的 `uid`）用动态值覆盖掉：`vote_publisher` 缺失时 uid 直接变 null，
//    类型漂移时是隐式 downcast。
// 2. `toJson` 只写 8 个键，`my_votes / ctime / options_cnt / voter_level / face /
//    name / end_time / status / opt_idx / cnt` 全部落盘即丢 ⇒ `fromJson(toJson())`
//    丢状态（投票记录、发起人、选项票数都没了）。

import 'package:PiliPlus/models/dynamics/vote_model.dart';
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

  group('fromJson(toJson()) 往返', () {
    test('VoteInfo 的状态字段（含 my_votes / 发起人 / 时间）不丢', () {
      final original = VoteInfo(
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
        options: [
          Option.fromJson({
            'opt_idx': 0,
            'opt_desc': 'A',
            'cnt': 10,
            'img_url': 'i0',
          }),
          Option.fromJson({'opt_idx': 1, 'opt_desc': 'B', 'cnt': 20}),
        ],
      );

      final restored = VoteInfo.fromJson(original.toJson());

      expect(restored.myVotes, [1]);
      expect(restored.ctime, 1700000000);
      expect(restored.optionsCnt, 2);
      expect(restored.voterLevel, 6);
      expect(restored.face, 'f');
      expect(restored.name, 'n');
      expect(restored.endTime, 1700000600);
      expect(restored.status, 1);
      expect(restored.voteId, 456);
      expect(restored.uid, 7);
      expect(restored.votePublisher, 123);
      expect(restored.options.map((e) => e.optIdx), [0, 1]);
      expect(restored.options.map((e) => e.cnt), [10, 20]);
      expect(restored.options.first.optDesc, 'A');
      expect(restored.options.first.imgUrl, 'i0');
    });

    test('Option.toJson 保留 opt_idx / cnt（旧实现只写 opt_desc / img_url）', () {
      final option = Option.fromJson({
        'opt_idx': 3,
        'opt_desc': 'C',
        'cnt': 9,
        'img_url': 'i3',
      });

      expect(option.toJson(), {
        'opt_idx': 3,
        'opt_desc': 'C',
        'cnt': 9,
        'img_url': 'i3',
      });
    });
  });
}
