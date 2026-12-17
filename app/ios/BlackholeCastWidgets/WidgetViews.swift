import SwiftUI
import WidgetKit

// The widget views, mapped from design/ios-widgets/02-anillo-orbital.html
// (direction B, "Anillo orbital") with the S5 adjustments of
// odd/tasks/ios-widgets.md: systemSmall title up to two lines and a slightly
// smaller ring; systemMedium with play/pause and skip forward; lock-screen
// accessories (circular, rectangular, inline).

/// A tap anywhere that is not a button opens the player.
let playerURL = URL(string: "blackholecast://player")!

// MARK: - Pieces

struct Artwork: View {
  var path: String?

  var body: some View {
    if let path, let image = UIImage(contentsOfFile: path) {
      Image(uiImage: image).resizable().scaledToFill()
    } else {
      ZStack {
        Tokens.hair
        OrbitGlyph().padding(14).opacity(0.7)
      }
    }
  }
}

/// The ring with the circular cover inside and the play/pause button in the
/// centre (so the button never moves with the progress).
struct RingPlayer: View {
  var snapshot: PlayerSnapshot
  var diameter: CGFloat
  var coverInset: CGFloat
  var buttonSize: CGFloat

  var body: some View {
    ZStack {
      Artwork(path: snapshot.artworkPath)
        .saturation(snapshot.playing ? 1 : 0.5)
        .overlay(Tokens.scrim.opacity(snapshot.playing ? 0.38 : 0.58))
        .clipShape(Circle())
        .padding(coverInset)
      OrbitRing(progress: snapshot.progress ?? 0, diameter: diameter)
      PlayPauseControl(snapshot: snapshot, size: buttonSize)
    }
    .frame(width: diameter, height: diameter)
  }
}

struct PlayPauseIcon: View {
  var playing: Bool
  var size: CGFloat

  var body: some View {
    Image(systemName: playing ? "pause.fill" : "play.fill")
      .font(.system(size: size * 0.42, weight: .bold))
      .foregroundColor(Tokens.onCorona)
      .frame(width: size, height: size)
      .background(Circle().fill(Tokens.corona))
      .overlay(Circle().stroke(Tokens.scrim.opacity(0.55), lineWidth: 2))
  }
}

/// Play/pause: a button on iOS 17+ (it acts without opening the app), only a
/// state indicator on iOS 16 (the tap opens the app).
struct PlayPauseControl: View {
  var snapshot: PlayerSnapshot
  var size: CGFloat

  var body: some View {
    let icon = PlayPauseIcon(playing: snapshot.playing, size: size)
      .accessibilityLabel(snapshot.playing ? snapshot.labels.pause : snapshot.labels.play)
    if #available(iOS 17.0, *) {
      Button(intent: WidgetTogglePlayPauseIntent()) { icon }.buttonStyle(.plain)
    } else {
      icon
    }
  }
}

struct SkipForwardControl: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    // A live station has nothing to skip in.
    if !snapshot.live {
      let glyph = VStack(spacing: 0) {
        Image(systemName: "goforward")
          .font(.system(size: 22, weight: .regular))
          .foregroundColor(Tokens.text)
        Text("\(snapshot.skipSeconds)")
          .font(.system(size: 10, weight: .semibold))
          .foregroundColor(Tokens.muted)
      }
      .frame(width: 44, height: 44)
      .accessibilityLabel(snapshot.labels.skipForward)
      if #available(iOS 17.0, *) {
        Button(intent: WidgetSkipForwardIntent()) { glyph }.buttonStyle(.plain)
      } else {
        glyph
      }
    }
  }
}

/// The elapsed time: counting by itself while playing, fixed when paused.
struct ElapsedText: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    if let range = snapshot.playbackRange {
      Text(timerInterval: range, pauseTime: nil, countsDown: false, showsHours: (snapshot.duration ?? 0) >= 3600)
        .monospacedDigit()
    } else {
      Text(formatClock(snapshot.position)).monospacedDigit()
    }
  }
}

/// The time left in the app's template ("{time} left"): counting down by
/// itself while playing, a rounded "38 min" when paused.
struct RemainingLabel: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    let parts = snapshot.labels.remaining.components(separatedBy: "{time}")
    if let range = snapshot.playbackRange, parts.count == 2 {
      Text(parts[0])
        + Text(timerInterval: range, pauseTime: nil, countsDown: true, showsHours: (snapshot.duration ?? 0) >= 3600)
          .monospacedDigit()
        + Text(parts[1])
    } else if let text = remainingText(snapshot) {
      Text(text)
    }
  }
}

