// 整屏就是一只钟。双击换明暗，长按换历法；iOS 与 macOS 同一份代码。

import SwiftUI

/// 用户的两个选择，记在这台设备上。
@Observable
final class Choices {
    /// 没选过明暗就是 nil，跟随系统。
    private(set) var dark = UserDefaults.standard.object(forKey: "dark") as? Bool
    private(set) var era = UserDefaults.standard.string(forKey: "era").flatMap(Era.init) ?? .jus
    /// 此刻实际是不是暗的，由界面报上来。
    var showingDark = true

    func switchLook() {
        dark = !showingDark
        UserDefaults.standard.set(dark, forKey: "dark")
    }

    func switchEra() {
        era = era.other
        UserDefaults.standard.set(era.rawValue, forKey: "era")
    }
}

@main
struct ChronosApp: App {
    @State private var choices = Choices()

    var body: some Scene {
        #if os(macOS)
        Window("Chronos", id: "main") {
            ClockView(choices: choices).frame(minWidth: 320, minHeight: 200)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 540)
        .commands {
            // 手势在 Mac 上不容易发现，“显示”菜单里也放一份；全屏由系统自带
            CommandGroup(before: .toolbar) {
                Button("Switch Light or Dark") { choices.switchLook() }.keyboardShortcut("d")
                Button("Switch JUS or Local Time") { choices.switchEra() }.keyboardShortcut("j")
                Divider()
            }
        }
        #else
        WindowGroup {
            ClockView(choices: choices)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }   // 钟开着就不熄屏
        }
        #endif
    }
}

struct ClockView: View {
    let choices: Choices
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { room in
            let look = CardLook(width: min(room.size.width * 0.114, room.size.height * 0.46), dark: scheme == .dark)
            TimelineView(.periodic(from: Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down)), by: 1)) { tick in
                let now = choices.era == .jus ? Moment.jus(tick.date) : .local(tick.date)
                ZStack(alignment: .topTrailing) {
                    clock(now, look)
                    Text(now.dateText)
                        .font(.custom("Helvetica Neue", size: 17, relativeTo: .body).monospacedDigit())
                        .foregroundStyle(look.quiet)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier("date")
                }
            }
            .background { look.page.ignoresSafeArea() }
        }
        .contentShape(.rect)
        #if os(macOS)
        .overlay { Clicks(double: choices.switchLook, hold: choices.switchEra).ignoresSafeArea().accessibilityHidden(true) }
        #else
        .onTapGesture(count: 2) { choices.switchLook() }
        .onLongPressGesture(minimumDuration: 0.5) { choices.switchEra() }
        #endif
        .sensoryFeedback(.impact, trigger: choices.era)
        .preferredColorScheme(choices.dark.map { $0 ? .dark : .light })
        .onChange(of: scheme, initial: true) { choices.showingDark = scheme == .dark }
    }

    private func clock(_ now: Moment, _ look: CardLook) -> some View {
        HStack(spacing: look.width * 0.26) {
            ForEach(Array(now.pairs.enumerated()), id: \.offset) { i, pair in
                if i > 0 { colon(look) }
                HStack(spacing: look.width * 0.08) {
                    FlipCard(digit: pair.first!, look: look)
                    FlipCard(digit: pair.last!, look: look)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now.timeText)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("clock")
        .accessibilityAction(named: "Switch Light or Dark") { choices.switchLook() }
        .accessibilityAction(named: "Switch JUS or Local Time") { choices.switchEra() }
    }

    private func colon(_ look: CardLook) -> some View {
        VStack(spacing: look.width * 0.32) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: look.width * 0.0325)
                    .fill(look.digit)
                    .frame(width: look.width * 0.13, height: look.width * 0.13)
            }
        }
    }
}

#if os(macOS)
/// Mac 上直接听鼠标：界面测试里 SwiftUI 的双击手势没有触发，窗口在后台时长按也收不到。
private struct Clicks: NSViewRepresentable {
    let double, hold: () -> Void

    func makeNSView(context: Context) -> Pad { Pad(double: double, hold: hold) }
    func updateNSView(_ pad: Pad, context: Context) {}

    final class Pad: NSView {
        private let double, hold: () -> Void
        private var holding: Task<Void, Never>?

        init(double: @escaping () -> Void, hold: @escaping () -> Void) {
            self.double = double
            self.hold = hold
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        /// 窗口不在前台时，第一次点击也算数。
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            holding?.cancel()
            if event.clickCount == 2 { return double() }
            guard event.clickCount == 1 else { return }
            holding = Task {
                try? await Task.sleep(for: .seconds(0.5))
                if !Task.isCancelled { hold() }
            }
        }

        override func mouseDragged(with event: NSEvent) {
            if hypot(event.deltaX, event.deltaY) > 3 { holding?.cancel() }
        }

        override func mouseUp(with event: NSEvent) { holding?.cancel() }
    }
}
#endif
