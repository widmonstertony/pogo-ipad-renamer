import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: OrganizerModel
    @State private var selection: Section = .overview

    enum Section: String, CaseIterable, Identifiable {
        case overview, activity, settings
        var id: String { rawValue }
    }

    var body: some View {
        NavigationSplitView {
            List {
                sidebarButton(.overview, model.text("總覽", "Overview"), "rectangle.grid.2x2")
                sidebarButton(.activity, model.text("識別結果", "Recognition"), "text.viewfinder")
                sidebarButton(.settings, model.text("設定", "Settings"), "gearshape")
            }
            .navigationTitle("Pokémon GO")
        } detail: {
            switch selection {
            case .overview: OverviewView()
            case .activity: RecognitionView()
            case .settings: SettingsView()
            }
        }
        .alert(model.text("無法完成操作", "Unable to complete the action"), isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button(model.text("好", "OK"), role: .cancel) { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }

    private func sidebarButton(_ section: Section, _ title: String, _ icon: String) -> some View {
        Button {
            selection = section
        } label: {
            Label(title, systemImage: icon)
                .foregroundStyle(selection == section ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

private struct OverviewView: View {
    @EnvironmentObject private var model: OrganizerModel

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                connectionHeader
                controls
                previewCard
                statusCard
                counters
            }
            .padding(24)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(model.text("任務總覽", "Task Overview"))
    }

    private var connectionHeader: some View {
        HStack(spacing: 14) {
            Image(systemName: model.state.mcp_reachable ? "ipad.and.iphone" : "wifi.exclamationmark")
                .font(.title2)
                .foregroundStyle(model.state.mcp_reachable ? .green : .orange)
                .frame(width: 44, height: 44)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(model.state.mcp_reachable ? model.text("iPad 已連線", "iPad connected") : model.text("等待本機 MCP", "Waiting for local MCP"))
                    .font(.headline)
                Text(model.state.mcp_version.isEmpty ? "127.0.0.1:8090" : model.state.mcp_version)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusPill(status: model.state.status)
        }
        .card()
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(model.text("即時畫面", "Live Screen"), systemImage: "rectangle.inset.filled.and.person.filled")
                .font(.headline)
            if !model.state.preview_path.isEmpty,
               model.state.screen != "UNKNOWN" && model.state.screen != "OTHER_APP",
               let image = model.previewImage() {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 420)
                    .background(.black, in: RoundedRectangle(cornerRadius: 14))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "ipad").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text(model.text("尚無畫面", "No screen yet")).font(.headline)
                    Text(model.text("只讀模式顯示辨識文字；待低記憶體畫面路徑驗證後再提供預覽。", "Read-only mode shows recognized text; the low-memory image preview is not yet verified."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            }
        }
        .card()
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            KeyValueRow(title: model.text("當前寶可夢", "Current Pokémon"), value: model.state.pokemon.isEmpty ? "—" : model.state.pokemon)
            KeyValueRow(title: model.text("物種資料表候選", "Species-table candidate"), value: model.state.species_candidate.isEmpty ? "—" : model.state.species_candidate)
            KeyValueRow(title: model.text("當前畫面", "Current screen"), value: model.state.screen)
            KeyValueRow(title: model.text("當前步驟", "Current step"), value: model.state.phase)
            if !model.state.detail.isEmpty {
                Text(model.state.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var counters: some View {
        HStack(spacing: 12) {
            CounterCard(value: model.state.progress.current, title: model.text("已核對寶可夢", "Verified Pokémon"), color: .blue)
            CounterCard(value: model.state.progress.renamed, title: model.text("已改名", "Renamed"), color: .green)
            CounterCard(value: model.state.progress.skipped, title: model.text("已保留", "Preserved"), color: .orange)
            CounterCard(value: model.state.progress.unreadable, title: model.text("無法讀取", "Unreadable"), color: .red)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    model.savePreferences()
                    model.send("start_batch")
                } label: {
                    Label(model.text("從目前寶可夢開始整理", "Start from current Pokémon"), systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    model.send(model.state.status == "paused" ? "resume" : "pause")
                } label: {
                    Label(model.state.status == "paused" ? model.text("繼續", "Resume") : model.text("暫停", "Pause"), systemImage: model.state.status == "paused" ? "play" : "pause")
                }
                .buttonStyle(.bordered)

                Button(role: .destructive) {
                    model.send("stop")
                } label: {
                    Label(model.text("停止", "Stop"), systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
            }

            Button {
                model.send("start_scan")
            } label: {
                Label(model.text("只讀檢查畫面", "Inspect screen without changes"), systemImage: "eye")
            }
            .buttonStyle(.bordered)

            Button {
                model.send("start_pixel_scan")
            } label: {
                Label(model.text("只讀驗證畫面與鑑定條", "Verify screen and appraisal bars (read-only)"), systemImage: "viewfinder")
            }
            .buttonStyle(.bordered)

            Label(
                model.text("開始後切換到 Pokémon GO 的寶可夢詳情頁。每次改名先逐字核對輸入框，再重新打開驗證已儲存的名稱；無法核對時自動停止。", "After starting, switch to a Pokémon GO detail page. Every nickname is checked character by character before saving and read back afterward; uncertainty stops the batch."),
                systemImage: "checkmark.shield"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .card()
    }
}

private struct RecognitionView: View {
    @EnvironmentObject private var model: OrganizerModel

    var body: some View {
        List {
            Section(model.text("最新本機 OCR", "Latest on-device OCR")) {
                if model.state.ocr_lines.isEmpty {
                    Text(model.text("尚無識別結果", "No recognition result yet"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(model.state.ocr_lines.enumerated()), id: \.offset) { _, line in
                        Text(line).textSelection(.enabled)
                    }
                }
            }
            Section(model.text("工作器", "Worker")) {
                KeyValueRow(title: model.text("狀態", "Status"), value: model.state.status)
                KeyValueRow(title: model.text("更新", "Updated"), value: model.state.updated_at.isEmpty ? "—" : model.state.updated_at)
                KeyValueRow(title: model.text("寫入就緒", "Write ready"), value: model.state.write_ready ? model.text("是", "Yes") : model.text("否", "No"))
            }
            Section(model.text("最近步驟", "Recent steps")) {
                if model.state.activity.isEmpty {
                    Text(model.text("尚無步驟", "No steps yet")).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(model.state.activity.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle(model.text("識別結果", "Recognition"))
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var model: OrganizerModel

    var body: some View {
        Form {
            Section(model.text("外觀與語言", "Appearance & Language")) {
                Picker(model.text("介面語言", "Interface language"), selection: $model.language) {
                    Text(model.text("跟隨系統", "System")).tag(InterfaceLanguage.system)
                    Text("English").tag(InterfaceLanguage.english)
                    Text("中文").tag(InterfaceLanguage.chinese)
                }
                Picker(model.text("外觀", "Appearance"), selection: $model.appearance) {
                    Text(model.text("跟隨系統", "System")).tag(InterfaceAppearance.system)
                    Text(model.text("淺色", "Light")).tag(InterfaceAppearance.light)
                    Text(model.text("深色", "Dark")).tag(InterfaceAppearance.dark)
                }
            }

            Section(model.text("本機 MCP", "Local MCP")) {
                TextField("http://127.0.0.1:8090/mcp", text: $model.mcpURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                Text(model.text("在 iPad 本機運行時應使用 127.0.0.1，不需要 Mac 的 IP 位址。", "On the iPad, use 127.0.0.1; no Mac IP address is required."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section(model.text("批量範圍", "Batch Scope")) {
                Toggle(model.text("不限量", "Unlimited"), isOn: $model.unlimited)
                Stepper(value: $model.batchLimit, in: 1...100000) {
                    HStack {
                        Text(model.text("停止數量", "Stop after"))
                        Spacer()
                        Text("\(model.batchLimit)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .disabled(model.unlimited)
            }

            Button(model.text("儲存設定", "Save settings")) {
                model.savePreferences()
            }
            .buttonStyle(.borderedProminent)
        }
        .navigationTitle(model.text("設定", "Settings"))
    }
}

private struct StatusPill: View {
    let status: String
    var body: some View {
        Text(status.replacingOccurrences(of: "_", with: " ").capitalized)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.thinMaterial, in: Capsule())
    }
}

private struct KeyValueRow: View {
    let title: String
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }
}

private struct CounterCard: View {
    let value: Int
    let title: String
    let color: Color
    var body: some View {
        VStack(spacing: 5) {
            Text("\(value)").font(.title2.monospacedDigit().bold()).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

private extension View {
    func card() -> some View {
        padding(18)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }
}
