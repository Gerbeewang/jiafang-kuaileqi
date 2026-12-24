import AppKit
import JiafangCore
import SwiftUI

/// 应用主界面：左侧图片列表，右侧详情与目标大小设置，底部导出栏。
public struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isRootDropTargeted = false

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar
                    .frame(minWidth: 300, idealWidth: 340, maxWidth: 380)
                Divider()
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            exportBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(dropOverlay)
        .dropDestination(for: URL.self) { urls, _ in
            model.addURLs(urls)
            return true
        } isTargeted: { targeted in
            withAnimation(.easeInOut(duration: 0.15)) {
                isRootDropTargeted = targeted
                model.isDragging = targeted
            }
        }
        .frame(minWidth: 940, idealWidth: 1040, minHeight: 620, idealHeight: 680)
        .sheet(isPresented: $model.showUpdateSheet) {
            UpdateView()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.showCoffee) {
            CoffeeView()
                .environmentObject(model)
        }
        .alert("提示", isPresented: $model.showError) {
            Button("好") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: - 顶部标题区

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.86, green: 0.24, blue: 0.20), Color(red: 0.66, green: 0.12, blue: 0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 42, height: 42)
                Text("甲")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("甲方快乐器")
                    .font(.system(size: 18, weight: .semibold))
                Text("100% 无损填充图片体积 · 原图像素、色彩、元数据一字不改 · 全程本地处理")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    model.openUpdateSheet()
                } label: {
                    Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    model.openCoffee()
                } label: {
                    Label("请作者喝咖啡", systemImage: "cup.and.saucer.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            HStack(spacing: 8) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.green)
                Text("不联网 · 图片不出本机")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(Color.green.opacity(0.10))
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 左侧列表

    private var sidebar: some View {
        VStack(spacing: 0) {
            if model.items.isEmpty {
                emptyDropZone
            } else {
                itemList
            }
            Divider()
            HStack(spacing: 10) {
                Button {
                    model.pickFiles(forBatch: false)
                } label: {
                    Label("添加图片", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isExporting)

                Button {
                    model.pickFiles(forBatch: true)
                } label: {
                    Label("批量", systemImage: "square.stack.3d.up")
                }
                .disabled(model.isExporting)
                .help("一次选择多张图片")

                Button {
                    model.pickFolder()
                } label: {
                    Label("文件夹", systemImage: "folder.badge.plus")
                }
                .disabled(model.isExporting)
                .help("把文件夹里的 JPG / PNG 一次性全部加入（含子文件夹）")

                Spacer()

                if !model.items.isEmpty {
                    Button(role: .destructive) {
                        model.clearAll()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .help("清空列表")
                    .disabled(model.isExporting)
                }
            }
            .padding(12)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private var emptyDropZone: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "photo.badge.arrow.down")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color.accentColor.opacity(0.75))
            Text("把图片拖到这里")
                .font(.system(size: 16, weight: .medium))
            Text("支持 JPG / JPEG / PNG，可一次拖入多张或整个文件夹\n也可以点击下方按钮选择图片、批量添加或添加文件夹")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var itemList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("图片列表")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("共 \(model.items.count) 张")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.items) { item in
                        ItemRow(item: item)
                            .onTapGesture { model.selectedItemID = item.id }
                            .contextMenu {
                                Button("在访达中显示原图") {
                                    model.revealInFinder(item.info.url)
                                }
                                if case .success(let result) = item.state {
                                    Button("在访达中显示输出文件") {
                                        model.revealInFinder(result.outputURL)
                                    }
                                    Button("打开输出文件") {
                                        model.openURL(result.outputURL)
                                    }
                                }
                                Divider()
                                Button("从列表移除", role: .destructive) {
                                    model.remove(item)
                                }
                                .disabled(model.isExporting)
                            }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
    }

    // MARK: - 右侧详情

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let item = model.selectedItem {
                    detailHeader(for: item)
                    targetPanel(for: item)
                    if let banner = model.banner {
                        bannerView(banner)
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.viewfinder")
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("选择左侧一张图片查看详情并设置目标大小")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
                }
            }
            .padding(22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func detailHeader(for item: BatchItem) -> some View {
        HStack(alignment: .top, spacing: 16) {
            thumbnail(for: item.info)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(item.info.url.lastPathComponent)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    FormatBadge(format: item.info.format)
                }
                VStack(alignment: .leading, spacing: 5) {
                    infoRow(label: "原图路径", value: item.info.url.path, selectable: true)
                    infoRow(label: "格式", value: "\(item.info.format.displayName)（\(item.info.format.fileExtensions.joined(separator: " / ").uppercased())）")
                    infoRow(label: "像素尺寸", value: "\(item.info.pixelWidth) × \(item.info.pixelHeight) 像素")
                    infoRow(label: "当前大小", value: ByteFormatter.detailed(item.info.fileSize))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    private func thumbnail(for info: ImageInfo) -> some View {
        Group {
            if let image = NSImage(contentsOf: info.url) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 108, height: 108)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
    }

    private func infoRow(label: String, value: String, selectable: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)
            if selectable {
                Text(value)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(value)
            } else {
                Text(value)
                    .font(.system(size: 12))
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 目标大小面板

    private func targetPanel(for item: BatchItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("目标大小")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("", selection: $model.targetMode) {
                    Text("指定大小").tag(TargetKind.absolute)
                    Text("原图增加").tag(TargetKind.increase)
                    Text("区间随机").tag(TargetKind.randomRange)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 270)
                .disabled(model.isExporting)
            }

            if model.targetMode == .randomRange {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("下限")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("输入数字", text: $model.targetInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 18, weight: .medium, design: .rounded))
                            .frame(width: 120)
                            .disabled(model.isExporting)
                            .onSubmit { model.export() }
                    }
                    Text("～")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("上限")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("输入数字", text: $model.targetUpperInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 18, weight: .medium, design: .rounded))
                            .frame(width: 120)
                            .disabled(model.isExporting)
                            .onSubmit { model.export() }
                    }

                    Picker("单位", selection: $model.targetUnit) {
                        ForEach(SizeUnit.allCases) { unit in
                            Text(unit.rawValue).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 110)
                    .disabled(model.isExporting)

                    if let text = model.targetBytesText {
                        Text(text)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else {
                        Text("请输入有效的区间（下限 ≤ 上限）")
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    TextField("输入数字", text: $model.targetInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 20, weight: .medium, design: .rounded))
                        .frame(width: 160)
                        .disabled(model.isExporting)
                        .onSubmit { model.export() }
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(model.targetInputIsValid ? Color.clear : Color.red.opacity(0.7), lineWidth: 1.5)
                        )

                    Picker("单位", selection: $model.targetUnit) {
                        ForEach(SizeUnit.allCases) { unit in
                            Text(unit.rawValue).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 110)
                    .disabled(model.isExporting)

                    if let text = model.targetBytesText {
                        Text(text)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("请输入大于 0 的数字")
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                    }
                }
            }

            HStack(spacing: 8) {
                Text("快捷档位")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                ForEach([1, 5, 10, 20], id: \.self) { mb in
                    Button("+\(mb)MB") {
                        model.targetMode = .increase
                        model.targetInput = "\(mb)"
                        model.targetUnit = .mb
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isExporting)
                }
                Spacer()
            }

            if let message = model.validationMessage(for: item.info) {
                Label {
                    Text(message)
                        .font(.system(size: 12))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
            } else if model.targetMode == .randomRange,
                      let upper = model.targetSpec?.upperBytes,
                      let lower = model.targetSpec?.bytes {
                HStack(spacing: 10) {
                    resultMetric(title: "随机输出范围", value: "\(ByteFormatter.human(lower)) ～ \(ByteFormatter.human(upper))")
                    Image(systemName: "dice.fill")
                        .foregroundStyle(.purple)
                    Text("每张图片在区间内随机取最终大小，体积精确达标；导出后会显示每张实际比例。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.purple.opacity(0.07))
                )
            } else if let bytes = model.targetBytes(for: item.info) {
                HStack(spacing: 10) {
                    resultMetric(title: "原图大小", value: ByteFormatter.human(item.info.fileSize))
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.secondary)
                    if model.targetMode == .randomRange, let upper = model.targetSpec?.upperBytes {
                        resultMetric(title: "输出大小（随机）", value: "\(ByteFormatter.human(bytes)) ～ \(ByteFormatter.human(upper))")
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(.green)
                        resultMetric(title: "追加填充", value: "\(ByteFormatter.human(bytes - item.info.fileSize)) ～ \(ByteFormatter.human(upper - item.info.fileSize))")
                    } else {
                        resultMetric(title: "输出大小", value: ByteFormatter.human(bytes))
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(.green)
                        resultMetric(title: "追加填充", value: ByteFormatter.human(bytes - item.info.fileSize))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("输出位置")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(model.defaultOutputURL(for: item.info).path)
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(model.defaultOutputURL(for: item.info).path)
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.07))
                )
            }

            Toggle(isOn: $model.overwriteExisting) {
                Text("输出文件已存在时覆盖它（默认不覆盖，避免误删）")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.checkbox)
            .disabled(model.isExporting)

            Divider()

            batchOverview
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    private func resultMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
        }
    }

    private var batchModeSummary: String {
        switch model.targetMode {
        case .increase:
            return "每张在原图基础上加 \(model.targetInput.isEmpty ? "-" : model.targetInput) \(model.targetUnit.rawValue)"
        case .randomRange:
            return "每张在 \(model.targetInput.isEmpty ? "-" : model.targetInput) ～ \(model.targetUpperInput.isEmpty ? "-" : model.targetUpperInput) \(model.targetUnit.rawValue) 之间随机"
        case .absolute:
            return "统一输出为 \(model.targetInput.isEmpty ? "-" : model.targetInput) \(model.targetUnit.rawValue)"
        }
    }

    private var batchOverview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("全部图片（\(model.items.count) 张）")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if model.items.count > 1 {
                    Text(batchModeSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(model.items) { item in
                let message = model.validationMessage(for: item.info)
                HStack(spacing: 8) {
                    Image(systemName: statusIcon(for: item.state))
                        .foregroundStyle(statusColor(for: item.state))
                        .frame(width: 16)
                    Text(item.info.url.lastPathComponent)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if let message {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 300, alignment: .trailing)
                            .help(message)
                    } else if model.targetMode == .randomRange, let picked = model.lastRandomTargets[item.info.url.standardizedFileURL] {
                        Text("随机 → \(ByteFormatter.detailed(picked))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if model.targetMode == .randomRange, let upper = model.targetSpec?.upperBytes, let lower = model.targetSpec?.bytes {
                        Text("\(ByteFormatter.human(item.info.fileSize)) → 随机 \(ByteFormatter.human(lower))～\(ByteFormatter.human(upper))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else if let bytes = model.targetBytes(for: item.info) {
                        Text("\(ByteFormatter.human(item.info.fileSize)) → \(ByteFormatter.human(bytes))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    if case .success(let result) = item.state {
                        Button {
                            model.revealInFinder(result.outputURL)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help("在访达中显示输出文件")
                    }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(item.id == model.selectedItemID ? Color.accentColor.opacity(0.10) : Color.clear)
                )
                .contentShape(Rectangle())
                .onTapGesture { model.selectedItemID = item.id }
            }
        }
    }

    private func statusIcon(for state: BatchItemState) -> String {
        switch state {
        case .pending: return "circle"
        case .waitingForTarget: return "minus.circle"
        case .processing: return "arrow.triangle.2.circlepath"
        case .success: return "checkmark.circle.fill"
        case .skipped: return "forward.circle"
        case .failure: return "xmark.octagon.fill"
        }
    }

    private func statusColor(for state: BatchItemState) -> Color {
        switch state {
        case .pending: return .secondary
        case .waitingForTarget: return .orange
        case .processing: return .accentColor
        case .success: return .green
        case .skipped: return .orange
        case .failure: return .red
        }
    }

    private func bannerView(_ banner: Banner) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: bannerIcon(banner.style))
                .foregroundStyle(bannerColor(banner.style))
            Text(banner.text)
                .font(.system(size: 12))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(bannerColor(banner.style).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(bannerColor(banner.style).opacity(0.30), lineWidth: 1)
        )
    }

    private func bannerIcon(_ style: BannerStyle) -> String {
        switch style {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    private func bannerColor(_ style: BannerStyle) -> Color {
        switch style {
        case .info: return .accentColor
        case .success: return .green
        case .warning: return .orange
        }
    }

    // MARK: - 底部导出栏

    private var exportBar: some View {
        HStack(spacing: 14) {
            if model.isExporting {
                ProgressView(value: model.exportProgress)
                    .frame(width: 180)
                Text(model.currentExportName.isEmpty ? "正在导出…" : "正在导出：\(model.currentExportName)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("取消") {
                    model.cancelExport()
                }
            } else {
                if let summary = model.lastSummary, !summary.succeeded.isEmpty {
                    Button {
                        model.revealAllOutputs()
                    } label: {
                        Label("在访达中显示输出（\(summary.succeeded.count)）", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(AppInfo.displayName) v\(AppInfo.versionString)")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                if model.items.count > 1 {
                    Text("批量模式：每张在原图所在文件夹生成「原文件名_快乐版」")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Button {
                    model.export()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text(model.exportButtonTitle)
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(!model.canExport)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 拖放遮罩

    @ViewBuilder
    private var dropOverlay: some View {
        if isRootDropTargeted {
            ZStack {
                Color.accentColor.opacity(0.12)
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.accentColor)
                    Text("松开鼠标，添加图片")
                        .font(.system(size: 16, weight: .semibold))
                    Text("支持 JPG / JPEG / PNG")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(30)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .shadow(radius: 12)
                )
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

struct FormatBadge: View {
    let format: ImageFormat

    var body: some View {
        Text(format.displayName)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(format == .png ? Color.blue.opacity(0.85) : Color.orange.opacity(0.9))
            )
    }
}

/// 左侧列表的单行。
struct ItemRow: View {
    let item: BatchItem
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.accentColor.opacity(0.12))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "photo")
                        .foregroundStyle(Color.accentColor)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.info.url.lastPathComponent)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text("\(item.info.pixelWidth)×\(item.info.pixelHeight)")
                    Text("·")
                    Text(ByteFormatter.human(item.info.fileSize))
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            Spacer()
            statusView
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(item.id == model.selectedItemID ? Color.accentColor.opacity(0.13) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(item.id == model.selectedItemID ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var statusView: some View {
        switch item.state {
        case .pending:
            Text("待处理")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        case .waitingForTarget:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .help("目标大小不适用，导出时会跳过")
        case .processing(let fraction):
            ProgressView(value: fraction)
                .frame(width: 42)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .skipped(let reason):
            Image(systemName: "forward.circle")
                .foregroundStyle(.orange)
                .help(reason)
        case .failure(let message):
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .help(message)
        }
    }
}
