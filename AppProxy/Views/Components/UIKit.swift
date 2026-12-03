import AppKit
import SwiftUI

/// 通用状态胶囊
struct StatusChip: View {
    enum Kind {
        case success, warning, danger, neutral, info

        var foreground: Color {
            switch self {
            case .success: return .green
            case .warning: return .orange
            case .danger: return .red
            case .neutral: return .secondary
            case .info: return .accentColor
            }
        }
    }

    let text: String
    var kind: Kind = .neutral

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(kind.foreground)
            .background(kind.foreground.opacity(0.14))
            .clipShape(Capsule())
    }
}

/// 设置页卡片容器
struct SettingsCard<Content: View>: View {
    var title: String?
    var subtitle: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

/// 引导步骤行
struct SetupStepRow: View {
    @ObservedObject private var language = LanguageStore.shared
    let index: Int
    let title: String
    let detail: String
    let done: Bool
    let active: Bool
    var actionTitle: String? = nil
    var actionBusy: Bool = false
    var actionBusyTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(done ? Color.green.opacity(0.18) : (active ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12)))
                    .frame(width: 28, height: 28)
                if done {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.green)
                } else {
                    Text("\(index)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                        .font(.body.weight(active ? .semibold : .regular))
                    if done {
                        StatusChip(text: language.text("overview.step.done"), kind: .success)
                    } else if active {
                        StatusChip(text: language.text("overview.step.current"), kind: .info)
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if active, let actionTitle, let action {
                    Button {
                        action()
                    } label: {
                        // 文案占位保持宽度，转圈叠在按钮上层，避免布局跳动
                        Text(actionTitle)
                            .opacity(actionBusy ? 0 : 1)
                            .overlay {
                                if actionBusy {
                                    ProgressView().controlSize(.small)
                                }
                            }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(actionBusy)
                    .help(actionBusy ? (actionBusyTitle ?? language.text("common.processing")) : "")
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .opacity(done && !active ? 0.85 : 1)
    }
}

/// 页面标题区
struct PageHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.title2.weight(.semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 品牌图标（与 AppIcon / Liquid Glass 半盾同一套素材）
struct BrandMark: View {
    var size: CGFloat = 28
    var cornerRadius: CGFloat? = nil

    var body: some View {
        Image("AppMark")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(
                cornerRadius: cornerRadius ?? size * 0.223,
                style: .continuous
            ))
            .accessibilityHidden(true)
    }
}

/// 在控件上层叠加载转圈，不改变布局、避免闪烁
struct BusyControlOverlay: ViewModifier {
    let isBusy: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isBusy ? 0.35 : 1)
            .overlay {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .disabled(isBusy)
            .animation(nil, value: isBusy)
    }
}

extension View {
    func busyOverlay(_ isBusy: Bool) -> some View {
        modifier(BusyControlOverlay(isBusy: isBusy))
    }
}

/// 菜单栏弹窗里的展示开关。
/// SwiftUI `Toggle` 每次弹出都会先落在关闭位置再动画到当前状态，看起来像开关在闪。
struct DisplaySwitch: NSViewRepresentable {
    var isOn: Bool
    var controlSize: NSControl.ControlSize = .regular

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSSwitch {
        let view = ClickThroughSwitch()
        view.controlSize = controlSize
        view.focusRingType = .none
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        view.setOn(isOn, animated: false)
        return view
    }

    func updateNSView(_ nsView: NSSwitch, context: Context) {
        if nsView.controlSize != controlSize {
            nsView.controlSize = controlSize
        }
        let animated = context.coordinator.settled && nsView.window != nil
        nsView.setOn(isOn, animated: animated)
        if nsView.window != nil {
            context.coordinator.settled = true
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NSSwitch,
        context: Context
    ) -> CGSize? {
        let size = nsView.fittingSize
        guard size.width > 1, size.height > 1 else {
            return controlSize == .small
                ? CGSize(width: 32, height: 18)
                : CGSize(width: 38, height: 22)
        }
        return size
    }

    final class Coordinator {
        var settled = false
    }
}

private final class ClickThroughSwitch: NSSwitch {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}

private extension NSSwitch {
    func setOn(_ isOn: Bool, animated: Bool) {
        let target: NSControl.StateValue = isOn ? .on : .off
        guard state != target else { return }
        if animated {
            state = target
            return
        }
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        state = target
        layer?.removeAllAnimations()
        NSAnimationContext.endGrouping()
    }
}

/// 让整行可点，同时标签按父视图给出的宽度排布，避免弹出时开关先居中再跳到右侧。
struct MenuBarRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// 关掉菜单栏弹窗窗口自身的尺寸动画，避免内容在打开时被挤一下。
struct PopoverWindowAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        Anchor(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.window?.animationBehavior = .none
    }

    private final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.animationBehavior = .none
        }
    }
}
