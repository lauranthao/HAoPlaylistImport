import PhotosUI
import SwiftUI
import UIKit
import WidgetKit

/// Appearance + background theme, shared by the root view
/// and the settings pages. Stored in UserDefaults through
/// @AppStorage at the use sites.
enum ThemeChoice: String, CaseIterable {
    case aurora = "极光绿"
    case nebula = "星云紫"
    case deepBlue = "深空蓝"
    case ember = "熔岩红"
    case amber = "琥珀橙"
    case graphite = "月光灰"

    var colors: [Color] {
        switch self {
        case .aurora: return [.green, .teal]
        case .nebula: return [.purple, .indigo]
        case .deepBlue: return [.blue, .cyan]
        case .ember: return [.red, .pink]
        case .amber: return [.orange, .yellow]
        case .graphite: return [.gray, .secondary]
        }
    }
}

struct SettingsTab: View {
    @ObservedObject var model: ImportModel
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @AppStorage("profileName") private var profileName = ""
    @AppStorage("profileMotto") private var profileMotto = ""
    @AppStorage("settingsIconStyle") private var iconStyle = "彩色"

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        ProfilePage()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 52, height: 52)
                                .background(Color.secondary.opacity(0.14), in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profileName.isEmpty ? "设置名字" : profileName)
                                    .font(.headline)
                                Text(profileMotto.isEmpty ? "添加座右铭" : profileMotto)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section {
                    NavigationLink {
                        MusicServicesPage(model: model)
                    } label: {
                        settingRow(symbol: "link", color: .green, title: "音乐服务",
                                   value: "Apple Music")
                    }
                    NavigationLink {
                        PreferencesPage(model: model, player: player)
                    } label: {
                        settingRow(symbol: "gearshape.fill", color: .gray,
                                   title: "偏好配置", value: "")
                    }
                    NavigationLink {
                        BackgroundThemePage()
                    } label: {
                        settingRow(symbol: "circle.grid.3x3.fill", color: .purple,
                                   title: "背景主题", value: "")
                    }
                    NavigationLink {
                        WidgetPage(store: store, player: player)
                    } label: {
                        settingRow(symbol: "square.grid.2x2.fill", color: .orange,
                                   title: "桌面组件", value: "")
                    }
                }
                Section {
                    NavigationLink {
                        TutorialPage()
                    } label: {
                        settingRow(symbol: "book.fill", color: .orange,
                                   title: "教程引导", value: "")
                    }
                    NavigationLink {
                        AboutPage()
                    } label: {
                        settingRow(symbol: "person.crop.circle.fill", color: .blue,
                                   title: "关于作者", value: "")
                    }
                    ShareLink(item: "HAo 歌单导入：把各平台歌单免费搬到 Apple Music") {
                        settingRow(symbol: "heart.fill", color: .pink,
                                   title: "分享应用", value: "")
                    }
                }
                Section {
                    VStack(spacing: 2) {
                        Text("版本 0.1.0 build 10").font(.caption)
                        Text("全部功能免费，无会员、无内购、无付费墙。")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("发行人：HAo Studio")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("设置")
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        }
    }

    private func settingRow(symbol: String, color: Color,
                            title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.caption.bold())
                .foregroundStyle(iconStyle == "单色" ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
                .frame(width: 30, height: 30)
                .background(iconStyle == "单色"
                            ? Color.secondary.opacity(0.25)
                            : color.opacity(iconStyle == "柔和" ? 0.55 : 1),
                            in: Circle())
            Text(title)
            Spacer()
            if !value.isEmpty {
                Text(value).foregroundStyle(.secondary)
            }
        }
    }
}

struct ProfilePage: View {
    @AppStorage("profileName") private var name = ""
    @AppStorage("profileMotto") private var motto = ""

    var body: some View {
        Form {
            Section("名字") {
                TextField("你的名字", text: $name)
            }
            Section("座右铭") {
                TextField("添加座右铭", text: $motto)
            }
        }
        .navigationTitle("设置名字")
    }
}

