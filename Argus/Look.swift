// 样子：与网页同一套颜色、背景、卡片、按钮、输入框与弹窗。数值取自网页的 light.css、dark.css、HDialog.vue 与 Field.vue，改一处两边都要改。
// 平台不同的尺寸在 Platform.swift 的 Room。

import MetalKit
import SwiftUI

// MARK: - 颜色

extension Color {
    static let ink = Color(0x212121, 0xE0E0E0)
    static let quiet = Color(0x707070, 0x9E9E9E)
    static let rule = Color(0xE0E0E0, 0x424242)
    static let edge = Color(0xA9A9A9, 0xA9A9A9)
    static let surface = Color(0xFAFAFA, 0x1E1E1E)
    /// 填色用 main，写字用 azure：深色底上前者太暗，读不清。
    static let main = Color(0x3B68C8, 0x4070D4)
    static let azure = Color(0x3B68C8, 0x8AB4F8)
    static let alarm = Color(0xF44336, 0xE57373)
    static let alarmText = Color(0xD32F2F, 0xE57373)
}

// MARK: - 背景

/// 缓缓流动的光带，与网页的 HdrBackdrop.vue 同一段着色器。
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Color(0xF8F9FC, 0x121212)
            if let gpu = Ribbons.gpu { RibbonView(gpu: gpu, dark: scheme == .dark, still: still) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

final class Ribbons: MTKView {
    struct Gpu {
        var device: any MTLDevice
        var queue: any MTLCommandQueue
        var pipe: any MTLRenderPipelineState
    }
    /// 着色器在运行时编译，只编一次；没有显卡的地方就只剩底色。
    static let gpu: Gpu? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "corner")
        d.fragmentFunction = library.makeFunction(name: "ribbon")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        return (try? device.makeRenderPipelineState(descriptor: d)).map { Gpu(device: device, queue: queue, pipe: $0) }
    }()
    /// 每一页各有一块背景，时间是同一个，换页时光带接得上。
    private static let born = CACurrentMediaTime()

    private let gpu: Gpu
    var dark = false { didSet { if dark != oldValue { refresh() } } }
    var still = false { didSet { if still != oldValue { refresh() } } }

    init(_ gpu: Gpu) {
        self.gpu = gpu
        super.init(frame: .zero, device: gpu.device)
        colorPixelFormat = .bgra8Unorm
        preferredFramesPerSecond = 30
        // 光带很柔，画小一点再放大就够了
        autoResizeDrawable = false
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        refresh()
    }
    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:)") }

    /// 静止时只在需要时画一帧。
    private func refresh() {
        let rest = still || ProcessInfo.processInfo.isLowPowerModeEnabled
        enableSetNeedsDisplay = rest
        isPaused = rest
        #if os(macOS)
        needsDisplay = true
        #else
        setNeedsDisplay()
        #endif
    }

    override func draw(_ rect: CGRect) {
        guard let window, bounds.width > 1, bounds.height > 1 else { return }
        #if os(macOS)
        // 窗口被挡住或关掉时不画，省电
        guard window.occlusionState.contains(.visible) else { return }
        #else
        guard !window.isHidden else { return }
        #endif
        let k = min(1, 640 / max(bounds.width, bounds.height))
        let size = CGSize(width: (bounds.width * k).rounded(), height: (bounds.height * k).rounded())
        if drawableSize != size { drawableSize = size }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let buffer = gpu.queue.makeCommandBuffer(), let pen = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let hues: [UInt32] = dark ? [0x2470EB, 0x0C8AE4, 0xF69A23, 0xF57547, 0xF1505E, 0xCF3072] : [0x5B8CFF, 0x4FB4FF, 0xF27BB5, 0xFFA270, 0xFFC24D, 0xFF7F98]
        var facts = (hues + [dark ? 0x121212 : 0xF8F9FC]).map { SIMD4<Float>(Float($0 >> 16 & 255) / 255, Float($0 >> 8 & 255) / 255, Float($0 & 255) / 255, 1) }
        facts[6].w = dark ? 0.94 : 0.8
        facts.append(.init(still ? 1.6 : Float(CACurrentMediaTime() - Self.born) + 1.6, Float(bounds.width / bounds.height), dark ? 1 : 0, dark ? 0.52 : 0.34))
        pen.setRenderPipelineState(gpu.pipe)
        pen.setFragmentBytes(facts, length: MemoryLayout<SIMD4<Float>>.stride * facts.count, index: 0)
        pen.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        pen.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    /// facts：0–5 六种色相，6 底色与整层的浓度，7 时间、宽高比、是否深色、光带亮度。
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Spot { float4 at [[position]]; float2 uv; };
    vertex Spot corner(uint i [[vertex_id]]) {
        float2 p = float2(i & 1, i >> 1);
        return { float4(p * 2.0 - 1.0, 0.0, 1.0), p };
    }
    // 格点用整数传：编译器会重排浮点运算，同一个点从两边算出不同的值，画面就裂成方块
    static float grain(int2 at) {
        float2 p = fract(float2(at) * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        int2 at = int2(i);
        return mix(mix(grain(at), grain(at + int2(1, 0)), f.x), mix(grain(at + int2(0, 1)), grain(at + 1), f.x), f.y);
    }
    static float fbm(float2 p) {
        float value = 0.0, much = 0.5;
        for (int i = 0; i < 4; i++) { value += much * noise(p); p = p * 2.03 + float2(17.1, 9.2); much *= 0.5; }
        return value;
    }
    static float pool(float2 p, float2 c) { float2 d = p - c; return exp(-dot(d, d) * 10.0); }
    fragment float4 ribbon(Spot in [[stage_in]], constant float4 *facts [[buffer(0)]]) {
        float2 uv = in.uv, p = uv - 0.5;
        float dark = facts[7].z, t = facts[7].x * 0.18;
        p.x *= facts[7].y;
        float n = fbm(p * 2.0 + float2(t, -t * 0.55));
        float a = p.y - 0.22 * sin(p.x * 2.2 + t * 3.0) - (n - 0.5) * 0.58;
        float b = p.y + 0.30 * sin(p.x * 1.45 - t * 2.1) + 0.24 - (n - 0.5) * 0.38;
        float c = p.y - 0.16 * cos(p.x * 3.0 + t * 1.7) - 0.30 - (n - 0.5) * 0.30;
        float energy = exp(-abs(a) * 5.1) + exp(-abs(b) * 7.0) * 0.65 + exp(-abs(c) * 8.8) * 0.42;
        float2 q = uv + float2((n - 0.5) * 0.18, sin(t + p.x) * 0.06);
        float w[6] = { pool(q, float2(0.12, 0.50)), pool(q, float2(0.32, 0.65)), pool(q, float2(0.50, 0.95)),
                       pool(q, float2(0.78, 0.75)), pool(q, float2(0.92, 0.40)), pool(q, float2(0.60, 0.10)) };
        float3 color = 0.0;
        float all = 0.0;
        for (int i = 0; i < 6; i++) { color += w[i] * facts[i].rgb; all += w[i]; }
        color /= all;
        color = mix(color, clamp(mix(float3(dot(color, float3(0.299, 0.587, 0.114))), color, 1.4), 0.0, 1.0), 1.0 - dark);
        float fade = 1.0 - smoothstep(0.28, 0.85, length((uv - 0.5) * float2(0.9, 1.1)));
        float much = min(fade * (0.08 + energy * facts[7].w), 0.78) * mix(0.78, 1.0, dark) * facts[6].w;
        return float4(mix(facts[6].rgb, color, much), 1.0);
    }
    """
}

#if os(macOS)
private struct RibbonView: NSViewRepresentable {
    var gpu: Ribbons.Gpu
    var dark, still: Bool
    func makeNSView(context: Context) -> Ribbons { Ribbons(gpu) }
    func updateNSView(_ v: Ribbons, context: Context) { (v.dark, v.still) = (dark, still) }
}
#else
private struct RibbonView: UIViewRepresentable {
    var gpu: Ribbons.Gpu
    var dark, still: Bool
    func makeUIView(context: Context) -> Ribbons { Ribbons(gpu) }
    func updateUIView(_ v: Ribbons, context: Context) { (v.dark, v.still) = (dark, still) }
}
#endif

// MARK: - 卡片

extension View {
    func glass(_ shape: some InsettableShape) -> some View { modifier(Glass(shape: shape)) }

    func card(_ padding: CGFloat = Room.pad) -> some View {
        let shape = RoundedRectangle(cornerRadius: Room.round, style: .continuous)
        return self.padding(padding).frame(maxWidth: .infinity, alignment: .leading).glass(shape).contentShape(shape)
    }
}

/// 一块玻璃：半透明的底、斜着照过来的光、一圈亮边，外面再一根极细的暗线。
private struct Glass<S: InsettableShape>: ViewModifier {
    var shape: S
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let light = dark ? [Color.white.opacity(0.11), .white.opacity(0.02)] : [.white.opacity(0.45), Color(0xF5F5F5, 0xF5F5F5).opacity(0.82)]
        content
            .background {
                ZStack {
                    shape.fill(Color.surface.opacity(dark ? 0.62 : 0.58))
                    shape.fill(LinearGradient(colors: light, startPoint: .init(x: 0, y: 0.42), endPoint: .init(x: 1, y: 0.58)))
                }
            }
            .overlay { shape.strokeBorder(.white.opacity(dark ? 0.1 : 0.6), lineWidth: 1).allowsHitTesting(false) }
            .background { shape.stroke(Color(0x111827, 0x000000).opacity(dark ? 0.3 : 0.09), lineWidth: 1) }
    }
}

// MARK: - 按钮

/// 平常的是蓝框蓝字，主要的填满蓝色，删除是红的。
struct Boxed: ButtonStyle {
    var main = false
    var red = false
    /// 占满一行。
    var wide = false
    @Environment(\.isEnabled) private var enabled
    @State private var over = false

    func makeBody(configuration c: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous), fill = red ? Color.alarm : .main
        return c.label
            .font(.system(size: Room.type - 1)).lineLimit(1)
            .foregroundStyle(main ? .white : red ? Color.alarmText : .azure)
            .padding(.horizontal, 15)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: Room.button)
            .background { if main { shape.fill(fill) } }
            .overlay { if !main { shape.strokeBorder(fill, lineWidth: 1) } }
            .brightness(c.isPressed ? -0.12 : over && enabled ? -0.06 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(shape)
            .onHover { over = $0 }
    }
}

/// 几选一：灰槽里一块会滑的白片。
struct Segmented<Value: Hashable>: View {
    var name: String
    @Binding var value: Value
    var all: [(value: Value, text: String)]
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, x in
                let on = x.value == value
                Button { withAnimation(still ? nil : .snappy(duration: 0.25)) { value = x.value } } label: {
                    // 选中的字重一些，宽度按重的那种留好，换选时不左右挪
                    Text(x.text).fontWeight(.semibold).hidden()
                        .overlay { Text(x.text).fontWeight(on ? .semibold : .regular).foregroundStyle(on ? Color.ink : .quiet) }
                        .font(.system(size: Room.type - 1)).lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, Room.segment)
                        .frame(maxWidth: Room.wide ? nil : .infinity, minHeight: Room.button - 4)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(0xFFFFFF, 0x4A4A4E)).shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
                                    .matchedGeometryEffect(id: "on", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("\(name).\(i)")
            }
        }
        .padding(2)
        .background(Color.quiet.opacity(0.14), in: .rect(cornerRadius: 9))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t(name))
    }
}

/// 两排选择：Mac 上放得下就一左一右；iPhone 上总是叠着。
struct Bars<A: View, B: View>: View {
    @ViewBuilder var a: A
    @ViewBuilder var b: B
    var body: some View {
        if Room.wide {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { a; Spacer(minLength: 0); b }
                VStack(alignment: .leading, spacing: 10) { a; b }
            }
        } else {
            VStack(spacing: 10) { a; b }
        }
    }
}

// MARK: - 填写的东西

/// 一个框：标签平时在中间，填了字就缩到上面。
struct Field: View {
    var label: String
    @Binding var text: String
    var hint = ""
    var secret = false
    /// 多行的，至少几行到最多几行。
    var lines: ClosedRange<Int>?
    @FocusState private var on: Bool

    init(_ label: String, _ text: Binding<String>, hint: String = "", secret: Bool = false, lines: ClosedRange<Int>? = nil) {
        (self.label, _text, self.hint, self.secret, self.lines) = (label, text, hint, secret, lines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Frame(label: label, up: on || !text.isEmpty, on: on, tall: lines != nil) { input.focused($on).textFieldStyle(.plain).font(font) }
                .onTapGesture { on = true }
            if !hint.isEmpty { Hint(hint).padding(.leading, Room.inset) }
        }
    }

    private var font: Font { lines == nil ? .system(size: Room.type) : .system(size: Room.type - 2, design: .monospaced) }
    @ViewBuilder private var input: some View {
        if secret {
            SecureField(label, text: $text, prompt: Text(verbatim: "")).labelsHidden()
        } else if let lines {
            TextField(label, text: $text, prompt: Text(verbatim: ""), axis: .vertical).lineLimit(lines).autocorrectionDisabled().labelsHidden()
        } else {
            TextField(label, text: $text, prompt: Text(verbatim: "")).labelsHidden()
        }
    }
}

/// 只收整数的框。
struct Whole: View {
    var label: String
    @Binding var value: Int
    var hint: String
    @State private var text: String

    init(_ label: String, _ value: Binding<Int>, hint: String = "") {
        (self.label, _value, self.hint) = (label, value, hint)
        _text = State(initialValue: String(value.wrappedValue))
    }
    var body: some View {
        Field(label, $text, hint: hint).keyboardType(.numbersAndPunctuation).monospacedDigit()
            .onChange(of: text) { value = Int(text.trimmingCharacters(in: .whitespaces)) ?? 0 }
    }
}

/// 下拉：点框里任何地方都展开。
struct Choice<Value: Hashable>: View {
    var label: String
    @Binding var value: Value
    var all: [(value: Value, text: String)]

    init(_ label: String, _ value: Binding<Value>, _ all: [(value: Value, text: String)]) { (self.label, _value, self.all) = (label, value, all) }

    var body: some View {
        let now = all.first { $0.value == value }?.text ?? ""
        Menu {
            Picker(label, selection: $value) { ForEach(all, id: \.value) { Text($0.text).tag($0.value) } }.pickerStyle(.inline).labelsHidden()
        } label: {
            Frame(label: label, up: true, on: false) {
                HStack(spacing: 6) {
                    Text(now).font(.system(size: Room.type)).lineLimit(1).monospacedDigit()
                    Spacer(minLength: 0)
                }
            }
            .overlay(alignment: .trailing) { Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.quiet).padding(.trailing, 12) }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel(label).accessibilityValue(now)
    }
}

private struct Frame<Content: View>: View {
    var label: String
    var up, on: Bool
    var tall = false
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .foregroundStyle(Color.ink)
            .padding(.top, Room.field * 0.4).padding(.bottom, tall ? 10 : 0)
            .frame(maxWidth: .infinity, minHeight: Room.field, alignment: tall ? .topLeading : .leading)
            .overlay(alignment: .topLeading) {
                Text(label).font(.system(size: up ? Room.small : Room.type)).foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.top, up ? Room.field * 0.13 : (Room.field - Room.type * 1.2) / 2)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(.horizontal, Room.inset)
            .background(Color.surface, in: shape)
            .overlay { shape.strokeBorder(on ? Color.main : .edge, lineWidth: 1) }
            .background { shape.stroke(Color.main.opacity(on ? 0.35 : 0), lineWidth: 6) }
            .contentShape(shape)
            .animation(.easeOut(duration: 0.15), value: up)
    }
}

/// 两格：Mac 上并排，iPhone 上叠着；`always` 的在哪里都并排。
struct Pair<Content: View>: View {
    var always = false
    @ViewBuilder var content: Content
    var body: some View {
        let way = always || Room.wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        way { content }
    }
}

/// 勾选框，与网页一样是个小方块。
struct Tick: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(c.isOn ? Color.main : .surface)
                    .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(c.isOn ? Color.main : .edge, lineWidth: 1) }
                    .overlay { if c.isOn { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) } }
                    .frame(width: 16, height: 16)
                c.label.font(.system(size: Room.type - 1)).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: Room.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label }.toggleStyle(.switch) }
    }
}

/// 年、月、日三个下拉。没选全就不是一天。
struct Ymd: Equatable {
    var y, m, d: Int?
    init(_ day: Date?) {
        guard let day else { return }
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: day)
        (y, m, d) = (c.year, c.month, c.day)
    }
    var blank: Bool { y == nil && m == nil && d == nil }
    /// 这个月有几天；年还没选时按闰年算。
    var days: Int {
        guard let m, let first = Calendar(identifier: .gregorian).date(from: .init(year: y ?? 2000, month: m, day: 1)) else { return 31 }
        return Calendar(identifier: .gregorian).range(of: .day, in: .month, for: first)?.count ?? 31
    }
    var date: Date? {
        guard let y, let m, let d, d <= days else { return nil }
        return Calendar(identifier: .gregorian).date(from: .init(year: y, month: m, day: d))
    }
}

struct DayPick: View {
    @Binding var day: Ymd
    var years: [Int]

    var body: some View {
        HStack(spacing: 10) {
            Choice(t("day.year"), $day.y, list(years))
            Choice(t("day.month"), $day.m, list(Array(1...12)))
            Choice(t("day.day"), $day.d, list(Array(1...day.days)))
        }
        // 二月没有 30 号：换了年月，装不下的那一天要重选
        .onChange(of: day.days) { if let d = day.d, d > day.days { day.d = nil } }
    }
    private func list(_ all: [Int]) -> [(value: Int?, text: String)] {
        var out: [(value: Int?, text: String)] = [(nil, "—")]
        for n in all { out.append((n, String(n))) }
        return out
    }
}

struct Hint: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: Room.small)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
}

struct Heading: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: Room.type, weight: .semibold)).padding(.top, 6) }
}

// MARK: - 弹窗

/// 弹窗的外壳：左上角的叉、居中的标题、同一对左右文字线、右下角的按钮。高度跟着内容，太长时只有中间滚。
struct Dialog<Content: View, Side: View, Actions: View>: View {
    var title: String
    var icon: String?
    var busy = false
    var failure: String?
    @ViewBuilder var content: Content
    /// 左下角的按钮（删除、测试），一行放不下就自己占一行。
    @ViewBuilder var side: Side
    @ViewBuilder var actions: Actions
    @Environment(\.dismiss) private var dismiss
    @State private var top: CGFloat = 80
    @State private var middle: CGFloat = 80
    @State private var bottom: CGFloat = 80

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                if let icon { Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(Color.main).frame(height: 40).accessibilityHidden(true) }
                Text(title).font(.system(size: Room.title, weight: .semibold)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Room.gutter).padding(.top, Room.wide ? 34 : 30).padding(.bottom, Room.wide ? 22 : 18)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { top = $0 }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    content
                    if let failure { Text(failure).font(.system(size: Room.type - 1)).foregroundStyle(Color.alarmText).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                }
                .toggleStyle(Tick())
                .disabled(busy)
                .frame(maxWidth: .infinity, alignment: .leading)
                // 上下各让 4 点，聚焦的光晕才不会被裁掉
                .padding(.horizontal, Room.gutter).padding(.vertical, 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { middle = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .frame(height: Room.wide ? min(middle, 520) : nil)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { side; Spacer(minLength: 0); actions }
                VStack(spacing: 10) {
                    HStack(spacing: 10) { side; Spacer(minLength: 0) }
                    HStack(spacing: 10) { Spacer(minLength: 0); actions }
                }
            }
            .disabled(busy)
            .padding(.horizontal, Room.gutter).padding(.top, 18).padding(.bottom, Room.wide ? 26 : 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottom = $0 }
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.quiet).frame(width: Room.close, height: Room.close).contentShape(Rectangle())
            }
            .buttonStyle(.plain).keyboardShortcut(.cancelAction).disabled(busy)
            .padding(Room.wide ? 12 : 6)
            .accessibilityLabel(t("common.cancel")).accessibilityIdentifier("close")
        }
        .foregroundStyle(Color.ink)
        .tint(Color.azure)
        .sheetSize(top + middle + bottom)
        .presentationBackground(Color.surface)
        .interactiveDismissDisabled(busy)
    }
}

/// 一张填好就存的表单：没成就把原因写在最下面，不关。
struct Sheet<Content: View>: View {
    struct Remove { var sure: String? = nil; var work: () async throws -> Void }
    struct Side { var title: String; var work: () async -> Void }
    var title: String
    var icon: String?
    var save = t("common.save")
    var red = false
    var ready = true
    /// 左边红的那个：点两下才删。
    var remove: Remove?
    var side: Side?
    /// 平时做完就关。给了这个就不自己关，变成 true 时只剩一个“完成”。
    var finished: Bool?
    var work: () async throws -> Void
    @ViewBuilder var content: Content

    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var asking = false
    @State private var failure: String?

    var body: some View {
        Dialog(title: title, icon: icon, busy: busy, failure: failure ?? (asking ? remove?.sure : nil)) { content } side: {
            if let remove {
                Button(t(asking ? "form.delete_sure" : "form.delete")) { if asking { go(remove.work) } else { asking = true } }.buttonStyle(Boxed(main: asking, red: true))
            }
            if let side {
                Button(side.title) {
                    (busy, failure) = (true, nil)
                    Task { await side.work(); busy = false }
                }
                .buttonStyle(Boxed()).disabled(!ready)
            }
        } actions: {
            if finished == true {
                Button(t("common.done")) { dismiss() }.buttonStyle(Boxed(main: true)).keyboardShortcut(.defaultAction)
            } else {
                Button(t("common.cancel")) { dismiss() }.buttonStyle(Boxed())
                Button { go(work) } label: { Working(text: save, busy: busy) }.buttonStyle(Boxed(main: true, red: red)).disabled(!ready).keyboardShortcut(.defaultAction).accessibilityIdentifier("save")
            }
        }
    }

    private func go(_ work: @escaping () async throws -> Void) {
        (busy, failure) = (true, nil)
        Task {
            defer { busy = false }
            do {
                try await work()
                if finished == nil { dismiss() }
            } catch {
                (failure, asking) = (told(error), false)
            }
        }
    }
}

/// 分几步走的弹窗：主按钮只往前走一步；`next` 空了就是走完了。
struct Steps<Content: View>: View {
    var title: String
    var next: String?
    var ready = true
    var step: () async throws -> Void
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        Dialog(title: title, busy: busy, failure: failure) { content } side: {} actions: {
            if let next {
                Button(t("common.cancel")) { dismiss() }.buttonStyle(Boxed())
                Button {
                    (busy, failure) = (true, nil)
                    Task {
                        defer { busy = false }
                        do { try await step() } catch { failure = told(error) }
                    }
                } label: { Working(text: next, busy: busy) }
                    .buttonStyle(Boxed(main: true)).disabled(!ready).keyboardShortcut(.defaultAction)
            } else {
                Button(t("common.done")) { dismiss() }.buttonStyle(Boxed(main: true)).keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// 忙的时候字换成转圈，按钮的大小不变。
struct Working: View {
    var text: String
    var busy: Bool
    var body: some View { Text(text).opacity(busy ? 0 : 1).overlay { if busy { ProgressView().controlSize(.small) } } }
}
