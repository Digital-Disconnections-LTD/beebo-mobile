import SwiftUI

enum Stage {
    static let ink = Color(red: 0.115, green: 0.105, blue: 0.135)
    static let honey = Color(red: 1, green: 0.78, blue: 0.18)
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.79, blue: 0.25, alpha: 1)
            : UIColor(red: 0.47, green: 0.29, blue: 0.015, alpha: 1)
    })
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.064, green: 0.059, blue: 0.078, alpha: 1)
            : UIColor(red: 0.989, green: 0.981, blue: 0.961, alpha: 1)
    })
    static let panel = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.145, green: 0.133, blue: 0.158, alpha: 1)
            : .white
    })
    static let wash = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.16, green: 0.148, blue: 0.175, alpha: 1)
            : UIColor(red: 0.949, green: 0.931, blue: 0.895, alpha: 1)
    })
    static let deck = LinearGradient(
        colors: [ink, Color(red: 0.19, green: 0.155, blue: 0.186)],
        startPoint: .leading, endPoint: .trailing
    )
    static let headline = Font.system(.headline, design: .rounded).weight(.bold)
    static let heading = Font.system(.title2, design: .rounded).weight(.heavy)

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 360_000_000 else { return "0:00" }
        let d = Duration.seconds(seconds.rounded(.down))
        return seconds >= 3600 ? d.formatted(.time(pattern: .hourMinuteSecond)) : d.formatted(.time(pattern: .minuteSecond))
    }
}

struct DeckButton: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Stage.headline)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(primary ? Stage.ink : .white)
            .background(primary ? Stage.honey : Color.white.opacity(0.13), in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}