struct MusicServicesPage: View {
    @ObservedObject var model: ImportModel
    @ObservedObject private var lastfm = LastFMService.shared
    @AppStorage("playMode") private var playMode = "本应用"
    @Environment(\.openURL) private var openURL
    @State private var keyInput = ""
    @State private var secretInput = ""

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "link")
                        .font(.caption.bold()).foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.green, in: Circle())
                    Text("Apple Music")
                    Spacer()
                    Text(model.appleMusic.authorized ? "已连接" : "未连接")
                        .foregroundStyle(.secondary)
                }
                Text(model.appleMusic.statusText)
                    .font(.caption).foregroundStyle(.secondary)
                if !model.appleMusic.authorized {
                    Button("连接 Apple Music") {
                        Task { await model.appleMusic.requestAuthorization() }
                    }
                }
            }
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption.bold()).foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.red, in: Circle())
                    Text("Last.fm")
                    Spacer()
                    Text(lastfm.connected
                         ? (lastfm.username.isEmpty ? "已连接" : lastfm.username)
                         : "未连接")
                        .foregroundStyle(.secondary)
                }
                Text("用你自己的 API Key 记录播放（Scrobble）。在 last.fm/api/account/create 免费申请，Key 和 Secret 只存在本机钥匙串。")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("API Key", text: $keyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Shared Secret", text: $secretInput)
                HStack {
                    Button("保存 Key") {
                        lastfm.apiKey = keyInput.trimmingCharacters(
                            in: .whitespacesAndNewlines)
                        lastfm.apiSecret = secretInput.trimmingCharacters(
                            in: .whitespacesAndNewlines)
                        lastfm.status = "已保存，点连接去 Last.fm 同意授权"
                    }
                    .disabled(keyInput.isEmpty || secretInput.isEmpty)
                    Spacer()
                    Link("申请 Key",
                         destination: URL(string:
                            "https://www.last.fm/api/account/create")!)
                        .font(.caption)
                }
                if lastfm.connected {
                    Toggle("记录播放（Scrobble）", isOn: $lastfm.enabled)
                    if lastfm.pendingCount > 0 {
                        Text("\(lastfm.pendingCount) 条记录待同步，下次播放成功时自动补发。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("断开 Last.fm", role: .destructive) {
                        lastfm.disconnect()
                    }
                } else {
                    Button("连接 Last.fm") {
                        Task {
                            if let url = await lastfm.beginConnect() {
                                openURL(url)
                            }
                        }
                    }
                    Button("已在浏览器同意，完成连接") {
                        Task { await lastfm.finishConnect() }
                    }
                }
                if !lastfm.status.isEmpty {
                    Text(lastfm.status).font(.caption)
                        .foregroundStyle(.secondary)
                }
                TextField("Last.fm 用户名", text: $lastfm.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !lastfm.username.isEmpty,
                   let url = URL(string:
                    "https://www.last.fm/user/\(lastfm.username)") {
                    Link("打开我的 Last.fm", destination: url)
                }
            }
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "play.fill")
                        .font(.caption.bold()).foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.blue, in: Circle())
                    Text("播放方式")
                }
                Picker("播放方式", selection: $playMode) {
                    Text("本应用").tag("本应用")
                    Text("Apple Music").tag("Apple Music")
                }
                .pickerStyle(.segmented)
                Text(playMode == "本应用"
                     ? "在本应用内播放，迷你条和播放页可用。"
                     : "点歌时跳到 Apple Music 播放。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("音乐服务")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .task {
            await model.appleMusic.refreshStatus()
            keyInput = lastfm.apiKey
            secretInput = lastfm.apiSecret
        }
    }
}

struct PreferencesPage: View {
    @ObservedObject var model: ImportModel
    @ObservedObject var player: PlayerEngine
    @AppStorage("appearance") private var appearance = "跟随系统"
    @AppStorage("settingsIconStyle") private var iconStyle = "彩色"
    @AppStorage("miniNextButton") private var miniNextButton = true
    @State private var cacheText = ""
    @State private var iconNote = ""

