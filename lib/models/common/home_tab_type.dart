import 'package:piliplusplus/models/common/enum_with_label.dart';
import 'package:piliplusplus/pages/common/common_controller.dart';
import 'package:piliplusplus/pages/hot/controller.dart';
import 'package:piliplusplus/pages/hot/view.dart';
import 'package:piliplusplus/pages/live/controller.dart';
import 'package:piliplusplus/pages/live/view.dart';
import 'package:piliplusplus/pages/pgc/controller.dart';
import 'package:piliplusplus/pages/pgc/view.dart';
import 'package:piliplusplus/pages/rank/controller.dart';
import 'package:piliplusplus/pages/rank/view.dart';
import 'package:piliplusplus/pages/rcmd/controller.dart';
import 'package:piliplusplus/pages/rcmd/view.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

enum HomeTabType implements EnumWithLabel {
  live('直播'),
  rcmd('推荐'),
  hot('热门'),
  rank('分区'),
  bangumi('番剧'),
  cinema('影视'),
  ;

  @override
  final String label;
  const HomeTabType(this.label);

  ScrollOrRefreshMixin Function() get ctr => switch (this) {
    HomeTabType.live => Get.find<LiveController>,
    HomeTabType.rcmd => Get.find<RcmdController>,
    HomeTabType.hot => Get.find<HotController>,
    HomeTabType.rank => Get.find<RankController>,
    HomeTabType.bangumi ||
    HomeTabType.cinema => () => Get.find<PgcController>(tag: name),
  };

  Widget get page => switch (this) {
    HomeTabType.live => const LivePage(),
    HomeTabType.rcmd => const RcmdPage(),
    HomeTabType.hot => const HotPage(),
    HomeTabType.rank => const RankPage(),
    HomeTabType.bangumi => const PgcPage(tabType: HomeTabType.bangumi),
    HomeTabType.cinema => const PgcPage(tabType: HomeTabType.cinema),
  };
}
