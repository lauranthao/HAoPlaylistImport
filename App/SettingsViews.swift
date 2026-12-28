import SwiftUI
import UIKit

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
                        PreferencesPage(model: model)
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
                        WidgetPage()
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
                        Text("版本 0.1.0 build 6").font(.caption)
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
    @AppStorage("lastfmUser") private var lastfmUser = ""
    @AppStorage("lastfmEnabled") private var lastfmEnabled = false
    @AppStorage("playMode") private var playMode = "本应用"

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
                    Text(lastfmUser.isEmpty ? "未连接" : lastfmUser)
                        .foregroundStyle(.secondary)
                }
                TextField("Last.fm 用户名", text: $lastfmUser)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("记录播放（Scrobble）", isOn: $lastfmEnabled)
                Text("填用户名后可在 Last.fm 查看你的听歌记录；同步需要你在 Last.fm 授权，本应用不保存密码。")
                    .font(.caption).foregroundStyle(.secondary)
                if !lastfmUser.isEmpty,
                   let url = URL(string: "https://www.last.fm/user/\(lastfmUser)") {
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
        .task { await model.appleMusic.refreshStatus() }
    }
}

struct PreferencesPage: View {
    @ObservedObject var model: ImportModel
    @AppStorage("appearance") private var appearance = "跟随系统"
    @AppStorage("settingsIconStyle") private var iconStyle = "彩色"
    @AppStorage("miniNextButton") private var miniNextButton = true
    @State private var cacheText = ""

    var body: some View {
        List {
            Section("外观") {
                Picker("外观", selection: $appearance) {
                    Text("跟随系统").tag("跟随系统")
                    Text("浅色").tag("浅色")
                    Text("深色").tag("深色")
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("App 图标")
                    Spacer()
                    Image(systemName: "music.note.list")
                        .font(.title2).foregroundStyle(.pink)
                        .frame(width: 44, height: 44)
                        .background(Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 10))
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
                    Text("午夜漫游")
                    Spacer()
                    Image(systemName: "play.fill")
                    if miniNextButton {
                        Image(systemName: "forward.fill")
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
                LabeledContent("语言", value: "简体中文")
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
                            Text("正在播放").font(.headline)
                            Text("歌名 · 歌手").font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "play.fill")
                        Image(systemName: "forward.fill")
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 18))
                    Text("桌面组件预览")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("自签安装会剥掉组件需要的 App Group 权限，桌面组件装上也读不到播放状态，所以这一版不放假组件。等有正式签名再加。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("桌面组件")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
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
                LabeledContent("版本", value: "0.1.0 build 6")
                LabeledContent("发行人", value: "HAo Studio")
                Text("全部功能免费，无会员、无内购、无付费墙。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("关于作者")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
    }
}