    var body: some View {
        List {
            Section("外观") {
                Picker("外观", selection: $appearance) {
                    Text("跟随系统").tag("跟随系统")
                    Text("浅色").tag("浅色")
                    Text("深色").tag("深色")
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 8) {
                    Text("App 图标")
                    HStack(spacing: 12) {
                        iconChoice(name: nil, label: "默认", color: .pink)
                        iconChoice(name: "AltIconPurple", label: "紫色",
                                   color: .purple)
                        iconChoice(name: "AltIconTeal", label: "青色",
                                   color: .teal)
                        iconChoice(name: "AltIconDark", label: "黑色",
                                   color: .black)
                    }
                    if !iconNote.isEmpty {
                        Text(iconNote).font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("设置页图标")
                        Spacer()
                        ForEach([Color.green, .purple, .yellow, .pink], id: \.self) { color in
                            Circle().fill(color).frame(width: 18, height: 18)
                        }
                    }
                    Picker("设置页图标", selection: $iconStyle) {
                        Text("彩色").tag("彩色")
                        Text("单色").tag("单色")
                        Text("柔和").tag("柔和")
                    }
                    .pickerStyle(.segmented)
                }
            }
            Section("迷你播放器") {
                Toggle("下一首按钮", isOn: $miniNextButton)
                HStack(spacing: 10) {
                    Image(systemName: "music.note")
                        .foregroundStyle(.pink)
                        .frame(width: 40, height: 40)
                        .background(Color.pink.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 8))
                    Text(player.current?.title ?? "还没播放")
                        .lineLimit(1)
                    Spacer()
                    Button {
                        player.toggle()
                    } label: {
                        Image(systemName: player.isPlaying
                              ? "pause.fill" : "play.fill")
                    }
                    .disabled(player.current == nil)
                    if miniNextButton {
                        Button { player.next() } label: {
                            Image(systemName: "forward.fill")
                        }
                        .disabled(player.current == nil)
                    }
                }
                .padding(.vertical, 2)
            }
            Section("匹配") {
                Stepper("最低匹配分：\(model.minScore)",
                        value: $model.minScore, in: 0...100, step: 5)
                    .onChange(of: model.minScore) { model.applyMinScore() }
                Text("90 分以上基本是同一版；70-89 多半对但专辑或时长有出入；手动选的不受最低分影响。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("通用") {
                LabeledContent("语言", value: "简体中文（当前仅简体）")
                HStack {
                    Text("缓存")
                    Text(cacheText).foregroundStyle(.secondary)
                    Spacer()
                    Button("清理") { clearCache() }
                }
            }
        }
        .navigationTitle("偏好配置")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .task { cacheText = Self.cacheSizeText() }
    }

    private func iconChoice(name: String?, label: String,
                            color: Color) -> some View {
        Button {
            guard UIApplication.shared.supportsAlternateIcons else {
                iconNote = "当前签名不支持换图标"
                return
            }
            UIApplication.shared.setAlternateIconName(name) { error in
                iconNote = error == nil ? "已换成\(label)图标"
                    : "换图标失败，当前签名可能不支持"
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "music.note")
                    .font(.title3).foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(color,
                                in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11)
                        .stroke(UIApplication.shared.alternateIconName == name
                                ? Color.pink : .clear, lineWidth: 2))
                Text(label).font(.caption2).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
    }

    private static func cacheSizeText() -> String {
        let cache = FileManager.default.urls(for: .cachesDirectory,
                                             in: .userDomainMask)[0]
        var total: Int64 = 0
        if let walker = FileManager.default.enumerator(
            at: cache, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in walker {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?
                    .fileSize ?? 0)
            }
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    private func clearCache() {
        let cache = FileManager.default.urls(for: .cachesDirectory,
                                             in: .userDomainMask)[0]
        if let items = try? FileManager.default.contentsOfDirectory(
            at: cache, includingPropertiesForKeys: nil) {
            for item in items { try? FileManager.default.removeItem(at: item) }
        }
        URLCache.shared.removeAllCachedResponses()
        cacheText = Self.cacheSizeText()
    }
}

struct BackgroundThemePage: View {
    @AppStorage("bgEffect") private var effect = true
    @AppStorage("bgStyle") private var style = "色彩渐变"
    @AppStorage("bgIntensity") private var intensity = 0.6
    @AppStorage("bgRange") private var range = 0.6
    @AppStorage("bgTheme") private var theme = ThemeChoice.ember.rawValue
    @AppStorage("bgCustomVersion") private var customVersion = 0
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var note = ""

