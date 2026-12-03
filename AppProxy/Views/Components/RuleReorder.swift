import AppKit
import SwiftUI

/// 列表内拖拽排序。
/// 不用系统 onDrag：macOS 会把透明手柄截成一块发黑的拖影。
/// 当前行跟着指针浮起，越过相邻行中线就换位。
struct ReorderableRuleList<Row: View, Separator: View>: View {
    let rules: [ProxyRule]
    /// 超过这个数量才滚动。nil 表示列表本身不滚动。
    var scrollAfter: Int? = nil
    var onCommit: ([UUID]) -> Void
    @ViewBuilder var row: (ProxyRule) -> Row
    /// 行与行之间的分隔线。不放进行内容，拖动时不会被浮层包进去。
    @ViewBuilder var separator: () -> Separator

    @State private var session = RuleReorderSession()
    @State private var order: [UUID] = []
    @State private var draggingID: UUID?
    @State private var liftY: CGFloat = 0
    @State private var layoutMidY: CGFloat = 0
    @State private var grabOffset: CGFloat = 0
    @State private var frames: [UUID: CGRect] = [:]
    @State private var didChange = false

    var body: some View {
        let _ = bindSession()
        let stack = VStack(spacing: 0) {
            ForEach(Array(displayedRules.enumerated()), id: \.element.id) { index, rule in
                let isDragging = draggingID == rule.id
                let isLast = index == displayedRules.count - 1
                VStack(spacing: 0) {
                    row(rule)
                        .background {
                            if isDragging {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                                    )
                            }
                        }
                        .compositingGroup()
                        .shadow(
                            color: isDragging ? Color.black.opacity(0.28) : .clear,
                            radius: isDragging ? 12 : 0,
                            y: isDragging ? 4 : 0
                        )
                        .offset(y: isDragging ? liftY - layoutMidY : 0)
                        .zIndex(isDragging ? 1 : 0)

                    if !isLast {
                        separator()
                    }
                }
                .background(frameReader(rule.id))
                .zIndex(isDragging ? 1 : 0)
                .animation(isDragging ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: order)
                .transaction { txn in
                    if isDragging {
                        txn.animation = nil
                        txn.disablesAnimations = true
                    }
                }
            }
        }
        .coordinateSpace(name: "ruleList")
        .onPreferenceChange(RuleFramePreference.self) { newFrames in
            guard session.draggingID == nil else { return }
            session.frames = newFrames
            if frames != newFrames {
                frames = newFrames
            }
        }
        .environment(\.ruleReorderSession, session)

        if let scrollAfter, rules.count > scrollAfter {
            ScrollView {
                stack
            }
            .frame(height: scrollHeight(slots: scrollAfter))
        } else {
            stack
        }
    }

    private var displayedRules: [ProxyRule] {
        guard draggingID != nil else { return rules }
        let map = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, $0) })
        let ordered = order.compactMap { map[$0] }
        return ordered.count == rules.count ? ordered : rules
    }

    private func scrollHeight(slots: Int) -> CGFloat {
        let stride = frames.values.map(\.height).max() ?? 48
        return stride * CGFloat(slots)
    }

    private func frameReader(_ id: UUID) -> some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: RuleFramePreference.self,
                value: [id: geo.frame(in: .named("ruleList"))]
            )
        }
    }

    private func bindSession() {
        session.onChanged = { id, value in
            handleChanged(id: id, value: value)
        }
        session.onEnded = {
            handleEnded()
        }
    }

    private func handleChanged(id: UUID, value: DragGesture.Value) {
        if draggingID != id {
            guard draggingID == nil, let frame = session.frames[id] else { return }
            session.draggingID = id
            draggingID = id
            order = rules.map(\.id)
            layoutMidY = frame.midY
            grabOffset = value.startLocation.y - frame.midY
            didChange = false
        }
        liftY = value.location.y - grabOffset
        shiftToFollowCursor()
    }

    private func shiftToFollowCursor() {
        guard let id = draggingID else { return }
        var local = session.frames
        var newOrder = order
        var midY = layoutMidY
        var swaps = 0
        while swaps < rules.count {
            guard let from = newOrder.firstIndex(of: id), let dragFrame = local[id] else { break }
            if liftY > midY {
                let next = from + 1
                guard next < newOrder.count, let nextFrame = local[newOrder[next]], liftY > nextFrame.midY else { break }
                let nextID = newOrder[next]
                newOrder.swapAt(from, next)
                local[id] = nextFrame
                local[nextID] = dragFrame
                midY = nextFrame.midY
            } else {
                let prev = from - 1
                guard prev >= 0, let prevFrame = local[newOrder[prev]], liftY < prevFrame.midY else { break }
                let prevID = newOrder[prev]
                newOrder.swapAt(from, prev)
                local[id] = prevFrame
                local[prevID] = dragFrame
                midY = prevFrame.midY
            }
            swaps += 1
        }
        guard swaps > 0 else { return }
        session.frames = local
        didChange = true
        // 中线和顺序一起改。被拖的那一行关掉动画，所以它留在指针下，旁边的行再让位。
        layoutMidY = midY
        order = newOrder
    }

    private func handleEnded() {
        let committed = order
        let changed = didChange
        session.draggingID = nil
        didChange = false
        order = []
        if changed {
            onCommit(committed)
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            draggingID = nil
            liftY = 0
        }
    }
}

struct RuleDragHandle: View {
    let ruleID: UUID
    var helpText: String
    @Environment(\.ruleReorderSession) private var session

    private var isDragging: Bool {
        session?.draggingID == ruleID
    }

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isDragging ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .frame(width: 22, height: 28)
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            .highPriorityGesture(drag)
            .help(helpText)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("ruleList"))
            .onChanged { session?.onChanged(ruleID, $0) }
            .onEnded { _ in session?.onEnded() }
    }
}

extension View {
    /// 手柄以外的区域也可以拖来排序。
    func ruleDragSource(_ ruleID: UUID) -> some View {
        modifier(RuleDragSourceModifier(ruleID: ruleID))
    }
}

private struct RuleDragSourceModifier: ViewModifier {
    let ruleID: UUID
    @Environment(\.ruleReorderSession) private var session

    func body(content: Content) -> some View {
        content.highPriorityGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("ruleList"))
                .onChanged { session?.onChanged(ruleID, $0) }
                .onEnded { _ in session?.onEnded() }
        )
    }
}

private final class RuleReorderSession {
    var draggingID: UUID?
    var frames: [UUID: CGRect] = [:]
    var onChanged: (UUID, DragGesture.Value) -> Void = { _, _ in }
    var onEnded: () -> Void = {}
}

private struct RuleReorderSessionKey: EnvironmentKey {
    static let defaultValue: RuleReorderSession? = nil
}

private extension EnvironmentValues {
    var ruleReorderSession: RuleReorderSession? {
        get { self[RuleReorderSessionKey.self] }
        set { self[RuleReorderSessionKey.self] = newValue }
    }
}

private struct RuleFramePreference: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}
