# Pili++（Flutter 的 B 站第三方客户端，本机工作副本）

项目名 **Pili++**；上游 `bggRGjQaUbCoE/PiliPlus`，活跃上游分支 `Starfallan/PiliNara`。本文件只写本机特有事实与指针；记忆/文档/发布纪律走全局
`~/.pi/agent/AGENTS.md`（推送用 `git-dual-push`，细则 `~/.pi/agent/rules/publish-ci.md`），不在此复述。

## 远端与分支策略

- `origin` = 本仓 **`xiaquwan1001/PiliPlusPlus`**（2026-12-12 由 `xiaquwan1001/PiliPlus` 改名；fetch HTTPS、push SSH）；`ustc` = `git.ustc.edu.cn/xqh/PiliPlus` 镜像（改名前的旧名，尚未同步改名）。
- **本仓不再向上游提交改动**：上游已明确不维护 Linux/arm64（作者无 arm64 Linux 设备），并已同意在其 README 中以「鸿蒙版」同样形式加一行指向本仓作为引流（PiliNara #498/#499）。`main` 是自维护主线，改动只在本仓评审与 CI。
- 上游作者仓**没有** remote，要读上游就用 `gh`/API，别指望 `git fetch` 拿到上游新提交。
- 推送一律 `git-dual-push <ref>`（先 origin 再 `git-ustc-sync`）；`git-ustc-sync` 按 origin 仓库名推导镜像名 ⇒ 现在会推到 `xqh/PiliPlusPlus`，旧镜像 `xqh/PiliPlus` 保留为归档。

## 工具链与构建

- Flutter 版本 **3.50.2**（`pubspec.yaml:24` + `.fvmrc`，与 CI 一致）。SDK = `/home/xuqianhui/flutter/sdks/3.50.2`
  （2026-12-09 物理归并进 `~/flutter/`，`fl-status` 显示 34 个文件改动；索引 `~/flutter/INDEX.md`）。旧路径 `~/piliplus-verify`、
  `~/flutter-sdks`、`~/android-dev/*/flutter` 均已不存在。本机能否直接跑 `analyze|test` 未实测：补丁不齐会报假错，
  先按 `~/flutter/patches/` 清单核对该 SDK（等价上游 `lib/scripts/patch.ps1` 效果）再跑。
- 构建 APK（口径取自上游 workflow 的 PR 分支构建，未加 `pili_release.json`；2026-11-04 已产出 26 MB x86_64 包；需上面说的 SDK 环境）：
  ```bash
  flutter build apk --release --split-per-abi --android-project-arg dev=1 --no-pub
  ```
  产物在 `build/app/outputs/flutter-apk/app-*-release.apk`；根目录 `/*.apk` 已 gitignore（`flutter build` 可复现，别入库）。
- `--dart-define-from-file=pili_release.json` 是上游**正式发布** workflow 专用：该文件 gitignore 且本机不存在
  → 本地构建别加它；否则直接报文件缺失。正式签名包只在 CI 出。

## 发布口径

- **每个 Release 同时出 Android APK + Linux/arm64 deb/tar.gz**（用户裁定，不许只发一端）；arm64 包在平板 `elden` 上做冒烟/真机验证（`ssh elden-root`，aarch64 + phosh；锁屏时用 headless `cage` 验窗口 map，播放类需用户解锁）。
- **P40 Pro（`MDX5T20730009849`）是专用测试机，无用户数据，允许测试时随意卸载/重装**（用户 2026-12-12 确认）；跨 Release 签名不一致（CI 临时 debug keystore）时直接 `adb uninstall` 再装，不用等人工。
- 版本号一律取 CI 产物名（本仓 shallow，本地 `rev-list --count` 偏小）；tag 用 `arm64-<version>` / `android-<version>`，Release 正文写 run id + sha256。

## 禁项 / 已知坑

- **动态验证只有一条路：CI**。`.github/workflows/ci.yml`（Batch9 建立，`on.push.branches: ['**']`）会
  `pwsh lib/scripts/patch.ps1 android` 打 SDK 补丁 + `flutter analyze` + `flutter test`；
  基线读数 **40 info / 0 warn / 0 error + 1014 tests / 150 测试文件**（`main` `1632051cd`，run `48940500607`）；历史基线（Batch9） = 41 info / 851 tests / 131 文件。
  上一版本文里「本项目刻意不配 CI」已作废。
- **本机 SDK 是补丁版，不是 CI 的干净 3.50.2**（`~/flutter/sdks/3.50.2`，34 个文件改动）⇒ 补丁不齐时 `flutter analyze|test` 会报
  缺补丁假错（`selectable`/`rawText`/`horizontalDragGestureRecognizer`…）；先核 `~/flutter/patches/`，别当本地基线。
  旧记录「analyze 179 issues」同理，**不是本仓代码问题**。
- `lib/scripts/*.ps1` 同时是上游改 SDK 的补丁来源，**不要删、不要改**（跨平台构建链路依赖它）。
- 上游文件（`README*.md`、`tool/README.md`、`ios/.../README.md`）只改与代码不符的事实，不做风格重写。