func formatClock(_ seconds: TimeInterval) -> String {
  let total = Int(max(seconds, 0))
  let h = total / 3600, m = (total % 3600) / 60, s = total % 60
  return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

/// "38 min" in the device's language, placed in the app's template ("{time}
/// left").
func remainingText(_ snapshot: PlayerSnapshot) -> String? {
  guard let remaining = snapshot.remaining else { return nil }
  let formatter = DateComponentsFormatter()
  formatter.unitsStyle = .short
  formatter.maximumUnitCount = 2
  formatter.allowedUnits = remaining < 60 ? [.second] : [.hour, .minute]
  guard let time = formatter.string(from: remaining) else { return nil }
  return snapshot.labels.remaining.replacingOccurrences(of: "{time}", with: time)
}

struct TitleBlock: View {
  var snapshot: PlayerSnapshot
  var titleSize: CGFloat
  var podcastSize: CGFloat
  var titleLines: Int
  var alignment: TextAlignment = .leading

  var body: some View {
    VStack(alignment: alignment == .center ? .center : .leading, spacing: 1) {
      Text(snapshot.title)
        .font(Tokens.display(titleSize))
        .foregroundColor(Tokens.text)
        .lineLimit(titleLines)
        .multilineTextAlignment(alignment)
      Text(snapshot.podcast)
        .font(.system(size: podcastSize))
        .foregroundColor(Tokens.muted)
        .lineLimit(1)
    }
  }
}

struct EmptyState: View {
  var labels: WidgetLabels
  var glyph: CGFloat
  var horizontal: Bool

  var body: some View {
    let text = VStack(alignment: .leading, spacing: 2) {
      Text(labels.nothingPlaying).font(Tokens.display(15)).foregroundColor(Tokens.text)
      Text(labels.openApp).font(.system(size: 12, weight: .medium)).foregroundColor(Tokens.muted)
    }
    if horizontal {
      HStack(spacing: 18) {
        OrbitGlyph().frame(width: glyph, height: glyph)
        text
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 20)
    } else {
      VStack(alignment: .leading) {
        OrbitGlyph().frame(width: glyph, height: glyph)
        Spacer(minLength: 0)
        text
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct WidgetBackground: View {
  var body: some View {
    ZStack {
      Tokens.surface
      RadialGradient(
        colors: [Tokens.glow.opacity(0.16), .clear], center: UnitPoint(x: 0.5, y: 0.3),
        startRadius: 0, endRadius: 140)
    }
  }
}

// MARK: - Home screen

struct SmallView: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    if !snapshot.hasEpisode {
      EmptyState(labels: snapshot.labels, glyph: 40, horizontal: false)
    } else {
      GeometryReader { proxy in
        // A slightly smaller ring than the artboard's 104 pt, so a title of
        // two lines fits.
        let ring = min(86, proxy.size.height - 72)
        VStack(spacing: 4) {
          RingPlayer(snapshot: snapshot, diameter: ring, coverInset: 9.5, buttonSize: ring * 0.45)
          TitleBlock(
            snapshot: snapshot, titleSize: 12, podcastSize: 11, titleLines: 2, alignment: .center
          )
          .frame(maxWidth: .infinity)
          Spacer(minLength: 0)
        }
        .padding(.top, 12)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
      }
    }
  }
}

struct MediumView: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    if !snapshot.hasEpisode {
      EmptyState(labels: snapshot.labels, glyph: 64, horizontal: true)
    } else {
      HStack(spacing: 14) {
        RingPlayer(snapshot: snapshot, diameter: 130, coverInset: 13, buttonSize: 48)
        VStack(alignment: .leading, spacing: 3) {
          Text(snapshot.playing ? snapshot.labels.playing : snapshot.labels.paused)
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.4)
            .textCase(.uppercase)
            .foregroundColor(Tokens.muted)
          TitleBlock(snapshot: snapshot, titleSize: 15, podcastSize: 12, titleLines: 2)
          Spacer(minLength: 0)
          HStack(spacing: 4) {
            SkipForwardControl(snapshot: snapshot)
            if snapshot.duration != nil {
              RemainingLabel(snapshot: snapshot)
                .font(.system(size: 11, weight: .medium)).foregroundColor(Tokens.muted)
                .lineLimit(1)
            }
          }
          .padding(.leading, -8).padding(.bottom, -6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(14)
    }
  }
}

struct LargeView: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    if !snapshot.hasEpisode {
      EmptyState(labels: snapshot.labels, glyph: 64, horizontal: true)
    } else {
      VStack(spacing: 8) {
        HStack {
          Text(snapshot.playing ? snapshot.labels.playing : snapshot.labels.paused)
            .font(.system(size: 10, weight: .semibold)).tracking(1.4).textCase(.uppercase)
            .foregroundColor(Tokens.muted)
          Spacer()
        }
        ZStack {
          RingPlayer(snapshot: snapshot, diameter: 176, coverInset: 17, buttonSize: 56)
          HStack {
            if !snapshot.live {
              VStack(alignment: .leading, spacing: 0) {
                ElapsedText(snapshot: snapshot).font(Tokens.display(13, .bold))
                  .foregroundColor(Tokens.text)
                Text(snapshot.labels.elapsed).font(.system(size: 11, weight: .medium))
                  .foregroundColor(Tokens.muted).lineLimit(1).minimumScaleFactor(0.8)
              }
              .frame(width: 72, alignment: .leading)
            }
            Spacer()
            // Beside the ring there is room for two short lines only.
            if snapshot.duration != nil {
              RemainingLabel(snapshot: snapshot).font(.system(size: 11, weight: .medium))
                .foregroundColor(Tokens.muted)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .frame(width: 60, alignment: .trailing)
            }
          }
        }
        TitleBlock(snapshot: snapshot, titleSize: 16, podcastSize: 12, titleLines: 2, alignment: .center)
          .frame(maxWidth: .infinity)
        Spacer(minLength: 0)
        Divider().overlay(Tokens.hair)
        HStack(spacing: 10) {
          // Skip stays when the queue is empty (S2: it does not depend on Up Next).
          if let next = snapshot.nextTitle, !next.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
              Text(snapshot.labels.upNext).font(.system(size: 10, weight: .semibold)).tracking(1.4)
                .textCase(.uppercase).foregroundColor(Tokens.muted)
              Text(next).font(Tokens.display(12)).foregroundColor(Tokens.text).lineLimit(1)
            }
          }
          Spacer(minLength: 0)
          SkipForwardControl(snapshot: snapshot)
        }
      }
      .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
    }
  }
}

