import SwiftUI

enum PivotStyle {
    static let background = Color(red: 0.055, green: 0.063, blue: 0.063)
    static let panel = Color(red: 0.10, green: 0.114, blue: 0.114)
    static let raised = Color(red: 0.15, green: 0.165, blue: 0.165)
    static let lime = Color(red: 0.82, green: 0.96, blue: 0.47)
    static let muted = Color(red: 0.59, green: 0.63, blue: 0.61)
}

struct PivotMark: View {
    var size: CGFloat = 34
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3).fill(PivotStyle.lime)
            Image(systemName: "cursorarrow.motionlines").font(.system(size: size * 0.53, weight: .bold)).foregroundStyle(PivotStyle.background)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct StatusDot: View {
    let active: Bool
    var body: some View {
        Circle().fill(active ? PivotStyle.lime : PivotStyle.muted).frame(width: 6, height: 6)
            .shadow(color: active ? PivotStyle.lime.opacity(0.4) : .clear, radius: 5)
            .accessibilityHidden(true)
    }
}

struct PivotButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity).padding(.vertical, 16)
            .foregroundStyle(prominent ? PivotStyle.background : .white)
            .background(prominent ? PivotStyle.lime : PivotStyle.raised, in: RoundedRectangle(cornerRadius: 18))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
