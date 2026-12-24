# 甲方快乐器

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](LICENSE)

一个 macOS 本地小工具：把 JPG / JPEG / PNG 图片**无损**填充到指定体积（满足上传/交付的“文件不能小于 X MB”要求）。

- **100% 无损**：不重编码、不改像素、不改分辨率、不改色域 / ICC 配置文件 / EXIF 等元数据；原图字节逐字节保留。
- **全程本地**：不联网、不上传图片。
- **默认原地址输出**：输出到原图所在文件夹，命名 `原文件名_快乐版.扩展名`。
- **支持文件夹导入**：选一个文件夹（或直接拖进来），递归找出里面所有 JPG / JPEG / PNG，一次性处理。
- **检查更新**：启动时静默检查 GitHub Release，顶栏也有「检查更新」按钮；发现新版本可一键下载（SHA-256 校验）并自动替换重启，也可跳转 GitHub Releases 手动下载。
- **请作者喝咖啡**：顶栏按钮 / 菜单打开收款码弹窗（微信支付、支付宝），纯自愿支持。

## 启动方式

- 已安装：在「应用程序」/ 启动台里打开 **甲方快乐器**（图标是红底白色的「甲」字加一个金色「+」）。
- DMG 安装包：`build/甲方快乐器.dmg`，双击打开后把「甲方快乐器」拖进 Applications 即可。
- 源码运行：`swift run JiafangApp`（需要 Xcode / Swift 6 工具链）；重新打包并安装：`bash Scripts/build_app.sh --install`。

## 使用说明

1. 把图片（或文件夹）拖进窗口，或点「添加图片 / 批量 / 文件夹」。
2. 左侧点选一张图片，右侧会显示：原图路径、格式、像素宽高、当前大小（字节 / KB / MB / GB）。
3. 设置目标大小：
   - 模式：「指定大小」（输出精确等于该值）、「原图增加」（每张图各自加同样的量）或「区间随机」（每张图在设定的下限～上限之间随机取一个最终大小，适合批量导出后体积各不相同）。
   - 单位：MB / KB（二进制换算：1 MB = 1024 KB = 1,048,576 字节，与常见上传校验一致）。
   - 快捷档位：`+1MB`、`+5MB`、`+10MB`、`+20MB`。
   - 区间随机：分别在「下限」「上限」输入数字并选择单位；导出前为每张图抽取一个随机目标，导出后批量列表会显示每张实际随机到的精确字节数。
4. 目标小于或等于原图大小时会给出橙色提示并禁止导出（不会截断、不会压缩）。
5. 点「开始快乐 / 开始批量快乐」导出；默认不覆盖已有文件，勾选“输出文件已存在时覆盖它”才会覆盖。
6. 导出完成后会做字节级自检（原图字节保留、体积精确达标、填充数据正确、输出仍可正常解析为图片）；任何一项不通过都不会留下半成品。
7. 顶栏「检查更新」：查看当前版本与最新 Release，可一键更新或到 GitHub 手动下载；「请作者喝咖啡」：扫码支持作者。

## 填充规则（核心原理）

| 格式 | 做法 | 说明 |
| --- | --- | --- |
| JPG / JPEG | 原文件字节全部保留，在文件末尾（EOI `FF D9` 之后）追加填充 | 前缀是 UTF-8 BOM + 文本 `# 甲方快乐器`，其后用 `0x00` 补满到目标字节数 |
| PNG | 原文件字节全部保留，在 IEND 结束块之前插入一个合规的私有辅助块 `jFkP`，IEND 及其后原有字节整体后移 | 块格式 `length(4) + "jFkP"(4) + 0x00 * payload + CRC-32(4)`，总长严格等于“目标大小 − 原图大小”，CRC 按 PNG 规范计算 |

- 两种格式的输出文件总字节数都**精确等于**目标大小。
- PNG 中 `jFkP` 首字母小写表示 ancillary（辅助块），解码器会跳过它；图片从签名到 IEND 都是标准 PNG 结构，预览、`sips`、PIL 等都能正常打开。
- 自定义验证方法见下文“验证”。

## 项目结构（模块化，方便继续加功能）

