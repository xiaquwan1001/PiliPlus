# PiliPlus（Flutter 的 B 站第三方客户端，本机工作副本）

上游 `bggRGjQaUbCoE/PiliPlus`。本文件只写本机特有事实与指针；记忆/文档/发布纪律走全局
`~/.pi/agent/AGENTS.md`（推送用 `git-dual-push`，细则 `~/.pi/agent/rules/publish-ci.md`），不在此复述。

## 远端

- `origin` = 上游作者仓库（**无写权限，不要推**）；`ustc` = `git.ustc.edu.cn/xqh/PiliPlus`（本地提交推这里）。
- 本地 `main` 跟上游 `origin/main` 走；本仓库不另开 fork 分支做长期改动。

## 工具链与构建

- Flutter **3.47.9** 在 `~/android-dev/flutter`（与 `.fvmrc` 一致；本机**没装 fvm**，非交互 shell PATH 里也没有 flutter）
  → `export PATH=$HOME/android-dev/flutter/bin:$PATH`。
- 构建 APK（口径取自上游 workflow 的 PR 分支构建，未加 `pili_release.json`；2026-11-04 已产出 26 MB x86_64 包）：
  ```bash
  flutter build apk --release --split-per-abi --android-project-arg dev=1 --no-pub
  ```
  产物在 `build/app/outputs/flutter-apk/app-*-release.apk`；根目录 `/*.apk` 已 gitignore（`flutter build` 可复现，别入库）。
- `--dart-define-from-file=pili_release.json` 是上游**正式发布** workflow 专用：该文件 gitignore 且本机不存在
  → 本地构建别加它；否则直接报文件缺失。正式签名包只在 CI 出。

## 禁项 / 已知坑

- **别拿 `flutter analyze` / `flutter test` 当本地基线**：`lib/scripts/{patch,build}.ps1` 是 PowerShell，会 patch Flutter SDK
  （加 `selectable`/`selectionDelegate`/`rawText`/`horizontalDragGestureRecognizer` 等参数），未移植到 Linux 前一定报错。
  2026-11-15 实测：`flutter pub get --offline` 正常（依赖全在缓存里），随后 `flutter analyze --no-pub` 报 **179 issues**，
  全是缺 SDK 补丁导致的 `undefined_named_parameter` / `undefined_identifier` —— **不是本仓代码问题**。
  改动的验证只能靠真机/模拟器跑；上游也只有 tag/workflow_dispatch 触发的打包 workflow，**没有推送级 CI**（本项目刻意不配，
  理由见 `~/.pi/agent/memory/topics-dual-publish-ci.md`）。
- `lib/scripts/*.ps1` 同时是上游改 SDK 的补丁来源，**不要删、不要改**（跨平台构建链路依赖它）。
- 上游文件（`README*.md`、`tool/README.md`、`ios/.../README.md`）只改与代码不符的事实，不做风格重写。
