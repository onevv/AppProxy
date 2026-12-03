import AppKit
import SwiftUI

/// 主窗口：自定义侧栏 + 内容区（避免 NavigationSplitView 在部分页面把菜单顶到红绿灯下）
struct MainWindowView: View {
    @ObservedObject var systemExtensionManager: SystemExtensionManager
    @ObservedObject var proxyManager: ProxyManager
    @ObservedObject var configStore: ConfigStore
    @ObservedObject var systemProxyMonitor: SystemProxyMonitor
    @ObservedObject var upstreamHealth: UpstreamHealthMonitor
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject private var appearance = AppearanceStore.shared

    @State private var section: AppSection = .overview
    @State private var logRefreshTask: Task<Void, Never>?

    private static let repositoryURL = "https://github.com/onevv/AppProxy"
    private static let issuesURL = "https://github.com/onevv/AppProxy/issues"

    enum AppSection: String, CaseIterable, Identifiable, Hashable {
        case overview
        case rules
        case proxy
        case extensionManage
        case logs

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .overview: return "square.grid.2x2"
            case .rules: return "app.badge.checkmark"
            case .proxy: return "network"
            case .logs: return "list.bullet.rectangle"
            case .extensionManage: return "puzzlepiece.extension"
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)
                .frame(maxHeight: .infinity, alignment: .top)

            Divider()

