import WidgetKit
import SwiftUI

struct MonitorWidgetEntry: TimelineEntry {
    let date: Date
}

struct MonitorWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> MonitorWidgetEntry {
        MonitorWidgetEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (MonitorWidgetEntry) -> Void) {
        completion(MonitorWidgetEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MonitorWidgetEntry>) -> Void) {
        let entry = MonitorWidgetEntry(date: Date())
        completion(Timeline(entries: [entry], policy: .never))
    }
}

struct SamsungMonitorWidgetView: View {
    @Environment(\.widgetFamily) var family
    var entry: MonitorWidgetEntry

    var body: some View {
        Group {
            if family == .systemLarge {
                largeLayout
            } else {
                mediumLayout
            }
        }
        .padding(12)
        .widgetBackground()
    }

    // MARK: - Medium Widget (Inputs, Volume, Power/Wake, Netflix/YouTube/Prime/Hotstar)

    private var mediumLayout: some View {
        VStack(spacing: 8) {
            // Header
            HStack(spacing: 6) {
                Image(systemName: "tv")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Text("Samsung Monitor")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                widgetIconLink("sun.max.fill", url: "samsungmonitor://wake", tint: Color.yellow.opacity(0.22), fg: .yellow, width: 28, height: 24)
                widgetIconLink("power", url: "samsungmonitor://key?code=KEY_POWER", tint: Color.red.opacity(0.65), fg: .white, width: 32, height: 24)
            }

            // Inputs + Volume Row
            HStack(spacing: 6) {
                widgetTextLink("HDMI 1", url: "samsungmonitor://key?code=KEY_HDMI1", tint: Color.white.opacity(0.14), height: 34)
                widgetTextLink("HDMI 2", url: "samsungmonitor://key?code=KEY_HDMI2", tint: Color.white.opacity(0.14), height: 34)

                Divider().frame(height: 22)

                widgetIconLink("speaker.minus.fill", url: "samsungmonitor://key?code=KEY_VOLDOWN", tint: Color.white.opacity(0.12), fg: .primary, height: 34)
                widgetIconLink("speaker.slash.fill", url: "samsungmonitor://key?code=KEY_MUTE", tint: Color.white.opacity(0.12), fg: .secondary, height: 34)
                widgetIconLink("speaker.plus.fill", url: "samsungmonitor://key?code=KEY_VOLUP", tint: Color.white.opacity(0.12), fg: .primary, height: 34)
            }

            // Streaming Apps Row
            HStack(spacing: 6) {
                widgetAppLink("Netflix", app: "netflix", tint: Color.red.opacity(0.35), height: 34)
                widgetAppLink("YouTube", app: "youtube", tint: Color.red.opacity(0.22), height: 34)
                widgetAppLink("Prime", app: "prime", tint: Color.cyan.opacity(0.28), height: 34)
                widgetAppLink("Hotstar", app: "hotstar", tint: Color.blue.opacity(0.32), height: 34)
            }
        }
    }

    // MARK: - Large Widget (Full Remote + Inputs + Streaming Apps)