// MARK: - Lock screen

struct CircularAccessoryView: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    if !snapshot.hasEpisode {
      ZStack {
        AccessoryWidgetBackground()
        OrbitGlyph().padding(10).opacity(0.6)
      }
      .accessibilityLabel(snapshot.labels.nothingPlaying)
    } else {
      Gauge(value: snapshot.progress ?? 0) {
        EmptyView()
      } currentValueLabel: {
        lockPlayPause
      }
      .gaugeStyle(.accessoryCircularCapacity)
    }
  }

  @ViewBuilder private var lockPlayPause: some View {
    let icon = Image(systemName: snapshot.playing ? "pause.fill" : "play.fill")
      .font(.system(size: 15, weight: .bold))
      .accessibilityLabel(snapshot.playing ? snapshot.labels.pause : snapshot.labels.play)
    if #available(iOS 17.0, *) {
      Button(intent: WidgetTogglePlayPauseIntent()) { icon }.buttonStyle(.plain)
    } else {
      icon
    }
  }
}

struct RectangularAccessoryView: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    if !snapshot.hasEpisode {
      VStack(alignment: .leading, spacing: 2) {
        Text(snapshot.labels.nothingPlaying).font(.headline).lineLimit(1)
        Text(snapshot.labels.openApp).font(.caption).lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      VStack(alignment: .leading, spacing: 2) {
        Text(snapshot.title).font(.headline).lineLimit(1)
        Text(snapshot.podcast).font(.caption).lineLimit(1)
        Group {
          if let range = snapshot.playbackRange {
            ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
          } else {
            ProgressView(value: snapshot.progress ?? 0)
          }
        }
        .progressViewStyle(.linear).padding(.top, 2)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct InlineAccessoryView: View {
  var snapshot: PlayerSnapshot

  var body: some View {
    if !snapshot.hasEpisode {
      Text(snapshot.labels.nothingPlaying)
    } else {
      Label(
        "\(snapshot.title) · \(snapshot.podcast)",
        systemImage: snapshot.playing ? "play.fill" : "pause.fill")
    }
  }
}
