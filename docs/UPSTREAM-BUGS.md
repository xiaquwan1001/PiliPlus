# 上游 `bggRGjQaUbCoE/PiliPlus` 代码缺陷清单（下游审计发现）

> 来源：本 fork 对上游 `main` @ `217fb54f5`（2.2.1）做的只读逻辑审计（5 路并行 + 交叉核对），
> 后续按批次修复并由独立复核复查。逐条给出**位置（上游代码行号）/ 机制 / 影响 / 修复 commit**。
> 标 `[静态]` = 代码路径可直接判定；标 `[已复现]` = 本仓有先红后绿的回归测试或真机复现。
> 说明：上游仓库把 issue/PR 评论限制为协作者（外部账号建 issue 返回 404、评论被拒），
> 因此本文与 fork 内的 issue 是本团队唯一可公开说明的通道。

## 汇总

| # | 级别 | 缺陷 | 位置 |
|---|---|---|---|
| 1 | P0 | 列表 `queryData` 无 `try/finally`，一次异常后 `isLoading` 永久 true，刷新/加载更多/重试按钮全死 | `lib/pages/common/common_list_controller.dart:26-57`、`common_data_controller.dart:14-25` |
| 2 | P0 | 刷新先改 `page=1` 再被 `isLoading` 守卫丢弃；在飞 loadMore 回来 `page++` ⇒ 页码错位/重复页 | `common_list_controller.dart:51,60-64` |
| 3 | P0 | 播放地址永不重新解析：`refreshPlayer()` 只重开同一 URL；中途 403 静默 | `lib/plugin/pl_player/controller.dart:981-993,1158-1196` |
| 4 | P1 | 弹幕 WS 握手阶段无超时也无看门狗 ⇒ 弹幕永久静默且页面内无法自愈 | `lib/tcp/live.dart:216-236,258` |
| 5 | P1 | 弹幕 token 失效后 `dmInfo` 缓存不作废 ⇒ 暂停/恢复、二级页返回都拿死 token 重建 | `lib/tcp/live.dart:450-457`、`dm_stream.dart:38-44` |
| 6 | P1 | wbi 取 key 失败缓存空值 ⇒ 全进程 -352 直到重启；新鲜度只比 `day` | `lib/utils/wbi_sign.dart:86-110` |
| 7 | P1 | 重试拦截器对非幂等 POST 生效（默认 2 次、可设 8 次）⇒ 重复弹幕/评论/投币 | `lib/http/retry_interceptor.dart:56-73` |
| 8 | P1 | `DioException` 被伪造成 `Response`：风控 body/headers 丢失、cancel 与错误不可分 | `lib/http/init.dart:264-366` |
| 9 | P1 | 缓冲期（`playerStatus == paused`）拔耳机/通知暂停被 `isPlaying` 前置条件吞掉 ⇒ 恢复后外放 | `lib/plugin/pl_player/controller.dart:631-644`、`audio_session.dart:33-36` |
| 10 | P1 | 下载续传不校验 206/416/长度：服务端忽略 Range 时把完整文件 append 到半截文件后仍标"已完成" | `lib/services/download/download_manager.dart:42-96` |
| 11 | P1 | 设置按枚举 index 落盘、读取端无范围校验 ⇒ 导入归档/版本漂移导致启动 `RangeError` 崩溃且无法 UI 自愈 | `lib/utils/storage_pref.dart`（28 处 `values[...]`）、`pages/main/controller.dart:227-240` |
| 12 | P1 | 归档导入回复写裸 rpid 键、导出整箱 ⇒ 跨账号评论缓存互串，绕过账号隔离 | `lib/utils/config_archive.dart:136,249-255,302-306` |
| 13 | P1 | `csrf` / `mid` 用 `late final` 快照 ⇒ cookie jar 更新后永久陈旧，写操作 -111 无法自愈 | `lib/utils/accounts/account.dart:95,121` |
| 14 | P1 | gRPC 请求不参与账号路由（`apiTypeSet` 无 gRPC 项 + `GrpcReq` 不传 account）⇒ 弹幕/评论/动态一律主账号凭据 | `lib/utils/accounts/api_type.dart:5-6`、`lib/grpc/grpc_req.dart:60-64` |
| 15 | P2 | 直播帧头长度守卫是 10 字节但读取到第 16 字节 ⇒ 10–15 字节帧抛 `RangeError`，且在 `try` 之外 | `lib/tcp/live.dart:60-71,387` |
| 16 | 设计 | 「视频播放页使用深色主题」是页面级临时补丁：亮色 App 里点进视频页变深/纯黑，纯黑也不跟主题 | `storage_key.dart:129`、`style_settings.dart:186-192`、`video/**` 12 处 gating |
| 17 | P2 | 楼中楼操作行：cardLabels 存在时把点赞/点踩顶出屏幕 | `lib/pages/video/reply/widgets/reply_item_grpc.dart:316-333,778-842` |