    private var largeLayout: some View {
        VStack(spacing: 9) {
            // Header
            HStack(spacing: 6) {
                Image(systemName: "tv")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                Text("Samsung Monitor")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                widgetIconLink("sun.max.fill", url: "samsungmonitor://wake", tint: Color.yellow.opacity(0.22), fg: .yellow, width: 30, height: 26)
                widgetIconLink("power", url: "samsungmonitor://key?code=KEY_POWER", tint: Color.red.opacity(0.68), fg: .white, width: 34, height: 26)
            }

            // Direct Inputs: HDMI 1 | HDMI 2
            HStack(spacing: 8) {
                widgetTextLink("HDMI 1", url: "samsungmonitor://key?code=KEY_HDMI1", tint: Color.white.opacity(0.14), height: 30)
                widgetTextLink("HDMI 2", url: "samsungmonitor://key?code=KEY_HDMI2", tint: Color.white.opacity(0.14), height: 30)
            }

            // Streaming Apps: Netflix | YouTube | Prime | Hotstar
            HStack(spacing: 6) {
                widgetAppLink("Netflix", app: "netflix", tint: Color.red.opacity(0.35), height: 30)
                widgetAppLink("YouTube", app: "youtube", tint: Color.red.opacity(0.22), height: 30)
                widgetAppLink("Prime", app: "prime", tint: Color.cyan.opacity(0.28), height: 30)
                widgetAppLink("Hotstar", app: "hotstar", tint: Color.blue.opacity(0.32), height: 30)
            }

            // Middle: D-Pad + Volume Rocker
            HStack(spacing: 12) {
                // D-Pad Grid
                VStack(spacing: 6) {
                    widgetIconLink("chevron.up", url: "samsungmonitor://key?code=KEY_UP", tint: Color.white.opacity(0.12), fg: .primary, width: 52, height: 34)
                    HStack(spacing: 6) {
                        widgetIconLink("chevron.left", url: "samsungmonitor://key?code=KEY_LEFT", tint: Color.white.opacity(0.12), fg: .primary, width: 52, height: 38)
                        widgetTextLink("OK", url: "samsungmonitor://key?code=KEY_ENTER", tint: Color.white.opacity(0.22), width: 52, height: 38)
                        widgetIconLink("chevron.right", url: "samsungmonitor://key?code=KEY_RIGHT", tint: Color.white.opacity(0.12), fg: .primary, width: 52, height: 38)
                    }
                    widgetIconLink("chevron.down", url: "samsungmonitor://key?code=KEY_DOWN", tint: Color.white.opacity(0.12), fg: .primary, width: 52, height: 34)
                }

                // Vertical Volume Rocker
                VStack(spacing: 6) {
                    widgetIconLink("plus", url: "samsungmonitor://key?code=KEY_VOLUP", tint: Color.white.opacity(0.14), fg: .primary, height: 36)
                    widgetIconLink("speaker.slash.fill", url: "samsungmonitor://key?code=KEY_MUTE", tint: Color.white.opacity(0.10), fg: .secondary, height: 34)
                    widgetIconLink("minus", url: "samsungmonitor://key?code=KEY_VOLDOWN", tint: Color.white.opacity(0.14), fg: .primary, height: 36)
                }
                .frame(maxWidth: .infinity)
            }

            // Bottom Navigation Row
            HStack(spacing: 8) {
                widgetIconLink("arrow.uturn.backward", url: "samsungmonitor://key?code=KEY_RETURN", tint: Color.white.opacity(0.12), fg: .primary, height: 32)
                widgetIconLink("house.fill", url: "samsungmonitor://key?code=KEY_HOME", tint: Color.white.opacity(0.12), fg: .primary, height: 32)
                widgetIconLink("playpause.fill", url: "samsungmonitor://key?code=KEY_PLAY_PAUSE", tint: Color.white.opacity(0.12), fg: .primary, height: 32)
            }
        }
    }

    // MARK: - Link Helpers

    private func widgetTextLink(_ title: String, url: String, tint: Color, width: CGFloat? = nil, height: CGFloat) -> some View {
        Link(destination: URL(string: url)!) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: width == nil ? .infinity : width, minHeight: height, maxHeight: height)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint))
        }
        .buttonStyle(.plain)
    }

    private func widgetAppLink(_ title: String, app: String, tint: Color, height: CGFloat) -> some View {
        Link(destination: URL(string: "samsungmonitor://app?name=\(app)")!) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint))
        }
        .buttonStyle(.plain)
    }

    private func widgetIconLink(_ symbol: String, url: String, tint: Color, fg: Color, width: CGFloat? = nil, height: CGFloat) -> some View {
        Link(destination: URL(string: url)!) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(fg)
                .frame(maxWidth: width == nil ? .infinity : width, minHeight: height, maxHeight: height)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint))
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    @ViewBuilder
    func widgetBackground() -> some View {
        if #available(macOS 14.0, *) {
            self.containerBackground(.ultraThinMaterial, for: .widget)
        } else {
            self.background(Color.black.opacity(0.75))
        }
    }
}

struct SamsungMonitorWidget: Widget {
    let kind: String = "SamsungMonitorRemoteWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MonitorWidgetProvider()) { entry in
            SamsungMonitorWidgetView(entry: entry)
        }
        .configurationDisplayName("Samsung Monitor Remote")
        .description("Control volume, HDMI 1/2, power, and launch Netflix, YouTube, Prime, or Hotstar right from your Desktop.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

@main
struct SamsungMonitorWidgetBundle: WidgetBundle {
    var body: some Widget {
        SamsungMonitorWidget()
    }
}