            VStack(spacing: 0) {
                topBar
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 640)
        .background(MainWindowHeightFitter(preferredHeight: 860))
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, language.locale)
        .preferredColorScheme(appearance.preference.colorScheme)
        .background(WindowAppearanceAnchor(appearance: appearance.preference.nsAppearance))
        .onChange(of: language.preference) { _ in
            refreshLocalizedStatus()
        }
        .task {
            await proxyManager.loadOrCreateManager()
            systemExtensionManager.refreshVersionInfo()
            startLogPolling()
            if systemExtensionManager.versionInfo.needsUpdate {
                section = .overview
            }
        }
        .onDisappear {
            logRefreshTask?.cancel()
            logRefreshTask = nil
        }
        .onAppear {
            applyPendingSection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .appProxyOpenMainWindow)) { _ in
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
            applyPendingSection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .appProxyFocusSection)) { _ in
            applyPendingSection()
        }
    }

    private func applyPendingSection() {
        guard let raw = AppNavigation.pendingSection,
              let next = AppSection(rawValue: raw) else { return }
        section = next
        AppNavigation.pendingSection = nil
    }

    // MARK: - Top bar（右侧内容区，不再依赖 NavigationSplitView toolbar）

    private var topBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    Toggle(isOn: Binding(
                        get: { proxyManager.status == .enabled && proxyManager.isSessionConnected },
                        set: { enabled in
                            Task {
                                if enabled {
                                    systemProxyMonitor.refresh()
                                    await proxyManager.enableProxy(with: makeRuntimeConfig())
                                } else {
                                    await proxyManager.disableProxy()
                                }
                            }
                        }
                    )) {
                        Text(language.text("topbar.proxy"))
                            .font(.callout)
                    }
                    .toggleStyle(.switch)
                    .busyOverlay(proxyManager.isBusy || proxyManager.isQuitting)
                    .help(proxyManager.isBusy
                          ? (proxyManager.busyMessage.isEmpty ? language.text("common.processing") : proxyManager.busyMessage)
                          : (proxyManager.blockMessage ?? language.text("topbar.proxy.help")))

                    if let message = proxyManager.blockMessage, !proxyManager.isBusy {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 420, alignment: .trailing)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 预留红绿灯 / 标题栏高度，避免菜单顶到窗口控件下
            Color.clear
                .frame(height: 28)
                .padding(.top, 8)

            HStack(spacing: 10) {
                BrandMark(size: 32)
                Text("AppProxy")
                    .font(.title3.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)

            VStack(spacing: 4) {
                ForEach(AppSection.allCases) { item in
                    sidebarButton(item)
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            Divider()

            sidebarFooter
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.66))
    }

    private var sidebarFooter: some View {
        HStack(spacing: 12) {
            Button {
                openLink(Self.issuesURL)
            } label: {
                HStack(spacing: 5) {
                    GitHubIssueMark()
                        .frame(width: 12, height: 12)
                    Text(language.text("sidebar.feedback"))
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
            .help(language.text("sidebar.feedback.help"))

            Spacer(minLength: 8)

            if let appVersion {
                Button {
                    openLink(Self.repositoryURL)
                } label: {
                    HStack(spacing: 5) {
                        GitHubMark()
                            .frame(width: 12, height: 12)
                        Text(appVersion)
                            .font(.caption.monospacedDigit())
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .help(language.text("sidebar.version.help"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    private var appVersion: String? {
        guard let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !short.isEmpty else { return nil }
        return "v\(short)"
    }

    private func openLink(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    private func sidebarButton(_ item: AppSection) -> some View {
        Button {
            section = item
        } label: {
            Label(sectionTitle(item), systemImage: item.symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(section == item ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .foregroundStyle(section == item ? Color.accentColor : Color.primary)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        switch section {
        case .overview:
            OverviewView(
                systemExtensionManager: systemExtensionManager,
                proxyManager: proxyManager,
                configStore: configStore,
                systemProxyMonitor: systemProxyMonitor,
                upstreamHealth: upstreamHealth,
                onOpenRulesPage: { section = .rules },
                onOpenProxyPage: { section = .proxy }
            )
        case .rules:
            ScrollView {
                RuleListView(configStore: configStore) {
                    Task { await syncConfigToExtension() }
                }
                .padding(24)
            }
        case .proxy:
            ScrollView {
                ProxySettingsView(
                    configStore: configStore,
                    systemProxyMonitor: systemProxyMonitor
                ) {
                    Task { await syncConfigToExtension() }
                }
                .padding(24)
            }
        case .logs:
            ConnectionLogView(proxyManager: proxyManager)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .extensionManage:
            ExtensionManageView(
                systemExtensionManager: systemExtensionManager,
                proxyManager: proxyManager
            )
        }
    }

    // MARK: - Shared

    private func sectionTitle(_ item: AppSection) -> String {
        switch item {
        case .overview: return language.text("nav.overview")
        case .rules: return language.text("nav.rules")
        case .proxy: return language.text("nav.proxy")
        case .logs: return language.text("nav.logs")
        case .extensionManage: return language.text("nav.extension")
        }
    }

    private func refreshLocalizedStatus() {
        systemExtensionManager.refreshVersionInfo()
        systemProxyMonitor.refresh()
        Task {
            await upstreamHealth.check(makeRuntimeConfig().activeProxy)
        }
    }

    private func makeRuntimeConfig() -> AppConfig {
        configStore.runtimeConfig(systemProxy: systemProxyMonitor.currentProxy)
    }

    private func syncConfigToExtension() async {
        let runtime = makeRuntimeConfig()
        if proxyManager.isSessionConnected || proxyManager.status == .enabled {
            await proxyManager.pushConfig(runtime)
        }
    }

    private func startLogPolling() {
        logRefreshTask?.cancel()
        logRefreshTask = Task {
            while !Task.isCancelled {
                await proxyManager.fetchLogs()
                proxyManager.refreshSessionStatus()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}

private extension View {
    /// 链接触发区使用手型光标。
    func pointingHandCursor() -> some View {
        onHover { inside in
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }
}

/// GitHub Issue 图标：圆环加中心点，对应「反馈」入口。
private struct GitHubIssueMark: View {
    var body: some View {
        GitHubIssueShape()
            .fill(.foreground, style: FillStyle(eoFill: true))
            .accessibilityLabel("GitHub Issue")
    }
}

private struct GitHubIssueShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 16
        let origin = CGPoint(
            x: rect.midX - 8 * scale,
            y: rect.midY - 8 * scale
        )
        func box(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat) -> CGRect {
            CGRect(x: origin.x + x * scale, y: origin.y + y * scale, width: side * scale, height: side * scale)
        }
        var path = Path()
        path.addEllipse(in: box(0, 0, 16))
        path.addEllipse(in: box(1.5, 1.5, 13))
        path.addEllipse(in: box(6.5, 6.5, 3))
        return path
    }
}

/// GitHub 标记，颜色跟随当前文字色。
private struct GitHubMark: View {
    var body: some View {
        GitHubMarkShape()
            .fill(.foreground)
            .accessibilityLabel("GitHub")
    }
}

private struct GitHubMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        GitHubMarkPath.path(in: rect)
    }
}

private enum GitHubMarkPath {
    private static let data = "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"

    static func path(in rect: CGRect) -> Path {
        let viewBox: CGFloat = 24
        let scale = min(rect.width, rect.height) / viewBox
        let origin = CGPoint(
            x: rect.midX - viewBox * scale / 2,
            y: rect.midY - viewBox * scale / 2
        )
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }

        var path = Path()
        var cursor = CGPoint.zero
        for command in commands(data) {
            let numbers = command.numbers
            switch command.op {
            case "M":
                guard numbers.count >= 2 else { continue }
                cursor = CGPoint(x: numbers[0], y: numbers[1])
                path.move(to: point(cursor.x, cursor.y))
            case "C":
                strideCurves(numbers, absolute: true, cursor: &cursor, path: &path, point: point)
            case "c":
                strideCurves(numbers, absolute: false, cursor: &cursor, path: &path, point: point)
            case "Z", "z":
                path.closeSubpath()
            default:
                break
            }
        }
        path.closeSubpath()
        return path
    }

    private static func strideCurves(
        _ numbers: [CGFloat],
        absolute: Bool,
        cursor: inout CGPoint,
        path: inout Path,
        point: (CGFloat, CGFloat) -> CGPoint
    ) {
        var index = 0
        while index + 5 < numbers.count {
            let x1 = absolute ? numbers[index] : cursor.x + numbers[index]
            let y1 = absolute ? numbers[index + 1] : cursor.y + numbers[index + 1]
            let x2 = absolute ? numbers[index + 2] : cursor.x + numbers[index + 2]
            let y2 = absolute ? numbers[index + 3] : cursor.y + numbers[index + 3]
            let x = absolute ? numbers[index + 4] : cursor.x + numbers[index + 4]
            let y = absolute ? numbers[index + 5] : cursor.y + numbers[index + 5]
            path.addCurve(to: point(x, y), control1: point(x1, y1), control2: point(x2, y2))
            cursor = CGPoint(x: x, y: y)
            index += 6
        }
    }

    private struct Command {
        var op: Character
        var numbers: [CGFloat]
    }

    private static func commands(_ source: String) -> [Command] {
        var result: [Command] = []
        var op: Character = " "
        var buffer = ""
        func flush() {
            guard op != " " else { return }
            result.append(Command(op: op, numbers: numbers(in: buffer)))
        }
        for character in source {
            if "MmCcZz".contains(character) {
                flush()
                op = character
                buffer = ""
            } else {
                buffer.append(character)
            }
        }
        flush()
        return result
    }

    private static func numbers(in source: String) -> [CGFloat] {
        var values: [CGFloat] = []
        var index = source.startIndex
        while index < source.endIndex {
            while index < source.endIndex, source[index] == " " || source[index] == "," {
                index = source.index(after: index)
            }
            if index == source.endIndex { break }
            let start = index
            if source[index] == "+" || source[index] == "-" {
                index = source.index(after: index)
            }
            var sawDot = false
            var sawDigit = false
            while index < source.endIndex {
                let character = source[index]
                if character.isNumber {
                    sawDigit = true
                    index = source.index(after: index)
                } else if character == ".", !sawDot {
                    sawDot = true
                    index = source.index(after: index)
                } else {
                    break
                }
            }
            if sawDigit || sawDot, let value = Double(source[start..<index]) {
                values.append(CGFloat(value))
            } else if index == start {
                index = source.index(after: index)
            }
        }
        return values
    }
}

/// 若上次把主窗口拉得过高，打开时收回到合适高度。用户之后改矮的尺寸会保留。
private struct MainWindowHeightFitter: NSViewRepresentable {
    var preferredHeight: CGFloat

    func makeNSView(context: Context) -> NSView {
        HeightFitAnchor(preferredHeight: preferredHeight)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let anchor = nsView as? HeightFitAnchor else { return }
        anchor.preferredHeight = preferredHeight
        anchor.applyIfNeeded()
    }

    private final class HeightFitAnchor: NSView {
        var preferredHeight: CGFloat
        private var didApply = false

        init(preferredHeight: CGFloat) {
            self.preferredHeight = preferredHeight
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            self.preferredHeight = 860
            super.init(coder: coder)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyIfNeeded()
        }

        func applyIfNeeded() {
            guard !didApply, window != nil else { return }
            didApply = true
            DispatchQueue.main.async { [weak self] in
                self?.resize()
            }
        }

        private func resize() {
            guard let window, let screen = window.screen ?? NSScreen.main else { return }
            let visible = screen.visibleFrame
            let target = min(preferredHeight, visible.height - 28)
            var frame = window.frame
            // 只把上次拉得过高的窗口收回来，不再把用户改矮的窗口重新撑高
            guard frame.height > target + 12 else { return }

            let shrink = frame.height - target
            frame.size.height = target
            frame.origin.y += shrink
            if frame.maxY > visible.maxY {
                frame.origin.y -= frame.maxY - visible.maxY
            }
            if frame.minY < visible.minY {
                frame.origin.y = visible.minY
            }
            window.setFrame(frame, display: true, animate: false)
        }
    }
}
