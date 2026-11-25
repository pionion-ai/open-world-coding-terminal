import AppKit
import SwiftUI

/// Loads the generated artwork. Every caller has a code-drawn fallback, so missing art never breaks a screen.
enum Art {
    private static var cache: [String: NSImage?] = [:]

    /// Folders searched for art: the app bundle, then a folder named by SUNDOWN_ART (for development runs).
    private static let folders: [URL] = {
        var folders: [URL] = []
        if let resources = Bundle.main.resourceURL { folders.append(resources.appendingPathComponent("Art")) }
        if let custom = ProcessInfo.processInfo.environment["SUNDOWN_ART"], !custom.isEmpty {
            folders.append(URL(fileURLWithPath: custom, isDirectory: true))
        }
        return folders
    }()

    static func image(_ name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        let found = folders.lazy.map { $0.appendingPathComponent("\(name).jpg") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
            .flatMap { NSImage(contentsOf: $0) }
        cache[name] = found
        return found
    }

    /// The launch slides with their captions, in order. Slides whose image is missing are
    /// left out; nil when the opening slide itself is missing.
    static var splashSlides: [SplashSlide]? {
        guard let place = image("tayelet") else { return nil }
        var slides = [SplashSlide(image: place, title: "THE TAYELET", subtitle: "TEL AVIV, SUNDOWN", captionOnRight: false)]
        // The focus is where the slide's characters are, so cropping and zoom keep them in view.
        let rest: [(String, String, String, Bool, UnitPoint)] = [
            ("locals", "THE LOCALS", "THE OLDEST LINE ON THE TAYELET", true, UnitPoint(x: 0.5, y: 0.6)),
            ("athlete", "THE ATHLETE", "NEVER SKIPS BEACH DAY", false, UnitPoint(x: 1, y: 0.8)),
            ("crew", "THE CREW", "HELPERS ON CALL", false, UnitPoint(x: 0.5, y: 1)),
        ]
        for (name, title, subtitle, onRight, focus) in rest {
            if let picture = image(name) {
                slides.append(SplashSlide(image: picture, title: title, subtitle: subtitle, captionOnRight: onRight, focus: focus))
            }
        }
        return slides
    }
}

struct SplashSlide {
    let image: NSImage
    let title: String
    let subtitle: String
    let captionOnRight: Bool
    /// The part of the picture that must stay in view, in unit coordinates.
    var focus = UnitPoint.center
}

/// A slanted panel that sweeps across to reveal a slide. `progress` runs 0 to 1.
private struct Wipe: Shape {
    var progress: CGFloat
    var fromRight: Bool

