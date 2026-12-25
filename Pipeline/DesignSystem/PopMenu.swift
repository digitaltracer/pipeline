import SwiftUI
#if os(macOS)
import AppKit
#endif

private typealias DS = DesignSystem

/// One row of a `PopMenu`.
struct PopMenuItem: Identifiable {
    enum Mark {
        case none
        case dot(Color)
        /// Which part of a 0 to 1 scale the row covers.
        case range(ClosedRange<Double>)
    }

    enum Kind {
        case choice
        /// Ticks on and off without closing the menu.
        case toggle
        /// Opens another menu in place.
        case submenu
        /// Returns from that menu.
        case back
    }

    let title: String
    var kind: Kind = .choice
    var mark: Mark = .none
    /// Shown at the end of the row when it has no tick, such as a count.
    var detail = ""
    var isOn = false
    var startsGroup = false
    let action: () -> Void

    var id: String { title }
}

// MARK: - Button

/// Plain text with an arrow that opens a `PopMenu`; bold once something is chosen, with a cross when it can be cleared.
struct PopMenuButton: View {
    let title: String
    let label: String
    var isSet = false
    let isOpen: Bool
    var onClear: (() -> Void)?
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: DS.dense(15, mac: 13), weight: isSet ? .semibold : .medium))
                        .foregroundStyle(isSet || isOpen || isHovering ? DS.Colors.ink : DS.Colors.ink2)
                        .lineLimit(1)
                    if onClear == nil { Icon(.expand, size: 11).foregroundStyle(DS.Colors.ink3) }
                }
                .padding(.leading, 10)
                .padding(.trailing, onClear == nil ? 9 : 4)
                .frame(height: DS.dense(44, mac: 28))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(isSet ? title : "")
            if let onClear {
                Button(action: onClear) {
                    Icon(.close, size: 10)
                        .foregroundStyle(DS.Colors.ink3)
                        .frame(width: 22, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(label.lowercased())")
            }
        }
        .fixedSize()
        .background(isOpen || isHovering ? DS.Colors.hover : .clear, in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
        .onHover { isHovering = $0 }
    }
}

// MARK: - Placement

private struct PopMenuAnchors: PreferenceKey {
    static let defaultValue: [AnyHashable: Anchor<CGRect>] = [:]
    static func reduce(value: inout [AnyHashable: Anchor<CGRect>], nextValue: () -> [AnyHashable: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Marks the control a menu opens under.
    func popMenuAnchor<ID: Hashable>(_ id: ID) -> some View {
        anchorPreference(key: PopMenuAnchors.self, value: .bounds) { [AnyHashable(id): $0] }
    }

    /// Draws the open menu over this view, under the control marked with `anchor(id)`.
    func popMenu<ID: Hashable>(
        _ open: Binding<ID?>,
        anchor: @escaping (ID) -> ID = { $0 },
        items: @escaping (ID) -> [PopMenuItem]
    ) -> some View {
        modifier(PopMenuHost(open: open, anchor: anchor, items: items))
    }
}

private struct PopMenuHost<ID: Hashable>: ViewModifier {
    @Binding var open: ID?
    let anchor: (ID) -> ID
    let items: (ID) -> [PopMenuItem]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(PopMenuAnchors.self) { anchors in
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    if let open, let bounds = anchors[AnyHashable(anchor(open))].map({ proxy[$0] }) {
                        Color.clear
                            .contentShape(Rectangle())
                            .ignoresSafeArea()
                            .onTapGesture { self.open = nil }
                            .accessibilityHidden(true)
                        menu(open, under: bounds, in: proxy)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(DS.Motion.standard(0.16, reduceMotion: reduceMotion), value: open)
            }
        }
    }

    private func menu(_ id: ID, under bounds: CGRect, in proxy: GeometryProxy) -> some View {
        let isTrailing = bounds.midX > proxy.size.width / 2
        return PopMenuPanel(items: items(id), hostFrame: proxy.frame(in: .global), choose: choose, close: { open = nil })
            .id(id)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: isTrailing ? .topTrailing : .topLeading)))
            .padding(isTrailing ? .trailing : .leading, max(8, isTrailing ? proxy.size.width - bounds.maxX : bounds.minX))
            .frame(maxWidth: .infinity, alignment: isTrailing ? .trailing : .leading)
            .padding(.top, bounds.maxY + 5)
    }

    private func choose(_ item: PopMenuItem) {
        if item.kind == .choice { open = nil }
        item.action()
    }
}

// MARK: - Panel