## 详情

### 1. 列表控制器 `isLoading` 锁死 `[静态][已复现]`

`queryData()` 没有 `try/finally`；`customGetData()` 内部大量裸 `res.data['code']`（200 + 非 JSON 时抛
`NoSuchMethodError`）⇒ `isLoading` 永久 `true`。后果：下拉刷新无反应、加载更多无反应、**错误页重试按钮也是死的**
（`onReload → onRefresh → queryData` 撞同一个守卫）。影响 78 个列表控制器 / 164 个重试按钮。
修复：`try/catch/finally` + `forceRetry()` 绕过守卫 + 刷新失败保留旧数据（`b1670ee9a`、`16f02c173`）。

### 2. 分页代际错位 `[静态][已复现]`

`onRefresh` 在 `isLoading` 守卫**之前**执行 `page=1; isEnd=false`；此时若有 loadMore 在飞，刷新请求被丢弃，
而 loadMore 回来执行 `page++` ⇒ 页码与列表内容错位（重复第 2 页/跳页/越过末尾）。影响 73 个分页页面。
修复：`_reqGen` 代际号 + `page` 重置移到请求真正发出之后（`b1670ee9a`）。

### 3. 播放地址无生命周期 `[静态][已复现]`

`refreshPlayer()` 的实现是 `ctr.open(ctr.current.last)` —— 重开**同一个已过期 URL**；全仓播放层
`deadline|expire|ttl` 零命中。B 站 playurl 有时效，过期后自动/手动恢复都在死地址上循环，唯一出路是退出页面重进。
中途 403（`https: HTTP error 403 Forbidden`，prefix `ffmpeg`）不匹配任何重试分支，只调用 `Utils.reportError`
（用户不可见、原 toast 已注释）⇒ 画面定格、无提示、进度不动。直播侧同理：非三类前缀的错误直接 `return`，
永久"加载中"。
修复：新增 `refetchDataSource` 回调 + 错误分类策略（`urlInvalid`→重取地址、`transient`→重开、`codec`→提示切软解）
+ 独立看门狗（≥30s 自动重取一次，≥90s 错误态 + 重试按钮），切清晰度/音轨失败回滚 UI 选择
（`b37f73650`、`84aa39dcd`、`ac58f8886`、`823422001`）。

### 4–5. 直播连接自愈缺口 `[静态][已复现]`

`_getSocket` 的握手 `await` 没有超时，且 `_watchdogTimer` 在 `await` 之后才创建 ⇒ 连不上时既无超时也无看门狗，
弹幕永久静默、无提示、页面内无法自愈。`_msgStream` 在 `init()` 之前赋值 ⇒ `startLiveMsgStream()` 早退。
token 失效时 `_onAuthFailure` 只 toast，不通知 `dmInfo` 失效 ⇒ 暂停/恢复、二级页返回复用死 token。
修复：per-host 握手超时 + 失效回调作废 `dmInfo` + 主动重取一次（有预算）+ 取流代际守卫（`ba7f6a21e`、`c012323a2`）。

### 6. wbi 空 key 毒化 `[静态][已复现]`

