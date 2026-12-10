import 'package:material_ui/material_ui.dart';

/// 直播间 app bar 的标题块：头像 + （昵称 / 高能观众）+（观看人数 / 开播时长）。
///
/// 窄屏：vivo V2454A 把「显示大小」调到最大时逻辑宽约 300dp，app bar 留给
/// title 的宽度约 136dp，副标题两段文本（`648人看过` + `开播53分钟`，12sp）
/// 需要 ~142dp，真机报 `RIGHT OVERFLOWED BY 6.4 PIXELS`。
/// 所以副标题两段都进 [Flexible]，并用 `DefaultTextStyle` 让它们单行省略：
/// 观看人数先占位（flex 0），开播时长吃掉剩余宽度后截断。
class LiveRoomTitle extends StatelessWidget {
  const LiveRoomTitle({
    super.key,
    required this.avatar,
    required this.uname,
    required this.onlineWidget,
    required this.watchedWidget,
    required this.timeWidget,
  });

  final Widget avatar;
  final String uname;
  final Widget onlineWidget;
  final Widget watchedWidget;
  final Widget timeWidget;

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 10,
      mainAxisSize: MainAxisSize.min,
      children: [
        avatar,
        Flexible(
          child: Column(
            spacing: 1,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                spacing: 10,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Flexible(
                    child: Text(
                      uname,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Flexible(child: onlineWidget),
                ],
              ),
              DefaultTextStyle.merge(
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: Row(
                  spacing: 10,
                  children: [
                    Flexible(flex: 0, child: watchedWidget),
                    Expanded(child: timeWidget),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
