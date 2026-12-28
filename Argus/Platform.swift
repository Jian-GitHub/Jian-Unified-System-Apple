// iPhone 与 Mac 不一样的地方都收在这里，别的文件不必分平台写两遍。
// Mac 上没有的修饰（键盘的样子、标题的大小……）给一个什么也不做的同名替身。

import SwiftUI

#if os(iOS)
import UIKit

enum Device {
    static var name: String { UIDevice.current.name }
    /// 例如 iPhone18,1。
    static var model: String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
    static func copy(_ text: String, secret: Bool) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: secret ? [.expirationDate: Date.now + 600] : [:])
    }
}

extension Color {
    init(_ light: UInt32, _ dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let v = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
}

/// 卡片一行放几张、点得到的地方多高、图最高多少。
enum Room {
    static let card: CGFloat = 158, tap: CGFloat = 44, graph: CGFloat = 460, globe: CGFloat = 340
    /// 几排选择叠着放还是并着放。
    static let bars = AnyLayout(VStackLayout(spacing: 10))
    static let glass = AnyShapeStyle(.regularMaterial)
}

extension View {
    /// 整张卡片或整行都点得到的按钮与链接。
    func pressable() -> some View { buttonStyle(.plain) }
    /// 菜单的样子由标签自己画。
    func bareMenu() -> some View { self }
    /// 弹出来的表单有多大。
    func sheetSize(_ title: String) -> some View { self }
    func wheelDate() -> some View { datePickerStyle(.wheel) }
}

/// 横着拖才转地球，竖着划仍归页面滚动；两指放大，点一下选国家。
struct Hand: UIViewRepresentable {
    var pan: (CGPoint, Bool) -> Void
    var pinch: (CGFloat) -> Void
    var tap: (CGPoint, CGSize) -> Void

    func makeCoordinator() -> Grip { Grip() }
    func makeUIView(context: Context) -> UIView {
        let v = UIView(), c = context.coordinator
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Grip.panned))
        pan.maximumNumberOfTouches = 1
        pan.delegate = c
        v.addGestureRecognizer(pan)
        v.addGestureRecognizer(UIPinchGestureRecognizer(target: c, action: #selector(Grip.pinched)))
        v.addGestureRecognizer(UITapGestureRecognizer(target: c, action: #selector(Grip.tapped)))
        return v
    }
    func updateUIView(_: UIView, context: Context) { context.coordinator.hand = self }

    final class Grip: NSObject, UIGestureRecognizerDelegate {
        var hand: Hand?

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let g = g as? UIPanGestureRecognizer else { return true }
            let v = g.velocity(in: g.view)
            return abs(v.x) > abs(v.y)
        }
        @objc func panned(_ g: UIPanGestureRecognizer) {
            hand?.pan(g.translation(in: g.view), [.ended, .cancelled, .failed].contains(g.state))
            g.setTranslation(.zero, in: g.view)
        }
        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            hand?.pinch(g.scale)
            g.scale = 1
        }
        @objc func tapped(_ g: UITapGestureRecognizer) { hand?.tap(g.location(in: g.view), g.view?.bounds.size ?? .zero) }
    }
}

#else
import AppKit

enum Device {
    static var name: String { Foundation.Host.current().localizedName ?? "Mac" }
    /// 例如 Mac16,1。
    static var model: String {
        var n = 0
        sysctlbyname("hw.model", nil, &n, nil, 0)
        var s = [UInt8](repeating: 0, count: n)
        sysctlbyname("hw.model", &s, &n, nil, 0)
        return String(decoding: s.prefix { $0 != 0 }, as: UTF8.self)
    }
    /// 有钥匙的那种：剪贴板工具不会记下它，十分钟后若还在，就清掉。
    static func copy(_ text: String, secret: Bool) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        guard secret else { return }
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        let mine = board.changeCount
        Task {
            try? await Task.sleep(for: .seconds(600))
            if board.changeCount == mine { board.clearContents() }
        }
    }
}

extension Color {
    init(_ light: UInt32, _ dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { look in
            let v = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
}

enum Room {
    static let card: CGFloat = 190, tap: CGFloat = 28, graph: CGFloat = 560, globe: CGFloat = 440
    static let bars = AnyLayout(HStackLayout(spacing: 16))
    /// 系统的材质在 Mac 的窗口里偏灰，盖住了底下的光；换成一层半透明的白。
    static let glass = AnyShapeStyle(Color(nsColor: NSColor(name: nil) { look in
        NSColor.white.withAlphaComponent(look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.075 : 0.62)
    }))
}

/// 指针移上去颜色深一点，按下去再深一点。
private struct Pressable: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.primary.opacity(c.isPressed ? 0.09 : over ? 0.045 : 0)).allowsHitTesting(false) }
            .onHover { over = $0 }
    }
}

extension View {
    func pressable() -> some View { buttonStyle(Pressable()) }
    func bareMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize() }
    /// Mac 的表单没有导航栏，标题写在最上面；高度跟着内容，太长才滚。
    func sheetSize(_ title: String) -> some View {
        formStyle(.grouped)
            .safeAreaInset(edge: .top, spacing: 0) {
                Text(title).font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 4)
            }
            .frame(width: 480)
            .frame(minHeight: 200, maxHeight: 640)
            .fixedSize(horizontal: false, vertical: true)
    }
    func wheelDate() -> some View { datePickerStyle(.graphical) }

    func keyboardType(_: Typing) -> some View { self }
    func textInputAutocapitalization(_: Capitals) -> some View { self }
    func navigationBarTitleDisplayMode(_: TitleMode) -> some View { self }
    func menuActionDismissBehavior(_: MenuStays) -> some View { self }
}

enum Typing { case emailAddress, URL, decimalPad, numbersAndPunctuation, `default` }
enum Capitals { case never, characters }
enum TitleMode { case inline }
enum MenuStays { case disabled }

/// 按住拖着转地球，触控板两指放大，点一下选国家。滚轮仍归页面。
struct Hand: NSViewRepresentable {
    var pan: (CGPoint, Bool) -> Void
    var pinch: (CGFloat) -> Void
    var tap: (CGPoint, CGSize) -> Void

    func makeCoordinator() -> Grip { Grip() }
    func makeNSView(context: Context) -> Pad {
        let v = Pad(), c = context.coordinator
        v.addGestureRecognizer(NSPanGestureRecognizer(target: c, action: #selector(Grip.panned)))
        v.addGestureRecognizer(NSMagnificationGestureRecognizer(target: c, action: #selector(Grip.pinched)))
        v.addGestureRecognizer(NSClickGestureRecognizer(target: c, action: #selector(Grip.tapped)))
        return v
    }
    func updateNSView(_: Pad, context: Context) { context.coordinator.hand = self }

    final class Pad: NSView {
        // 与 SwiftUI 一样，左上角是原点
        override var isFlipped: Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }

    final class Grip: NSObject {
        var hand: Hand?

        @objc func panned(_ g: NSPanGestureRecognizer) {
            hand?.pan(g.translation(in: g.view), [.ended, .cancelled, .failed].contains(g.state))
            g.setTranslation(.zero, in: g.view)
        }
        @objc func pinched(_ g: NSMagnificationGestureRecognizer) {
            hand?.pinch(1 + g.magnification)
            g.magnification = 0
        }
        @objc func tapped(_ g: NSClickGestureRecognizer) { hand?.tap(g.location(in: g.view), g.view?.bounds.size ?? .zero) }
    }
}
#endif
