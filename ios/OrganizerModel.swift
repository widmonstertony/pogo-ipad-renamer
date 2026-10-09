import Foundation
import SwiftUI

struct WorkerProgress: Codable, Equatable {
    var current: Int = 0
    var renamed: Int = 0
    var skipped: Int = 0
    var unreadable: Int = 0
}

struct WorkerState: Codable, Equatable {
    var version: Int = 1
    var status: String = "starting"
    var phase: String = "Waiting for the on-device worker"
    var detail: String = ""
    var screen: String = "UNKNOWN"
    var pokemon: String = ""
    var species_candidate: String = ""
    var updated_at: String = ""
    var mcp_reachable: Bool = false
    var mcp_version: String = ""
    var write_ready: Bool = false
    var preview_path: String = ""
    var ocr_lines: [String] = []
    var activity: [String] = []
    var progress: WorkerProgress = WorkerProgress()
}

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system, english, chinese
    var id: String { rawValue }
}

enum InterfaceAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
}

@MainActor
final class OrganizerModel: ObservableObject {
    static let supportDirectory = URL(fileURLWithPath: "/var/mobile/Library/Application Support/PokemonGOOrganizer", isDirectory: true)
    static let stateURL = supportDirectory.appendingPathComponent("state.json")
    static let commandURL = supportDirectory.appendingPathComponent("command.json")
    static let settingsURL = supportDirectory.appendingPathComponent("settings.json")

    @Published var state = WorkerState()
    @Published var mcpURL = "http://127.0.0.1:8090/mcp"
    @Published var unlimited = true
    @Published var batchLimit = 100
    @Published var language = InterfaceLanguage.system
    @Published var appearance = InterfaceAppearance.system
    @Published var lastError: String?

    private var pollTask: Task<Void, Never>?

    init() {
        loadPreferences()
    }

    deinit {
        pollTask?.cancel()
    }

    var useChinese: Bool {
        switch language {
        case .chinese: return true
        case .english: return false
        case .system:
            return Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
        }
    }

    var colorScheme: ColorScheme? {
        switch appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func text(_ chinese: String, _ english: String) -> String {
        useChinese ? chinese : english
    }

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.loadState()
                try? await Task.sleep(for: .milliseconds(750))
            }
        }
    }

    func savePreferences() {
        let payload: [String: Any] = [
            "mcp_url": mcpURL.trimmingCharacters(in: .whitespacesAndNewlines),
            "unlimited": unlimited,
            "batch_limit": max(1, batchLimit),
            "language": language.rawValue,
            "appearance": appearance.rawValue,
        ]
        do {
            try FileManager.default.createDirectory(at: Self.supportDirectory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: Self.settingsURL, options: .atomic)
            send("reload_settings")
        } catch {
            lastError = error.localizedDescription
        }
    }

    func send(_ action: String) {
        let payload: [String: Any] = [
            "action": action,
            "requested_at": ISO8601DateFormatter().string(from: Date()),
        ]
        do {
            try FileManager.default.createDirectory(at: Self.supportDirectory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            try data.write(to: Self.commandURL, options: .atomic)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func previewImage() -> UIImage? {
        let path = state.preview_path.isEmpty
            ? Self.supportDirectory.appendingPathComponent("preview.jpg").path
            : state.preview_path
        return UIImage(contentsOfFile: path)
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.stateURL),
              let value = try? JSONDecoder().decode(WorkerState.self, from: data)
        else { return }
        if value != state { state = value }
    }

    private func loadPreferences() {
        guard let data = try? Data(contentsOf: Self.settingsURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        mcpURL = object["mcp_url"] as? String ?? mcpURL
        unlimited = object["unlimited"] as? Bool ?? unlimited
        batchLimit = object["batch_limit"] as? Int ?? batchLimit
        language = InterfaceLanguage(rawValue: object["language"] as? String ?? "system") ?? .system
        appearance = InterfaceAppearance(rawValue: object["appearance"] as? String ?? "system") ?? .system
    }
}