private struct PopMenuPanel: View {
    let items: [PopMenuItem]
    /// Where the menu's page sits in the window; a click beyond it closes the menu.
    let hostFrame: CGRect
    let choose: (PopMenuItem) -> Void
    let close: () -> Void
    @State private var highlighted: String?
    #if os(macOS)
    @State private var monitor: Any?
    #endif

    private let shape = RoundedRectangle(cornerRadius: DS.dense(20, mac: 14), style: .continuous)

    var body: some View {
        VStack(spacing: 1) {
            ForEach(items) { item in
                if item.startsGroup { Hairline().padding(.horizontal, 10).padding(.vertical, 3) }
                row(item)
            }
        }
        .padding(DS.dense(6, mac: 5))
        .frame(minWidth: DS.dense(236, mac: 168))
        .fixedSize()
        .background {
            shape.fill(.ultraThinMaterial)
            shape.fill(DS.Colors.menu)
        }
        .overlay { shape.strokeBorder(DS.Colors.line, lineWidth: 1) }
        .shadow(color: .black.opacity(0.10), radius: 3, y: 2)
        .shadow(color: .black.opacity(0.28), radius: 20, y: 14)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        #if os(macOS)
        .onAppear(perform: startMonitor)
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        #endif
    }

    private func row(_ item: PopMenuItem) -> some View {
        Button { choose(item) } label: {
            HStack(spacing: DS.dense(12, mac: 10)) {
                if item.kind == .back { Icon(.back, size: DS.dense(14, mac: 11)).foregroundStyle(DS.Colors.ink3) }
                mark(item.mark)
                Text(item.title).fontWeight(isBold(item) ? .semibold : .regular)
                Spacer(minLength: DS.dense(24, mac: 20))
                end(item)
            }
            .font(.system(size: DS.dense(16, mac: 13)))
            .foregroundStyle(DS.Colors.ink)
            .lineLimit(1)
            .padding(.horizontal, DS.dense(14, mac: 10))
            .frame(maxWidth: .infinity, minHeight: DS.dense(44, mac: 32))
            .background(highlighted == item.id ? DS.Colors.hover : .clear, in: RoundedRectangle(cornerRadius: DS.dense(14, mac: 9), style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { highlighted = item.id } else if highlighted == item.id { highlighted = nil } }
        .accessibilityLabel(item.title)
        .accessibilityValue(item.isOn ? "" : item.detail)
        .accessibilityAddTraits(item.isOn ? .isSelected : [])
        .accessibilityIdentifier("menu-\(item.title)")
    }

    private func isBold(_ item: PopMenuItem) -> Bool {
        item.kind == .back || (item.kind == .choice && item.isOn)
    }

    @ViewBuilder
    private func mark(_ mark: PopMenuItem.Mark) -> some View {
        switch mark {
        case .none:
            EmptyView()
        case .dot(let color):
            Circle().fill(color).frame(width: 8, height: 8)
        case .range(let range):
            Capsule().fill(DS.Colors.line2)
                .overlay(alignment: .leading) {
                    Capsule().fill(DS.Colors.ink)
                        .frame(width: 30 * (range.upperBound - range.lowerBound))
                        .offset(x: 30 * range.lowerBound)
                }
                .frame(width: 30, height: 4)
        }
    }

    @ViewBuilder
    private func end(_ item: PopMenuItem) -> some View {
        if item.isOn {
            Icon(.check, size: DS.dense(16, mac: 13))
        } else {
            HStack(spacing: 4) {
                Text(item.detail).monospacedDigit()
                if item.kind == .submenu { Icon(.forward, size: DS.dense(13, mac: 11)) }
            }
            .foregroundStyle(DS.Colors.ink3)
        }
    }

    #if os(macOS)
    /// Arrow keys, Return and Escape, and a click in another part of the window.
    private func startMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            if event.type == .leftMouseDown {
                let height = event.window?.contentView?.bounds.height ?? 0
                let point = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
                if !hostFrame.contains(point) { close() }
                return event
            }
            switch event.keyCode {
            case 53: close()
            case 125: move(1)
            case 126: move(-1)
            case 36, 49, 76:
                guard let item = items.first(where: { $0.id == highlighted }) else { return event }
                choose(item)
            default: return event
            }
            return nil
        }
    }

    private func move(_ step: Int) {
        guard let index = items.firstIndex(where: { $0.id == highlighted }) else {
            highlighted = step > 0 ? items.first?.id : items.last?.id
            return
        }
        highlighted = items[(index + step + items.count) % items.count].id
    }
    #endif
}
