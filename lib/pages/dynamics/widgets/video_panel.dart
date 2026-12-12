// 视频or合集
import 'package:piliplusplus/common/style.dart';
import 'package:piliplusplus/common/widgets/badge.dart';
import 'package:piliplusplus/common/widgets/image/network_img_layer.dart';
import 'package:piliplusplus/common/widgets/svg/play_icon.dart';
import 'package:piliplusplus/models/common/badge_type.dart';
import 'package:piliplusplus/common/style/app_metrics.dart';
import 'package:piliplusplus/models/dynamics/result.dart';
import 'package:piliplusplus/utils/num_utils.dart';
import 'package:material_ui/material_ui.dart';

Widget videoSeasonWidget(
  BuildContext context, {
  required int floor,
  required ThemeData theme,
  required DynamicItemModel item,
  required bool isSave,
  required bool isDetail,
}) {
  // type archive  ugcSeason
  // archive 视频/显示发布人
  // ugcSeason 合集/不显示发布人

  DynamicArchiveModel? video = switch (item.type) {
    'DYNAMIC_TYPE_AV' => item.modules.moduleDynamic?.major?.archive,
    'DYNAMIC_TYPE_UGC_SEASON' => item.modules.moduleDynamic?.major?.ugcSeason,
    'DYNAMIC_TYPE_PGC' ||
    'DYNAMIC_TYPE_PGC_UNION' => item.modules.moduleDynamic?.major?.pgc,
    'DYNAMIC_TYPE_COURSES_SEASON' => item.modules.moduleDynamic?.major?.courses,
    _ => null,
  };

  if (video == null) {
    return const SizedBox.shrink();
  }

  EdgeInsets padding;
  if (floor == 1) {
    // Batch11 M1：间距读 token（紧凑档 8 / 普通档 12）。
    padding = EdgeInsets.symmetric(horizontal: AppMetrics.spaceM(context));
  } else {
    padding = EdgeInsets.zero;
  }
  return Padding(
    padding: padding,
    child: Column(
      spacing: AppMetrics.spaceS(context),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (video.cover case final cover?)
          Stack(
            clipBehavior: Clip.none,
            children: [
              LayoutBuilder(
                builder: (context, constraints) => NetworkImgLayer(
                  width: constraints.maxWidth,
                  height: constraints.maxWidth / Style.aspectRatio,
                  src: cover,
                  quality: 40,
                ),
              ),
              if (video.badge?.text case final badge?)
                PBadge(
                  text: badge,
                  top: AppMetrics.spaceS(context),
                  right: AppMetrics.spaceS(context),
                  bottom: null,
                  left: null,
                  type: switch (badge) {
                    '充电专属' => PBadgeType.error,
                    _ => PBadgeType.primary,
                  },
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  height: 70,
                  alignment: Alignment.bottomLeft,
                  padding: EdgeInsets.fromLTRB(
                    AppMetrics.spaceS(context),
                    0,
                    AppMetrics.spaceS(context),
                    AppMetrics.spaceS(context),
                  ),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black54,
                      ],
                    ),
                    borderRadius: .vertical(bottom: Style.imgRadius),
                  ),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      fontSize: theme.textTheme.labelMedium!.fontSize,
                      color: Colors.white,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (video.durationText case final durationText?) ...[
                          DecoratedBox(
                            decoration: const BoxDecoration(
                              color: Colors.black45,
                              borderRadius: .all(.circular(4)),
                            ),
                            child: Text(' $durationText '),
                          ),
                          SizedBox(width: AppMetrics.spaceS(context)),
                        ],
                        if (video.stat case final stat?)
                          // 瀑布流 2 列时 tile≈240 → 数字区只剩一半宽：给它整个
                          // 剩余空间再 scaleDown，而不是让 Spacer 吃掉溢出（B08）。
                          Flexible(
                            fit: FlexFit.tight,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('${NumUtils.numFormat(stat.play)}播放'),
                                  SizedBox(width: AppMetrics.spaceS(context)),
                                  Text('${NumUtils.numFormat(stat.danmu)}弹幕'),
                                ],
                              ),
                            ),
                          )
                        else
                          const Spacer(),
                        const PlayIcon(size: 50),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        if (video.title case final title?)
          Text(
            title,
            maxLines: isDetail ? null : 1,
            style: const TextStyle(fontWeight: FontWeight.bold),
            overflow: isDetail ? null : TextOverflow.ellipsis,
          ),
      ],
    ),
  );
}
