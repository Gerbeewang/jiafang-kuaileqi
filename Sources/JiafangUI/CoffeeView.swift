import AppKit
import JiafangCore
import SwiftUI

/// 「请作者喝咖啡」弹窗：微信支付 / 支付宝收款码，可直接扫码。
public struct CoffeeView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selected: CoffeePlatform = .wechat

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            // 标题区
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.86, green: 0.24, blue: 0.20), Color(red: 0.66, green: 0.12, blue: 0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 42, height: 42)
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("请作者喝杯咖啡")
                        .font(.system(size: 17, weight: .semibold))
                    Text("如果它帮你省了时间，欢迎扫码支持一下，金额随意 ☕️")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            // 支付方式切换
            HStack(spacing: 10) {
                ForEach(CoffeePlatform.allCases) { platform in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { selected = platform }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: platform.iconName)
                            Text(platform.title)
                        }
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected == platform ? platform.tint.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected == platform ? platform.tint.opacity(0.6) : Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
                        )
                        .foregroundStyle(selected == platform ? platform.tint : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("coffee-\(platform.rawValue)")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            // 收款码
            VStack(spacing: 10) {
                if let image = selected.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 380, maxHeight: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                } else {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .frame(width: 260, height: 300)
                        .overlay(
                            Text("收款码图片缺失")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        )
                }
                Text(selected.caption)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)

            Divider()

            HStack {
                Text("收款人：Gerbee · 纯属自愿，感谢支持")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("关闭") { model.showCoffee = false }
                    .keyboardShortcut(.cancelAction)
                Button("好的") { model.showCoffee = false }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 520)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

public enum CoffeePlatform: String, CaseIterable, Identifiable {
    case wechat
    case alipay

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wechat: return "微信支付"
        case .alipay: return "支付宝"
        }
    }

    public var iconName: String {
        switch self {
        case .wechat: return "message.fill"
        case .alipay: return "a.circle.fill"
        }
    }

    public var tint: Color {
        switch self {
        case .wechat: return Color(red: 0.05, green: 0.70, blue: 0.28)
        case .alipay: return Color(red: 0.10, green: 0.58, blue: 0.98)
        }
    }

    public var caption: String {
        switch self {
        case .wechat: return "打开微信「扫一扫」，扫描上方收款码即可"
        case .alipay: return "打开支付宝「扫一扫」，扫描上方收款码即可"
        }
    }

    public var image: NSImage? {
        switch self {
        case .wechat: return UIResources.wechatPayImage
        case .alipay: return UIResources.alipayImage
        }
    }
}
