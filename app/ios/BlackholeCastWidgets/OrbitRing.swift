import SwiftUI

// Design tokens of design/system.md as the widgets use them (artboard
// design/ios-widgets/02-anillo-orbital.html, dark and light). The amber
// ("corona") appears only in the progress arc, the satellite and the
// play/pause button.

extension Color {
  fileprivate init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
    self.init(
      UIColor { traits in
        let isDark = traits.userInterfaceStyle == .dark
        let rgb = isDark ? dark : light
        return UIColor(
          red: CGFloat((rgb >> 16) & 0xFF) / 255,
          green: CGFloat((rgb >> 8) & 0xFF) / 255,
          blue: CGFloat(rgb & 0xFF) / 255,
          alpha: isDark ? darkAlpha : lightAlpha)
      })
  }
}

enum Tokens {
  static let surface = Color(light: 0xFFFDF8, dark: 0x131724)
  static let text = Color(light: 0x14120F, dark: 0xEEF0F6)
  static let muted = Color(light: 0x5A5345, dark: 0xA3ABC0)
  static let hair = Color(light: 0xD6CCB7, dark: 0x2A3043)
  static let corona = Color(light: 0x985000, dark: 0xFFB454)
  static let onCorona = Color(light: 0xFFFDF8, dark: 0x1A1004)
  static let track = Color(light: 0x5A5345, dark: 0xA3ABC0, lightAlpha: 0.4, darkAlpha: 0.4)
  static let scrim = Color(light: 0xFFFDF8, dark: 0x05060A)
  static let glow = Color(light: 0xFFBE78, dark: 0xFF963C)

  static func display(_ size: CGFloat, _ weight: Weight = .medium) -> Font {
    .custom(weight == .bold ? "SpaceGrotesk-Bold" : "SpaceGrotesk-Medium", size: size)
  }

  enum Weight { case medium, bold }
}

/// The orbit ring of the app's icon and player: a 2 pt track, a 3 pt amber arc
/// from 12 o'clock with rounded ends, and a satellite at its tip.
struct OrbitRing: View {
  var progress: Double
  var diameter: CGFloat

  var body: some View {
    let radius = diameter / 2 - 5
    let angle = Angle.degrees(-90 + 360 * progress)
    ZStack {
      Circle().stroke(Tokens.track, lineWidth: 2)
      Circle()
        .trim(from: 0, to: progress)
        .stroke(Tokens.corona, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        .rotationEffect(.degrees(-90))
      Circle()
        .fill(Tokens.corona)
        .frame(width: 6.4, height: 6.4)
        .offset(x: radius * CGFloat(cos(angle.radians)), y: radius * CGFloat(sin(angle.radians)))
    }
    .padding(5)
    .frame(width: diameter, height: diameter)
  }
}

/// The brand glyph (track, arc and satellite) of the empty state.
struct OrbitGlyph: View {
  var body: some View {
    GeometryReader { proxy in
      let s = min(proxy.size.width, proxy.size.height)
      let r = s * 0.24
      let c = CGPoint(x: s / 2, y: s / 2)
      ZStack {
        Circle().stroke(Tokens.muted.opacity(0.35), lineWidth: s * 0.03).frame(width: r * 2, height: r * 2)
        Circle()
          .trim(from: 0, to: 0.62)
          .stroke(Tokens.corona, style: StrokeStyle(lineWidth: s * 0.06, lineCap: .round))
          .frame(width: r * 2, height: r * 2)
          .rotationEffect(.degrees(-90))
        Circle().fill(Tokens.corona).frame(width: s * 0.1, height: s * 0.1)
          .position(
            x: c.x + r * CGFloat(cos((-90 + 360 * 0.62) * .pi / 180)),
            y: c.y + r * CGFloat(sin((-90 + 360 * 0.62) * .pi / 180)))
      }
      .frame(width: s, height: s)
    }
  }
}