`_getWbiKeys` 任意异常 `return ''`，随后 `_future ??=` 把这个**已完成且值为空**的 Future 永久缓存 ⇒
整个进程所有 wbi 请求带空 mixinKey，全站 `-352`，直到重启。另：新鲜度只比较 `day`，跨月同日会复用旧 key。
修复：失败不写入、不缓存空值、完整日期比较、`-352` 出口 invalidate 后重放一次（`4ad82a9cb`、`bcc86cac2`、`878477d16`）。

### 7–8. HTTP 层语义丢失 `[静态][已复现]`

- 重试拦截器不区分 method，默认 2 次、上限 8 次；只排除连接类异常，而 `sendTimeout`/`unknown` 正是"服务端可能已接收"，
  且弹幕 `rnd` 每次不同（无客户端幂等键）⇒ 重复弹幕/评论/投币。
- `DioException` 被转成伪 `Response(data:{'message':...}, statusCode:-1)`：412/-352 响应体被丢弃、无 headers
  （`retry-after`/`set-cookie` 丢失）、cancel 与真实错误不可区分、调用方无法 `try/catch`。
修复：仅幂等 method / `extra['retryable']` 重试 + 指数退避 jitter；统一响应归一化并保留 statusCode/headers/错误类型
（`afe49887d`、`4ad82a9cb`、`80e397061`、`1373528b5`）。

### 9. 缓冲期暂停被吞 `[静态][已复现]`

`pauseIfExists()` 有 `if (playerStatus.isPlaying)` 前置条件；mpv 缓冲时 `stream.playing=false` ⇒ `playerStatus=paused`，
于是拔耳机/通知栏暂停返回 `null`，`pause()` 没被调用、`_pauseIntent` 也没置位 ⇒ 网络恢复后 mpv 自动续播，
声音从扬声器外放（耳机已拔）。同一状态机还把系统暂停计入卡死，会触发 30s 自动恢复。
修复：`PauseSource` 语义（只有 UI 入口置 `userPaused`）、系统暂停不计卡死、恢复按用户意图
（`97b323937`、`cd72b0048`）。

### 10. 下载续传可静默损坏 `[静态][已复现]`

续传直接 append，不校验 206/416/`Content-Length`：服务端忽略 Range 返回 200 + 完整文件时，
完整文件被追加到半截文件后仍标记"已完成"。
修复：`decideResume` 纯函数（200 + 已有数据 → 截断重写；416 用 `Content-Range` 判定），并补 206/416 测试
（`25253087c`、`8e43cc944`）。

### 11. 枚举下标越界致启动崩 `[静态][已复现]`

设置值按 `Enum.values[index]` 落盘，读取端 28 处没有范围检查；导入归档或版本漂移写入越界值后，
主壳控制器 `RangeError`，且坏值已写盘 ⇒ 启动即崩、无法从 UI 自愈（对照：`AccountType` 用了
`elementAtOrNull(...) ?? main`，说明团队知道正确写法）。
修复：解码时清洗 + 导航栏 index 兜底（`70d300ed8`、`ba2e65daf`）。

### 12. 归档导入绕过账号隔离 `[静态][已复现]`

`config_archive` 导入回复写裸 `rpid` 键、导出整个箱；`adoptLegacyKeys` 会把旧裸键认领给当前账号 ⇒
换号后评论缓存互串，Batch3 引入的 mid 隔离被这条旁路整段绕过。
修复：归档条目带 mid、旧裸键只对归属账号 adopt（`ae5e801b0`）。

### 13. 凭据 `late final` 快照 `[静态]`

`Account.csrf` / `_midStr` 是 `late final`；cookie jar 被 `_saveCookies` 更新后二者永久陈旧 ⇒
写操作 -111 无法自愈；cookie 缺失时三重 `!` 直接崩。
修复：改为派生 getter，按请求读取（`0bc22f106`）。

### 14. gRPC 不参与账号路由 `[静态][已复现]`

`apiTypeSet` 里没有 gRPC 项（代码里留着 `// TODO: grpc api type`），`GrpcReq` 也从不传 account；
而路由判据是完整 URL，gRPC 的 path 是 `app.bilibili.com + url` ⇒ 永远回落 `AccountType.main`。
配合"gRPC 只吃 grpcHeaders 不吃 cookie"，路由错 = 身份错（弹幕段/评论/动态/私信全用主账号）。
修复：33 条 gRPC URL 登记 + `GrpcReq` 支持 `account`（`ffcd8d24f`）。