    func path(in rect: CGRect) -> Path {
        let lean = rect.height * 0.28
        let reach = (rect.width + lean) * progress
        return Path { p in
            if fromRight {
                p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX - reach, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX - reach + lean, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            } else {
                p.move(to: CGPoint(x: rect.minX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.minX + reach, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.minX + reach - lean, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            }
            p.closeSubpath()
        }
    }
}

/// The launch splash: three illustrations wipe in one after another, each drifting
/// slowly, with a caption tag and a loading bar; then the title lands.
struct SplashView: View {
    var slides: [SplashSlide]
    /// Set by the snapshot tool to render one fixed moment; nil plays normally.
    var fixedTime: Double?
    @State private var start = Date()

    static let slideTime = 2.3
    /// When the title lands, and when the whole splash ends, for a given number of slides.
    static func titleTime(slides: Int) -> Double { Double(slides) * slideTime + 0.1 }
    static func total(slides: Int) -> Double { titleTime(slides: slides) + 2.8 }
    private var titleAt: Double { Self.titleTime(slides: slides.count) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: fixedTime != nil)) { timeline in
            let t = fixedTime ?? timeline.date.timeIntervalSince(start)
            GeometryReader { geo in
                let size = geo.size
                let bar = size.height * 0.075
                ZStack {
                    Color.black
                    ForEach(Array(slides.enumerated()), id: \.offset) { index, slide in
                        let local = t - Double(index) * Self.slideTime
                        if local >= 0 {
                            // Pictures sit between the cinema bars, so nothing at their edges is hidden.
                            picture(slide, index: index, local: local, size: CGSize(width: size.width, height: size.height - bar * 2))
                                .mask(Wipe(progress: CGFloat(Self.ease(min(1, local / 0.5))), fromRight: index % 2 == 1))
                        }
                    }
                    title(t: t, size: size)

                    // Cinema bars, with each slide's caption riding the lower one.
                    VStack(spacing: 0) {
                        Color.black.frame(height: bar)
                        Spacer(minLength: 0)
                        Color.black.frame(height: bar)
                    }
                    if t < titleAt {
                        let index = min(slides.count - 1, Int(t / Self.slideTime))
                        caption(slides[index], local: t - Double(index) * Self.slideTime, size: size, bar: bar)
                    }
                    loadingBar(t: t, size: size, bar: bar)
                }
                .frame(width: size.width, height: size.height)
                .clipped()
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .onAppear { start = Date() }
    }

    private static func ease(_ x: Double) -> Double { 1 - pow(1 - max(0, min(1, x)), 3) }

    /// A slide filling the window, slowly zooming out and drifting sideways.
    private func picture(_ slide: SplashSlide, index: Int, local: Double, size: CGSize) -> some View {
        let travel = min(1, local / (Self.slideTime * 1.6))
        let direction: CGFloat = index % 2 == 0 ? -1 : 1
        let focus = slide.focus
        let alignment = Alignment(horizontal: focus.x < 0.34 ? .leading : focus.x > 0.66 ? .trailing : .center,
                                  vertical: focus.y < 0.34 ? .top : focus.y > 0.66 ? .bottom : .center)
        // Off-centre slides drift less, so their subject never slides out of the frame.
        let drift: CGFloat = alignment.horizontal == .center ? 0.02 : 0
        return Image(nsImage: slide.image)
            .resizable().interpolation(.high).scaledToFill()
            .frame(width: size.width, height: size.height, alignment: alignment)
            .scaleEffect(1.09 - 0.06 * travel, anchor: focus)
            .offset(x: direction * size.width * drift * (travel - 0.5) * 2)
            .clipped()
    }

    private func caption(_ slide: SplashSlide, local: Double, size: CGSize, bar: CGFloat) -> some View {
        let shown = Self.ease((local - 0.45) / 0.35) * (1 - Self.ease((local - (Self.slideTime - 0.25)) / 0.25))
        let side: CGFloat = slide.captionOnRight ? 1 : -1
        return VStack(alignment: slide.captionOnRight ? .trailing : .leading, spacing: 2) {
            Text(slide.title).font(Theme.display(max(22, size.height * 0.062))).tracking(3)
                .foregroundStyle(Theme.background)
                .padding(.horizontal, 26).padding(.vertical, 6)
                .background(Slant().fill(LinearGradient(colors: [Theme.yellow, Theme.orange, Theme.pink], startPoint: .leading, endPoint: .trailing)))
                .glow(Theme.pink, radius: 6)
            Text(slide.subtitle).font(Theme.mono(max(10, size.height * 0.02), weight: .heavy)).tracking(4)
                .foregroundStyle(Theme.text).padding(.horizontal, 18)
                .shadow(color: .black, radius: 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: slide.captionOnRight ? .bottomTrailing : .bottomLeading)
        .padding(.horizontal, size.width * 0.045).padding(.bottom, bar + size.height * 0.05)
        .opacity(shown)
        .offset(x: side * CGFloat(1 - shown) * 60)
    }

    private func title(t: Double, size: CGSize) -> some View {
        let x = (t - titleAt) / 0.4
        let landed = Self.ease(x)
        return ZStack {
            Theme.background.opacity(0.74 * landed)
            VStack(spacing: size.height * 0.02) {
                TitleLockup(size: max(44, size.height * 0.19))
                    .scaleEffect(1.9 - 0.9 * landed)
                    .opacity(min(1, max(0, x * 2.5)))
                Text("A TERMINAL FOR CLAUDE CODE").font(Theme.mono(max(11, size.height * 0.024), weight: .bold)).tracking(6)
                    .foregroundStyle(Theme.text)
                    .opacity(Self.ease((t - titleAt - 0.45) / 0.4))
                Text("PRESS ANY KEY").font(Theme.mono(max(9, size.height * 0.018), weight: .bold)).tracking(5)
                    .foregroundStyle(Theme.text.opacity(0.7)).padding(.top, size.height * 0.03)
                    .opacity(t > titleAt + 1.0 ? 0.5 + 0.5 * abs(sin(t * 2.6)) : 0)
            }
        }
        .opacity(t >= titleAt ? 1 : 0)
    }

    private func loadingBar(t: Double, size: CGSize, bar: CGFloat) -> some View {
        let done = CGFloat(min(1, t / titleAt))
        return VStack {
            Spacer()
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.text.opacity(0.18))
                Capsule().fill(LinearGradient(colors: [Theme.teal, Theme.pink], startPoint: .leading, endPoint: .trailing))
                    .frame(width: size.width * 0.9 * done).glow(Theme.pink, radius: 4)
            }
            .frame(width: size.width * 0.9, height: 4)
            .padding(.bottom, bar * 0.42)
        }
        .opacity(t < titleAt + 0.3 ? 1 : 0)
    }
}

/// What plays at launch: the illustrated splash when its art is installed, else the code-drawn title card.
struct LaunchIntro: View {
    var body: some View {
        if let slides = Art.splashSlides {
            SplashView(slides: slides)
        } else {
            IntroView()
        }
    }
}
