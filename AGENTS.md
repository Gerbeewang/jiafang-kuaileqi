# AGENTS.md


## 通用工作规则

- 任务完成后做冒烟测试：实际运行或打开验证结果，不只看代码。
- 回复用中文；说明改了什么、怎么验证的、还有什么没做。
- 不确定的地方先说清假设，不要默默猜。
- 动手前先读现有代码，沿用项目已有的写法、命名和结构。
- 改动保持最小范围，不顺手重构无关代码。
- 执行中遇到项目特有的约定、用户明确提出的要求、或反复踩坑的经验，主动写入当前项目的 `AGENTS.md`「项目特殊规则」一节，不要只留在对话里。

## Git 与版本号

- 每次完成代码改动后，主动在本地 `git commit`，留存一个历史版本；提交后询问用户是否要推送到 GitHub 仓库（`git push` 前必须得到确认）。
- 版本号格式 `vX.Y.Z`，基于项目当前版本递增：
  - 修 bug：末位 +1，例如 `v0.1.0` → `v0.1.1`
  - 加功能：中间位 +1，例如 `v0.1.1` → `v0.2.0`
  - 大版本更新：判断需要升大版本号时，先询问用户再改。
- 版本号写在项目已有的版本文件里（如 `package.json`、`pyproject.toml` 等），并同步更新 `CHANGELOG`（如果有）。
- 上传 GitHub 时（仓库描述、Release 说明、PR/Issue 等对外描述），必须中英文对照：一段中文、一段英文，交替撰写。


### 项目特殊规则（AI 自行维护）

> 以下规则由 AI 在执行过程中自动追加，用户无需手动填写。遇到项目特有的约定、用户明确要求、反复踩坑的经验时，直接写入本节。

- 用户要求：输出默认原地址生成（原图所在文件夹），命名 `原文件名_快乐版.扩展名`；后续不要改成弹保存面板或默认另存到别处。
- 用户要求：支持上传/拖入文件夹，一次性把文件夹内（含子文件夹）所有 JPG/JPEG/PNG 批量处理；扫描时自动跳过 `_快乐版` 导出文件与隐藏文件，避免重复导入。
- 用户要求：DMG 打包后直接安装到 `/Applications/甲方快乐器.app`，应用图标固定用「甲」字设计（`Scripts/generate_icon.swift` 生成，红底白字 + 金色加号角标）。
- 版本号以仓库根目录 `VERSION` 文件为准（同时同步 `Resources/Info.plist` 的 `CFBundleShortVersionString` 与 `CHANGELOG.md`）；当前 `v1.0.0`。
- 打包用 `bash Scripts/build_app.sh --install`（编译 → 生成图标 → 组装 .app → 本地证书签名 → 生成 `build/甲方快乐器.dmg` → 安装到 /Applications）。
- 核心填充逻辑位于 `Sources/JiafangCore`（不依赖 UI），格式扩展通过实现 `ImageFormatHandler` 并注册到 `FormatRegistry.standard` 完成。
- 本机未给终端授予“辅助功能”权限，合成的 CGEvent 鼠标点击不会注入系统；GUI 冒烟测试用 `screencapture` 截图肉眼核对 + `swift test` 驱动 `AppModel`（`FakeServices` 模拟系统面板），导出结果再用 `swift run JiafangVerify` + Python Pillow 做独立字节/像素/元数据验收。
- `Color`/`NSImage` 等纯界面代码放 `Sources/JiafangUI`；`JiafangApp` 只做生命周期与菜单。新增界面文件注意 `ContentView` 需要 `public` 才能被 `JiafangApp` 使用。

