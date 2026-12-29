// 一张翻页牌。数字变了，上半页带着旧数字翻下来，下半页接着翻出新数字。

import SwiftUI

/// 尺寸全按一张牌的宽来算，颜色与网页版相同。
struct CardLook: Equatable {
    var width: CGFloat
    var dark: Bool

    var height: CGFloat { width * 1.5 }
    var radius: CGFloat { width * 0.08 }
    var page: Color { dark ? .black : Color(red: 0.949, green: 0.949, blue: 0.969) }
    var card: Color { dark ? Color(red: 0.169, green: 0.169, blue: 0.176) : .white }
    var digit: Color { dark ? Color(red: 0.839, green: 0.839, blue: 0.847) : Color(red: 0.11, green: 0.11, blue: 0.118) }
    var quiet: Color { dark ? Color(red: 0.596, green: 0.596, blue: 0.616) : Color(red: 0.388, green: 0.388, blue: 0.4) }
}

struct FlipCard: View {
    let digit: Character
    let look: CardLook

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var old: Character?
    @State private var turned = 1.0

    var body: some View {
        Flaps(old: old ?? digit, new: digit, look: look, turned: turned)
            .onChange(of: digit) { before, _ in
                guard !still else { return }
                old = before
                turned = 0
                withAnimation(.easeInOut(duration: 0.56)) { turned = 1 }
            }
    }
}

/// 翻到 `turned`（0 到 1）时的样子：前一半是旧的上半页落下，后一半是新的下半页落定。
private struct Flaps: View, Animatable {
    let old, new: Character
    let look: CardLook
    var turned: Double

    var animatableData: Double {
        get { turned }
        set { turned = newValue }
    }

    var body: some View {
        ZStack {
            half(new, .top)
            half(turned < 1 ? old : new, .bottom)
            if turned < 0.5 {
                half(old, .top)
                    .brightness(-0.25 * turned)
                    .rotation3DEffect(.degrees(-180 * turned), axis: (1, 0, 0), anchor: .center, perspective: 0.3)
            } else if turned < 1 {
                half(new, .bottom)
                    .brightness(-0.25 * (1 - turned))
                    .rotation3DEffect(.degrees(180 * (1 - turned)), axis: (1, 0, 0), anchor: .center, perspective: 0.3)
            }
        }
        .frame(width: look.width, height: look.height)
        .shadow(color: .black.opacity(look.dark ? 0 : 0.14), radius: 1.5, y: 1)
    }

    /// 整张牌画出来，再裁掉另一半；这样上下两半的数字一定对得齐。
    private func half(_ digit: Character, _ side: VerticalEdge) -> some View {
        RoundedRectangle(cornerRadius: look.radius)
            .fill(look.card)
            .overlay {
                Text(String(digit))
                    .font(.custom("Helvetica Neue", fixedSize: look.width * 1.36).bold())
                    .foregroundStyle(look.digit)
                    .fixedSize()
            }
            .frame(width: look.width, height: look.height)
            .mask(alignment: side == .top ? .top : .bottom) {
                Rectangle().frame(height: look.height / 2 - (side == .top ? 0 : max(1, look.width * 0.015)))
            }
    }
}
