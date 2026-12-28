import SwiftUI
import WidgetKit

/// Home-screen widget: now playing + library counts +
/// recent songs, read from the App Group snapshot the app
/// writes on every play and library load. Tapping opens
/// the app. If a self-signed install stripped the App
/// Group entitlement the snapshot stays empty and the
/// widget says to open the app once — no fake data.
struct HAoEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
    var cover: UIImage?
}

struct HAoProvider: TimelineProvider {
    func placeholder(in context: Context) -> HAoEntry {
        HAoEntry(date: Date(), snapshot: WidgetSnapshot(), cover: nil)
    }

    func getSnapshot(in context: Context,
                     completion: @escaping (HAoEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context,
                     completion: @escaping (Timeline<HAoEntry>) -> Void) {
        let next = Calendar.current.date(byAdding: .minute,
                                         value: 30, to: Date()) ?? Date()
        completion(Timeline(entries: [entry()], policy: .after(next)))
    }

    private func entry() -> HAoEntry {
        var cover: UIImage?
        if let url = WidgetShared.coverURL,
           let data = try? Data(contentsOf: url) {
            cover = UIImage(data: data)
        }
        return HAoEntry(date: Date(), snapshot: WidgetShared.load(),
                        cover: cover)
    }
}

struct HAoWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: HAoEntry

    private var snapshot: WidgetSnapshot { entry.snapshot }
    private var hasSong: Bool { !snapshot.title.isEmpty }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                Image(systemName: snapshot.isPlaying
                      ? "waveform" : "music.note")
                    .font(.title3)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Text(hasSong ? snapshot.title : "HAo 歌单导入")
                        .font(.headline).lineLimit(1)
                    Text(hasSong ? snapshot.artist : "打开应用同步")
                        .font(.caption).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .systemSmall:
                small
            default:
                medium
            }
        }
        .widgetURL(URL(string: "haoimport://open"))
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var coverView: some View {
        Group {
            if let cover = entry.cover {
                Image(uiImage: cover).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.pink.opacity(0.25)
                    Image(systemName: "music.note").foregroundStyle(.pink)
                }
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            coverView
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(hasSong ? snapshot.title : "还没播放")
                .font(.subheadline.bold()).lineLimit(1)
            Text(hasSong ? snapshot.artist
                 : "打开应用播一首，这里会显示")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
            Label("\(snapshot.songCount) 首 · \(snapshot.playlistCount) 个歌单",
                  systemImage: "music.note.list")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(spacing: 12) {
            coverView
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: snapshot.isPlaying
                          ? "waveform" : "pause.fill")
                        .foregroundStyle(.pink)
                    Text(snapshot.isPlaying ? "正在播放" : "已暂停")
                        .font(.caption.bold()).foregroundStyle(.pink)
                }
                Text(hasSong ? snapshot.title : "还没播放")
                    .font(.headline).lineLimit(1)
                Text(hasSong ? "\(snapshot.artist) · \(snapshot.album)"
                     : "打开应用播一首，这里会显示")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text("资料库 \(snapshot.songCount) 首 · \(snapshot.albumCount) 专辑 · \(snapshot.artistCount) 艺人 · \(snapshot.playlistCount) 歌单")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                if !snapshot.recentTitles.isEmpty {
                    Text("最近：\(snapshot.recentTitles.prefix(3).joined(separator: "、"))")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct HAoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoPlaylistImportWidget",
                            provider: HAoProvider()) { entry in
            HAoWidgetView(entry: entry)
        }
        .configurationDisplayName("正在播放")
        .description("显示当前歌曲、资料库数量和最近播放，点开回到应用。")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct HAoWidgetBundle: WidgetBundle {
    var body: some Widget { HAoWidget() }
}
