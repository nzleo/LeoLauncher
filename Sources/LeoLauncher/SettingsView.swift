import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var store: LauncherStore

    @State private var includeHidden = false

    var body: some View {
        TabView {
            general.tabItem { Label("通用", systemImage: "gear") }
            appearance.tabItem { Label("外观", systemImage: "paintpalette") }
            shortcuts.tabItem { Label("快捷键", systemImage: "keyboard") }
            categories.tabItem { Label("分类", systemImage: "tag") }
            sync.tabItem { Label("同步", systemImage: "icloud") }
            about.tabItem { Label("关于", systemImage: "info.circle") }
        }
        .frame(width: 620, height: 620)
    }

    private var general: some View {
        Form {
            Toggle("登录时启动", isOn: Binding(
                get: { store.state.launchAtLogin },
                set: { store.updateLaunchAtLogin($0) }
            ))
            Toggle("在 Dock 中显示", isOn: Binding(
                get: { store.state.showInDock },
                set: { store.updateShowInDock($0) }
            ))
            Picker("应用标签", selection: Binding(
                get: { store.state.hideAppNames },
                set: { store.updateHideNames($0) }
            )) {
                Text("只显示图标").tag(true)
                Text("显示图标和名字").tag(false)
            }
            .pickerStyle(.segmented)
            Text("只显示图标时，鼠标移到图标上仍会看到名字。")
                .foregroundStyle(.secondary)
            Toggle("显示不常用系统工具", isOn: Binding(
                get: { store.state.showObscureSystemApps },
                set: { store.updateShowObscure($0) }
            ))
            LabeledContent("图标大小") {
                Slider(value: Binding(
                    get: { store.state.iconSize },
                    set: { store.updateIconSize($0) }
                ), in: 44...72, step: 4)
                .frame(width: 180)
                Text("\(Int(store.state.iconSize))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var appearance: some View {
        AppearancePane(store: store)
    }

    private var shortcuts: some View {
        ShortcutsPane(store: store)
    }

    private var categories: some View {
        List {
            Section {
                Text("认不出的应用会进「待分」。拖到别的分区后，按 Bundle ID 记住，并随 iCloud 同步。你的分法永远优先于默认规则。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Toggle("查看所有应用（含已隐藏）", isOn: $includeHidden)
            ForEach(includeHidden ? store.groups(for: store.apps) : store.grouped, id: \.0) { category, apps in
                Section(category.title) {
                    ForEach(apps) { app in
                        HStack {
                            AppIcon(url: app.url, size: 24)
                            Text(app.name)
                            if includeHidden, store.state.hiddenBundleIDs.contains(app.bundleID) {
                                Text("已隐藏").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(sourceLabel(app.source))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .contextMenu {
                            ForEach(AppCategory.boardOrder) { item in
                                Button(item.title) { store.reassign(app, to: item) }
                            }
                            if store.state.hiddenBundleIDs.contains(app.bundleID) {
                                Button("恢复显示") { store.unhide(app.bundleID) }
                            } else {
                                Button("隐藏", role: .destructive) { store.hideApp(app) }
                            }
                        }
                    }
                }
            }
            if !includeHidden && !store.state.hiddenBundleIDs.isEmpty {
                Section("已隐藏") {
                    ForEach(store.state.hiddenBundleIDs, id: \.self) { id in
                        HStack {
                            Text(store.apps.first(where: { $0.bundleID == id })?.name ?? id)
                            Spacer()
                            Button("恢复") { store.unhide(id) }
                        }
                    }
                }
            }
        }
    }

    private var sync: some View {
        Form {
            LabeledContent("iCloud") {
                Text(LauncherProfile.preview ? "试用布局仅保存在本机" : (store.iCloudAvailable ? "已登录，分类随 Apple 账号同步" : "未检测到 iCloud 云盘"))
            }
            LabeledContent("最近同步") {
                Text(store.lastSyncedAt?.formatted(date: .omitted, time: .standard) ?? "尚未同步")
            }
            Button(LauncherProfile.preview ? "保存试用布局" : "立即同步") {
                store.persistNow()
            }
            Button(LauncherProfile.preview ? "重新读取试用布局" : "从 iCloud 重新加载") {
                Task { await store.reloadFromCloud() }
            }
            Button(store.isClassifying ? "正在智能分类…" : "对未知应用重新分类") {
                store.reclassifyUnknown()
            }
            .disabled(store.isClassifying)
            Text("分类顺序：你拖过的 > 内置目录 > App Store 类型 / 本机智能（有才用）> 名字规则。认不出的进「待分」，不会偷偷塞进「系统」。")
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .padding()
    }

    private var about: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
            Text(LauncherProfile.folder)
                .font(LeoFont.title(22))
            Text("空间分区启动器")
                .foregroundStyle(.secondary)
            Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(LauncherProfile.preview ? "试用布局单独保存在本机。" : "每个应用只进一个分区。拖一下就能改。iCloud 跟着走。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .padding(.top, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sourceLabel(_ source: ClassificationSource) -> String {
        switch source {
        case .user: "手动"
        case .catalog: "目录"
        case .heuristic: "规则"
        case .itunes: "商店"
        case .model: "模型"
        case .fallback: "待分"
        }
    }
}

private struct ShortcutsPane: View {
    @Bindable var store: LauncherStore
    @State private var recording: HotKeySlot?
    @State private var errorText: String?

    var body: some View {
        Form {
            Section("全局快捷键") {
                LabeledContent("主界面") {
                    HStack(spacing: 8) {
                        HotKeyRecorderButton(
                            combo: store.mainHotKey,
                            isRecording: recording == .main
                        ) {
                            toggleRecording(.main)
                        }
                        if store.state.mainHotKey != nil, store.state.mainHotKey != .defaultMain {
                            Button("默认") {
                                recording = nil
                                store.resetMainHotKey()
                                errorText = nil
                            }
                        }
                    }
                }
                LabeledContent("搜索优先") {
                    HStack(spacing: 8) {
                        HotKeyRecorderButton(
                            combo: store.searchHotKey,
                            isRecording: recording == .search
                        ) {
                            toggleRecording(.search)
                        }
                        if store.state.searchHotKey != nil, store.state.searchHotKey != .defaultSearch {
                            Button("默认") {
                                recording = nil
                                store.resetSearchHotKey()
                                errorText = nil
                            }
                        }
                    }
                }

                if let errorText {
                    Text(errorText)
                        .foregroundStyle(.red)
                }

                if store.usesCustomHotKeys {
                    Button("恢复默认快捷键") {
                        recording = nil
                        store.resetHotKeys()
                        errorText = nil
                    }
                }

                Text("默认主界面 \(HotKeyCombo.defaultMain.display)，搜索 \(HotKeyCombo.defaultSearch.display)。点击后按下新组合；录制时会暂时关掉全局快捷键，避免一按就弹出。系统无法区分左/右 Shift，两边都可以。Esc 取消录制。")
                    .foregroundStyle(.secondary)
            }

            Section("启动器内") {
                LabeledContent("关闭") { Text("Esc 或点击空白") }
                LabeledContent("搜索") { Text("打开后直接打字，支持拼音") }
                LabeledContent("打开选中") { Text("Enter") }
                LabeledContent("排序") { Text("右上角：分类 / 颜色 / 时间") }
            }

            Section("外部触发") {
                LabeledContent("URL Scheme") { Text("\(LauncherProfile.urlScheme)://show") }
                Text("触控板手势可绑定到 \(LauncherProfile.urlScheme)://show，兼容 BetterTouchTool / TourBox。")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .background {
            HotKeyCaptureProbe(isActive: recording != nil, onEvent: handleCapture)
        }
        .onChange(of: recording) { _, slot in
            if slot != nil {
                AppDelegate.shared?.dismissOverlayForHotKeyCapture()
                SettingsWindowController.shared.makeKeyForCapture()
                HotKeyCenter.shared.beginCapture()
            } else {
                HotKeyCenter.shared.endCapture()
            }
        }
        .onDisappear {
            recording = nil
            HotKeyCenter.shared.endCapture()
        }
    }

    private func toggleRecording(_ slot: HotKeySlot) {
        errorText = nil
        if recording == slot {
            recording = nil
            HotKeyCenter.shared.endCapture()
            return
        }
        AppDelegate.shared?.dismissOverlayForHotKeyCapture()
        SettingsWindowController.shared.makeKeyForCapture()
        HotKeyCenter.shared.beginCapture()
        recording = slot
    }

    private func handleCapture(_ event: NSEvent) -> Bool {
        guard recording != nil else { return false }
        if event.keyCode == HotKeyCombo.escapeKeyCode {
            recording = nil
            errorText = nil
            return true
        }
        guard let combo = HotKeyCombo(event: event) else { return true }
        if let error = combo.validationError {
            errorText = error
            return true
        }
        let result: String?
        switch recording {
        case .main:
            result = store.updateMainHotKey(combo)
        case .search:
            result = store.updateSearchHotKey(combo)
        case .none:
            return false
        }
        if let result {
            errorText = result
            return true
        }
        errorText = nil
        recording = nil
        return true
    }
}

private struct AppearancePane: View {
    @Bindable var store: LauncherStore
    @State private var pickingWallpaper = false

    var body: some View {
        Form {
            Section("启动器背景") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 10)], spacing: 10) {
                    ForEach(OverlayStyle.allCases) { style in
                        StylePreviewCard(
                            style: style,
                            selected: store.overlayStyle == style
                        ) {
                            store.updateOverlayStyle(style)
                        }
                    }
                }
                .padding(.vertical, 4)
                Text("玻璃和毛玻璃会透出桌面；墨色是夜间深色面板。打开启动器即可立刻看到效果。")
                    .foregroundStyle(.secondary)
            }

            Section("墙纸") {
                HStack(alignment: .center, spacing: 14) {
                    wallpaperThumb
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Button(store.wallpaperImage == nil ? "选择墙纸…" : "更换墙纸…") {
                                pickingWallpaper = true
                            }
                            if store.wallpaperImage != nil {
                                Button("清除", role: .destructive) {
                                    store.clearWallpaper()
                                }
                            }
                        }
                        Text("半透明叠在桌面上，可和上面四种背景一起用。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                if store.wallpaperImage != nil {
                    LabeledContent("墙纸浓度") {
                        Slider(
                            value: Binding(
                                get: { store.wallpaperOpacity },
                                set: { store.updateWallpaperOpacity($0) }
                            ),
                            in: 0.2...0.9,
                            step: 0.05
                        )
                        .frame(width: 180)
                        Text("\(Int(store.wallpaperOpacity * 100))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }

            Section("左上角") {
                LabeledContent("招呼语") {
                    HStack {
                        TextField("嗨 \(SystemIdentity.preferredName)", text: Binding(
                            get: { store.greeting },
                            set: { store.updateGreeting($0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        if store.usesCustomGreeting {
                            Button("用系统名字") {
                                store.resetGreeting()
                            }
                        }
                    }
                }
                Text("默认读取这台 Mac 的用户全名（不是电脑名，也不是写死的 Leo）。现在识别为「\(SystemIdentity.preferredName)」。")
                    .foregroundStyle(.secondary)
            }

            Section("世界名言") {
                Toggle("打开启动器时显示一句名言", isOn: Binding(
                    get: { store.quoteMode != .off },
                    set: { store.updateQuoteMode($0 ? .both : .off) }
                ))
                if store.quoteMode != .off {
                    Picker("语言", selection: Binding(
                        get: { store.quoteMode },
                        set: { store.updateQuoteMode($0) }
                    )) {
                        Text("中英双语").tag(QuoteMode.both)
                        Text("仅中文").tag(QuoteMode.chinese)
                        Text("仅英文").tag(QuoteMode.english)
                    }
                    .pickerStyle(.segmented)
                    Text("显示在底部分类栏里，不占应用区域。内置 \(QuoteBook.all.count) 句中英名言，存在软件里本地轮换，不联网，也没有云端文库。")
                        .foregroundStyle(.secondary)
                }
            }

            Section("设置窗口") {
                Picker("配色", selection: Binding(
                    get: { store.state.appearance },
                    set: { store.updateAppearance($0) }
                )) {
                    Text("跟随系统").tag("system")
                    Text("深色").tag("dark")
                    Text("浅色").tag("light")
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .padding()
        .fileImporter(
            isPresented: $pickingWallpaper,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                store.importWallpaper(from: url)
            }
        }
    }

    @ViewBuilder
    private var wallpaperThumb: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
            if let image = store.wallpaperImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 72, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
        }
    }
}

private struct StylePreviewCard: View {
    var style: OverlayStyle
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    preview
                    VStack(alignment: .leading, spacing: 3) {
                        Capsule().fill(.white.opacity(0.55)).frame(width: 28, height: 4)
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.35)).frame(width: 10, height: 10)
                            RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.28)).frame(width: 10, height: 10)
                            RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.2)).frame(width: 10, height: 10)
                        }
                    }
                    .padding(8)
                }
                .frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(selected ? Ink.copper : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1)
                }

                Text(style.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(style.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Ink.copper.opacity(0.12) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .help(style.subtitle)
    }

    @ViewBuilder
    private var preview: some View {
        switch style {
        case .glass:
            LinearGradient(
                colors: [
                    Color(red: 0.72, green: 0.84, blue: 0.92).opacity(0.85),
                    Color(red: 0.55, green: 0.62, blue: 0.78).opacity(0.55)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(Color.white.opacity(0.28))
        case .frosted:
            LinearGradient(
                colors: [
                    Color(red: 0.42, green: 0.46, blue: 0.52),
                    Color(red: 0.22, green: 0.24, blue: 0.28)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .overlay(Color.white.opacity(0.12))
        case .transparent:
            Checkerboard()
                .opacity(0.55)
                .background(Color(red: 0.35, green: 0.55, blue: 0.42))
        case .ink:
            Ink.paper
                .overlay(
                    RadialGradient(
                        colors: [Ink.copper.opacity(0.35), .clear],
                        center: .topLeading,
                        startRadius: 4,
                        endRadius: 70
                    )
                )
        }
    }
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 7
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = 0
                var col = 0
                while x < size.width {
                    if (row + col).isMultiple(of: 2) {
                        context.fill(
                            Path(CGRect(x: x, y: y, width: cell, height: cell)),
                            with: .color(.white.opacity(0.28))
                        )
                    }
                    x += cell
                    col += 1
                }
                y += cell
                row += 1
            }
        }
    }
}