```
Package.swift                  SwiftPM 配置（Core / UI / App / Verify / 测试）
Sources/
  JiafangCore/                 核心层（不依赖界面，可单独复用）
    Models/                    格式、体积解析与格式化、错误定义
    Format/                    格式处理器协议 + 注册表；JPG、PNG 处理器；填充流
    Processing/                填充引擎、校验器、批量处理器、命名策略、文件夹扫描
    Support/                   CRC-32、字节工具
    Update/                    版本比较、GitHub Release 检查、DMG 下载校验、安装脚本
  JiafangUI/                   界面层（只依赖核心层）
    AppModel.swift             状态与动作（可脱离真实界面做自动化测试）
    AppServices.swift          系统服务抽象（文件面板、访达、弹窗）
    UpdateSupport.swift        更新服务抽象、阶段状态、启动参数
    ContentView.swift          SwiftUI 主界面
    UpdateView.swift           「检查更新」弹窗
    CoffeeView.swift           「请作者喝咖啡」弹窗（资源：Resources/ 里的微信/支付宝收款码）
  JiafangApp/                  入口层：应用生命周期、菜单、文件关联
  JiafangVerify/               命令行验证工具（给独立脚本做像素级验收用）
Tests/
  JiafangCoreTests/            核心单元测试（50 个，含更新模块 13 个、区间随机 6 个）
  JiafangUITests/              界面模型流程测试（30 个，含更新/咖啡 13 个、区间随机 4 个）
Resources/Info.plist           App 元数据
Scripts/
  generate_icon.swift          生成「甲」字图标（iconset）
  build_app.sh                 编译 → 组装 .app → 生成图标 → 签名 → 制作 DMG → 可选安装
VERSION / CHANGELOG.md        版本号与变更记录
```

### 后续扩展新格式

1. 新建 `Sources/JiafangCore/Format/XXXFormatHandler.swift`，实现 `ImageFormatHandler`：
   - `matches(header:)`：识别文件头；
   - `inspect(url:)`：解析格式和宽高；
   - `makeAppendPlan(for:paddingBytes:)`：决定插入位置和填充流。
2. 在 `ImageFormat.swift` 增加一个 `ImageFormat` 值及扩展名。
3. 在 `FormatRegistry.standard` 里 `register` 即可；界面和引擎无需改动。
4. 如果将来要做“转格式 / 压缩 / 批量重命名”等新功能，建议在 `Sources/JiafangCore/` 下新增独立子模块，界面层按 `AppModel` 的方式接入。

## 验证

- 单元测试 / 界面模型测试：`swift test`（共 80 个测试）。
- 独立验收（不依赖本项目代码）：
  ```bash
  swift run JiafangVerify /path/to/folder 2 --overwrite
  ```
  然后用 Python + Pillow 检查：体积精确、原图字节保留、像素完全一致、ICC/EXIF 一致、PNG 块的 CRC 正确。
- 打包并安装：`bash Scripts/build_app.sh --install`；只打包 DMG：`bash Scripts/build_app.sh`。
- 发布新版本（让应用内「检查更新」生效）：更新 `VERSION`、`Resources/Info.plist`、`CHANGELOG.md` → 打包 → 在 GitHub 创建 `vX.Y.Z` Release，上传 `build/甲方快乐器.dmg` 和同名目录的 `SHA256SUMS.txt`（`cd build && shasum -a 256 甲方快乐器.dmg > SHA256SUMS.txt`）。自动更新只认带 `SHA256SUMS.txt` 的 Release。

## 已知限制

- 只支持 JPG / JPEG / PNG，其他格式（GIF、WebP、HEIC 等）会提示不支持。
- 单文件目标上限 4 GB；PNG 新增块负载上限 `UInt32.max` 字节。
- PNG 至少需要比原图多 13 字节（12 字节块头 + 至少 1 字节负载），否则会给出提示。
- 应用使用本机自签证书（`GerbeeTranslate Local Signing`）签名，未做 Apple 公证；发给其他电脑首次打开可能需要在「系统设置 → 隐私与安全性」里放行。
- 检查更新会访问 GitHub 公开的只读 Release 接口（不发送任何图片或本地数据）；「立即更新」需要 Release 同时提供 `.dmg` 与 `SHA256SUMS.txt`，否则只提供浏览器手动下载。
- 应用内自动更新会替换当前正在运行的应用包（`/Applications/甲方快乐器.app`），不弹系统安装器；更新脚本通过 `/usr/bin/open --args --update-prepare` 重启应用完成安装。

## 版本

当前版本 `v1.2.0`，详见 [CHANGELOG.md](CHANGELOG.md)。

## 开源协议

本项目采用 [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE) 开源：对所有人（Anthropic, PBC 及其关联方除外）授予 MIT 风格的自由使用、修改、分发与商用权利，并明确保留针对 Anthropic 的文本与数据挖掘权利；再分发或衍生作品必须继续受同一条款约束。协议原文来自 [the-shop/mitnc](https://github.com/the-shop/mitnc)。

This project is licensed under the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE): MIT-style permissive terms for everyone except Anthropic, PBC and its affiliates, with all text-and-data-mining rights expressly reserved against them. Any redistribution or derivative work must remain subject to the same exclusion. License text sourced from [the-shop/mitnc](https://github.com/the-shop/mitnc).