### 15. 直播帧头长度守卫不足 `[静态]`

守卫判定 `< 10`，但后续读到 `getUint32(12)`（需要 16 字节）⇒ 10–15 字节帧抛 `RangeError`；抛出点在 `onData`
的 `try` 之外 ⇒ 未捕获异步异常；且 `_lastMessageAt` 已刷新 ⇒ 看门狗认为连接健康，弹幕静默死掉且永不重连。
修复：守卫改为 16 并按帧结构处理（Batch4 N，`ba7f6a21e` 同批）。

### 16. 页面级深色开关是临时补丁 `[设计]`

`darkVideoPage` 让视频页/评论区在**亮色 App 里**强制深色/纯黑，纯黑本身又是硬编码而不跟主题；
上游 FR #254（"深色模式开启同时纯黑也开启，适配 OLED"）与 #2494（"页面保持一致纯黑配色"）都未修。
下游裁定：纯黑是**深色外观的全局子选项**，视频页跟随 `Theme.of(context)`，直播间等媒体页保留自有深色；
`lib/` 下 `darkVideoPage` 零引用（`90091fe9a`、`4ee3e585e`、`267891e11`）。

### 17. 楼中楼操作行 cardLabels 把点赞/点踩顶出屏幕 `[静态]`

「评论详情」弹窗内楼中楼回复的操作行是裸 `Row(spacing:2, [SizedBox(36), ...leftButtons,
Spacer(), rightButton, SizedBox(5)])`：左侧 回复/cardLabels 文本/查看对话 均无 `Flexible`、
无 maxLines/ellipsis，`Spacer` 在剩余空间为负时不再收缩 ⇒ 右端 `ZanButtonGrpc`（点赞/点踩）
被顶出屏幕裁切。有服务端 `replyControl.cardLabels`（如「UP主觉得很赞」）时必然触发，
且不是窄屏专利——逻辑宽 411dp 的 1440px 机型同样犯（头像列/弹窗 padding 后可用宽度不足）。

归属判定：纯上游。Row+Spacer 骨架由 `0005b8433`（feat: reply threaded, #3351）引入；
cardLabels 渲染管道由 `096b057f8`（fix #1598）建立、`cdd9289e6`（Closes #1925）改为
dialogBtn 非空时只取 first；三者在 fork 基线 `217fb54f5` 之内，且 `git log 217fb54f5..HEAD --
reply_item_grpc.dart` 为空（fork 对该文件零触碰）；上游最新代码仍未修。
上游仓库 issue/PR 仅协作者可写（无反馈通道），按用户裁定不提上游，只维护本 fork。

修复：把 `_replyActionBarLayout` 抽成公开 `ReplyActionBar`，cardLabels 文本包 `Flexible` +
`maxLines:1` + `TextOverflow.ellipsis`（翻译按钮分支同理），不动 Spacer 与右对齐；
无 cardLabels 时布局不变。回归：`test/pages/reply_action_bar_overflow_test.dart`
（360dp/411dp 含/不含 cardLabels 四用例，断言无 RenderFlex overflow 且右端控件 right≤屏宽）。
修复 commit：`7e1673f3c`；验证：CI `flutter analyze` 基线不涨 + `flutter test` 新增 4 用例绿
（本机无 Flutter SDK，全部走 CI）。

## 复现与验证

- 上述标 `[已复现]` 的条目，本仓都有对应回归测试（`test/**`，共新增 94 个测试文件），
  且修复前测试为红、修复后为绿；批次收尾记录见 `.pi/plans/2026-12-1*-audit-batch*/CLOSEOUT.md`（本地工作区）。
- 完整改动清单与提交对照见仓库根 `DOWNSTREAM.md`。
- 静态门：`flutter analyze` = 41 info / 0 warning / 0 error（与上游基线同数）；集成回归门 PASS +616 断言。
