import 'dart:convert';

import 'package:piliplusplus/http/danmaku_block.dart';
import 'package:piliplusplus/http/loading_state.dart';
import 'package:piliplusplus/models/common/dm_block_type.dart';
import 'package:piliplusplus/models/user/danmaku_block.dart';
import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class DanmakuBlockController extends GetxController
    with GetSingleTickerProviderStateMixin {
  late final List<RxList<SimpleRule>> rules = List.generate(
    DmBlockType.values.length,
    (_) => <SimpleRule>[].obs,
  );

  late TabController tabController;

  @override
  void onInit() {
    super.onInit();
    queryDanmakuFilter();
    tabController = TabController(length: 3, vsync: this);
  }

  @override
  void onClose() {
    tabController.dispose();
    super.onClose();
  }

  /// 同步/增删的单一闸门（F2-11）。
  ///
  /// 旧写法没有任何在飞标记：连点「同步」会发两次请求，rules[x].addAll 直接追加
  /// ⇒ 本地规则翻倍，下一次上报把重复项写回云端。遮罩也没有 finally，
  /// 解析/网络抛异常就永久停在「正在同步……」。
  bool _busy = false;

  /// 单测入口：正在同步时不允许再进。
  bool get isBusy => _busy;

  Future<void> queryDanmakuFilter() async {
    if (_busy) return;
    _busy = true;
    SmartDialog.showLoading(msg: '正在同步弹幕屏蔽规则……');
    try {
      final result = await DanmakuFilterHttp.danmakuFilter();
      if (result case Success(:final response)) {
        // 先清后填：重复同步只替换、不累加（F2-11）。
        _replaceRules(0, response.rule);
        _replaceRules(1, response.rule1);
        _replaceRules(2, response.rule2);
        if (response.toast case final toast?) {
          SmartDialog.showToast(toast);
        }
      } else {
        result.toast();
      }
    } finally {
      _busy = false;
      SmartDialog.dismiss();
    }
  }

  void _replaceRules(int tabIndex, List<SimpleRule> incoming) {
    // 先清后填：重复同步只替换、不累加（F2-11）。
    rules[tabIndex]
      ..clear()
      ..addAll(incoming);
  }

  /// [itemIndex] 只为不改视图调用点保留：请求在飞期间列表可能被同步整表替换，
  /// 旧下标会删错行，定位一律按规则自身的 id（F2-11 / F2-05）。
  Future<void> danmakuFilterDel(int tabIndex, int itemIndex, int id) async {
    if (_busy) return;
    _busy = true;
    SmartDialog.showLoading(msg: '正在删除弹幕屏蔽规则……');
    try {
      final res = await DanmakuFilterHttp.danmakuFilterDel(ids: id);
      if (res.isSuccess) {
        final index = rules[tabIndex].indexWhere((e) => e.id == id);
        if (index != -1) rules[tabIndex].removeAt(index);
        SmartDialog.showToast('删除成功');
      } else {
        res.toast();
      }
    } finally {
      _busy = false;
      SmartDialog.dismiss();
    }
  }

  Future<void> danmakuFilterAdd({
    required String filter,
    required int type,
  }) async {
    if (type == 2) {
      filter = getCrc32(ascii.encode(filter), 0).toRadixString(16);
    }
    // 幂等：同一条规则已在本地就不再发请求（连点「添加」不会上报两次）。
    if (rules[type].any((e) => e.filter == filter)) {
      SmartDialog.showToast('该规则已存在');
      return;
    }
    if (_busy) return;
    _busy = true;
    SmartDialog.showLoading(msg: '正在添加弹幕屏蔽规则……');
    try {
      final res = await DanmakuFilterHttp.danmakuFilterAdd(
        filter: filter,
        type: type,
      );
      if (res case Success(:final response)) {
        if (!rules[type].any((e) => e.id == response.id)) {
          rules[type].add(response);
        }
        SmartDialog.showToast('添加成功');
      } else {
        res.toast();
      }
    } finally {
      _busy = false;
      SmartDialog.dismiss();
    }
  }
}
