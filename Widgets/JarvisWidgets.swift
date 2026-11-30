import AppIntents
import SwiftUI
import WidgetKit

private let listenURL = URL(string: "jarvis://listen")!
private let core = Color(red: 0.55, green: 0.86, blue: 1.0)
private let deep = Color(red: 0.05, green: 0.38, blue: 0.95)

struct TalkEntry: TimelineEntry { let date: Date }

struct TalkProvider: TimelineProvider {
    func placeholder(in context: Context) -> TalkEntry { TalkEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (TalkEntry) -> Void) { completion(TalkEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<TalkEntry>) -> Void) {
        completion(Timeline(entries: [TalkEntry(date: .now)], policy: .never))
    }
}

/// A small glowing orb.
struct MiniOrb: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(deep.opacity(0.45)).frame(width: size * 1.5, height: size * 1.5).blur(radius: size * 0.25)
            Circle()
                .fill(RadialGradient(colors: [.white, core, deep, deep.opacity(0.2)],
                                     center: UnitPoint(x: 0.42, y: 0.38), startRadius: 1, endRadius: size * 0.55))
                .frame(width: size, height: size)
                .shadow(color: core.opacity(0.9), radius: size * 0.22)
        }
    }
}

struct TalkWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "waveform").font(.title3.weight(.semibold))
            }
            .widgetAccentable()
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: "waveform.circle.fill").font(.title2)
                VStack(alignment: .leading) {
                    Text("JARVIS").font(.headline)
                    Text("Tap to talk").font(.caption)
                }
            }
            .widgetAccentable()
        default:
            VStack(spacing: 10) {
                MiniOrb(size: 62)
                Text("TALK TO JARVIS")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(core)
            }
        }
    }
}

struct TalkWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JarvisTalk", provider: TalkProvider()) { _ in
            TalkWidgetView()
                .widgetURL(listenURL)
                .containerBackground(for: .widget) {
                    RadialGradient(colors: [Color(red: 0.03, green: 0.08, blue: 0.16), .black],
                                   center: .center, startRadius: 5, endRadius: 140)
                }
        }
        .configurationDisplayName("Talk to JARVIS")
        .description("Opens JARVIS, ready to listen.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

/// Control Center, Lock Screen and Action button control.
struct TalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.noahgilmour.jarvis.talk") {
            ControlWidgetButton(action: OpenURLIntent(listenURL)) {
                Label("Talk to JARVIS", systemImage: "waveform.circle.fill")
            }
        }
        .displayName("Talk to JARVIS")
        .description("Opens JARVIS, ready to listen.")
    }
}

@main
struct JarvisWidgets: WidgetBundle {
    var body: some Widget {
        TalkWidget()
        TalkControl()
    }
}
