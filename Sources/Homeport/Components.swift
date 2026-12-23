import SwiftUI

struct Harbor: View {
    let caption: String
    let title: String
    let detail: String
    var online: Bool? = nil

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color(red: 0.06, green: 0.13, blue: 0.26),
                                    Color(red: 0.12, green: 0.23, blue: 0.46),
                                    Color(red: 0.23, green: 0.45, blue: 0.67)],
                           startPoint: .leading, endPoint: .bottomTrailing)
            Canvas { context, size in
                let x = size.width - 92
                func polygon(_ points: [(CGFloat, CGFloat)], _ color: Color) {
                    var path = Path()
                    path.addLines(points.map { CGPoint(x: x + $0.0, y: $0.1) })
                    path.closeSubpath()
                    context.fill(path, with: .color(color))
                }
                func circle(_ dx: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
                    context.fill(Path(ellipseIn: CGRect(x: x + dx - r, y: y - r, width: r*2, height: r*2)),
                                 with: .color(color))
                }
                let navy = Color(red: 0.05, green: 0.14, blue: 0.26)
                let light = Color(red: 1, green: 0.88, blue: 0.55)
                for (dx, y) in [(-204, 23), (-154, 46), (-102, 14), (-62, 33), (35, 23), (69, 54), (-79, 74)] {
                    circle(CGFloat(dx), CGFloat(y), 1.05, .white.opacity(0.7))
                }
                circle(-123, 32, 12, .white.opacity(0.92))
                circle(-118, 28, 12, Color(red: 0.16, green: 0.31, blue: 0.54))
                polygon([(-340, 120), (-205, 96), (-178, 98), (-125, 77), (-92, 82), (-44, 64),
                         (19, 84), (75, 58), (93, 66), (93, 141), (-340, 141)], navy.opacity(0.38))
                polygon([(-365, 106), (94, 106), (94, 141), (-365, 141)], navy.opacity(0.55))
                for i in 0..<12 {
                    let dx = CGFloat((i * 43) % 178) - 224
                    let y = CGFloat(110 + (i * 7) % 28)
                    polygon([(dx, y), (dx + 24, y), (dx + 23, y + 1), (dx, y + 1)], .white.opacity(0.18))
                }
                polygon([(-112, 141), (-67, 117), (-47, 114), (-19, 94), (15, 96),
                         (44, 110), (69, 103), (95, 98), (95, 141)], navy)
                polygon([(-16, 100), (-9, 50), (9, 50), (16, 100)], .white)
                polygon([(2, 50), (9, 50), (16, 100), (5, 100)], .black.opacity(0.22))
                polygon([(-12, 72), (-11, 62), (11, 62), (12, 72)], Color(red: 1, green: 0.48, blue: 0.31))
                polygon([(-4, 101), (-4, 87), (4, 87), (4, 101)], navy)
                polygon([(-10, 48), (-10, 33), (10, 33), (10, 48)], light)
                polygon([(-14, 34), (0, 22), (14, 34)], navy)
                polygon([(-15, 46), (15, 46), (15, 51), (-15, 51)], navy)
                circle(0, 40, 20, light.opacity(0.11))
                polygon([(-9, 36), (-157, 59), (-157, 89), (-9, 43)], light.opacity(0.19))
                polygon([(10, 36), (94, 25), (94, 48), (10, 43)], light.opacity(0.14))
            }
            LinearGradient(stops: [.init(color: Color(red: 0.06, green: 0.13, blue: 0.26), location: 0.39),
                                   .init(color: .clear, location: 0.70)], startPoint: .leading, endPoint: .trailing)
            VStack(alignment: .leading, spacing: 9) {
                Text(caption.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.6).opacity(0.72)
                Text(title).font(.system(size: 26, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.7).truncationMode(.middle)
                HStack(spacing: 7) {
                    if let online {
                        Circle().fill(online ? Color.mint : Color.orange).frame(width: 8, height: 8)
                    }
                    Text(detail).lineLimit(1).font(.system(size: 13)).opacity(0.92)
                }
            }
            .foregroundStyle(.white)
            .padding(.leading, 24)
            .padding(.trailing, 210)
        }
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .textSelection(.enabled)
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.quaternary))
    }
}

struct ControlRow<Trailing: View>: View {
    let icon: String
    let title: String
    let detail: String
    var tint: Color = .blue
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct Hint: View {
    let text: String
    var warning = false
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(warning ? Color.orange : .secondary)
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