    static var customURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir.appendingPathComponent("custom-background.jpg")
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: $effect) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("背景效果")
                        Text("启用或禁用背景主题效果")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Text("背景样式").font(.headline)
                Picker("背景样式", selection: $style) {
                    Text("色彩渐变").tag("色彩渐变")
                    Text("自定义背景").tag("自定义背景")
                }
                .pickerStyle(.segmented)
                .disabled(!effect)
                if style == "自定义背景" {
                    PhotosPicker(selection: $pickedPhoto,
                                 matching: .images) {
                        Label(customVersion > 0 ? "换一张背景图" : "选一张背景图",
                              systemImage: "photo")
                    }
                    .disabled(!effect)
                    if customVersion > 0 {
                        Button("去掉自定义背景", role: .destructive) {
                            try? FileManager.default.removeItem(
                                at: Self.customURL)
                            customVersion = 0
                            note = "已去掉，回到色彩渐变"
                            style = "色彩渐变"
                        }
                    }
                    Text("背景图只存在本机；色彩强度控制它有多明显，渐变范围控制铺多满。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                sliderRow(title: "色彩强度", value: $intensity)
                sliderRow(title: "渐变范围", value: $range)
            }
            Section("主题选择") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                    GridItem(.flexible())], spacing: 14) {
                    ForEach(ThemeChoice.allCases, id: \.rawValue) { choice in
                        Button { theme = choice.rawValue } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(LinearGradient(
                                        colors: choice.colors,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing))
                                    .frame(width: 64, height: 64)
                                    .overlay(Circle().stroke(
                                        theme == choice.rawValue ? Color.primary : .clear,
                                        lineWidth: 2))
                                Text(choice.rawValue).font(.caption)
                                    .foregroundStyle(.primary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.secondary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .disabled(!effect)
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("背景主题")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .onChange(of: pickedPhoto) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data),
                   let jpeg = image.jpegData(compressionQuality: 0.85) {
                    try? jpeg.write(to: Self.customURL, options: .atomic)
                    customVersion += 1
                    note = "背景图已保存，全应用生效"
                } else {
                    note = "这张图读不到，换一张试试"
                }
            }
        }
    }

    private func sliderRow(title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(value.wrappedValue * 100))%")
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: 0...1)
                .disabled(!effect)
        }
    }
}

struct WidgetPage: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var note = ""

    private var snapshot: WidgetSnapshot { WidgetShared.load() }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "music.note")
                            .foregroundStyle(.pink)
                            .frame(width: 44, height: 44)
                            .background(Color.pink.opacity(0.14),
                                        in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(snapshot.title.isEmpty
                                 ? "正在播放" : snapshot.title)
                                .font(.headline).lineLimit(1)
                            Text(snapshot.title.isEmpty
                                 ? "歌名 · 歌手"
                                 : "\(snapshot.artist) · \(snapshot.album)")
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: snapshot.isPlaying
                              ? "waveform" : "pause.fill")
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 18))
                    Text("组件当前数据：资料库 \(snapshot.songCount) 首 · \(snapshot.playlistCount) 个歌单"
                         + (snapshot.recentTitles.isEmpty ? ""
                            : " · 最近 \(snapshot.recentTitles.prefix(2).joined(separator: "、"))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("怎么添加") {
                Text("长按桌面空白处 → 左上角 + → 搜「HAo 歌单导入」→ 选小号或中号组件。锁屏组件在锁屏编辑里添加。点组件会回到本应用。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("立即同步组件数据") {
                    store.syncWidget(current: player.current,
                                     isPlaying: player.isPlaying)
                    WidgetCenter.shared.reloadAllTimelines()
                    note = WidgetShared.groupAvailable
                        ? "已同步，桌面组件稍等几秒刷新"
                        : "当前签名读不到共享区，组件可能只显示空状态"
                }
                if !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Text(WidgetShared.groupAvailable
                     ? "组件数据来自本应用播放和资料库，每次播放、暂停、切歌都会同步。"
                     : "当前安装签名剥掉了共享权限，组件装上也读不到播放状态，只会显示空状态；换正式签名后自动恢复。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("桌面组件")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .task { store.syncWidget(current: player.current,
                                 isPlaying: player.isPlaying) }
    }
}

struct TutorialPage: View {
    var body: some View {
        List {
            step(1, "连接 Apple Music",
                 "设置 → 音乐服务，先授权并确认有订阅。")
            step(2, "复制歌单链接",
                 "在 Spotify、网易云、QQ、酷狗、酷我、波点、汽水里分享歌单，复制链接。")
            step(3, "歌单迁移",
                 "宝藏库 → 歌单迁移，粘贴链接或扫码，核对每首的匹配分。")
            step(4, "建歌单",
                 "点建同名歌单，没成功的在导入记录里重试。")
            step(5, "听歌",
                 "资料库点歌单播放，迷你条点开是播放页，点封面看逐字歌词。")
        }
        .navigationTitle("教程引导")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
    }

    private func step(_ number: Int, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.headline.bold()).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.pink, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(body).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct AboutPage: View {
    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.largeTitle).foregroundStyle(.pink)
                    Text("HAo 歌单导入").font(.headline)
                    Text("把各平台歌单免费搬到 Apple Music，顺手管资料库、听歌、看回忆。")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                LabeledContent("版本", value: "0.1.0 build 10")
                LabeledContent("发行人", value: "HAo Studio")
                Text("全部功能免费，无会员、无内购、无付费墙。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("关于作者")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
    }
}
