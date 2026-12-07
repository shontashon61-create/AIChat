import Foundation
import SwiftUI
import Combine

struct Attachment: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: String
    var fileName: String
    var mimeType: String
    var base64: String
    var sizeMB: Double { Double(base64.count * 3 / 4) / 1024 / 1024 }
}

struct ChatMessage: Identifiable, Codable, Equatable {
    var id = UUID()
    var role: String
    var content: String
    var thinking: String?
    var attachments: [Attachment] = []
    var model: String?
    var createdAt = Date()
    var isError: Bool = false
    var errorCode: Int = 0
    var errorMessage: String?

    enum CodingKeys: String, CodingKey {
        case id, role, content, thinking, attachments, model, createdAt, isError, errorCode, errorMessage
    }

    init(role: String, content: String, attachments: [Attachment] = [], model: String? = nil) {
        self.role = role
        self.content = content
        self.attachments = attachments
        self.model = model
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try c.decode(String.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        thinking = try c.decodeIfPresent(String.self, forKey: .thinking)
        attachments = try c.decodeIfPresent([Attachment].self, forKey: .attachments) ?? []
        model = try c.decodeIfPresent(String.self, forKey: .model)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        isError = try c.decodeIfPresent(Bool.self, forKey: .isError) ?? false
        errorCode = try c.decodeIfPresent(Int.self, forKey: .errorCode) ?? 0
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
    }
}

struct ChatSession: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var messages: [ChatMessage] = []
    var createdAt = Date()
    var isPinned: Bool = false
    var draft: String = ""
    var draftAttachments: [Attachment] = []
    var lastPreview: String { messages.last?.content.prefix(80).description ?? "" }

    enum CodingKeys: String, CodingKey { case id, title, messages, createdAt, isPinned, draft, draftAttachments }
    init(title: String) { self.title = title }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Чат"
        messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        draft = try c.decodeIfPresent(String.self, forKey: .draft) ?? ""
        draftAttachments = try c.decodeIfPresent([Attachment].self, forKey: .draftAttachments) ?? []
    }
}

struct AIModel: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var name: String { id }
}

struct ProviderProfile: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var baseURL: String
    var apiKey: String = ""
    var selectedModel: String = ""
    var checkerModel: String = ""
    var models: [AIModel] = []
}

private struct ProviderConfiguration: Codable {
    var profiles: [ProviderProfile]
    var activeID: UUID
}

class SettingsStore: ObservableObject {
    @Published private(set) var providers: [ProviderProfile] = []
    @Published private(set) var activeProviderID = UUID()
    @Published var providerError: String?
    private let providerDefaults: UserDefaults
    var modelsRequestID = UUID()
    var activeProvider: ProviderProfile { providers.first(where: { $0.id == activeProviderID }) ?? ProviderProfile(name: "PositionAPI", baseURL: "https://positionapi.top/v1") }
    var baseURL: String {
        get { activeProvider.baseURL }
        set { changeProvider { $0.baseURL = newValue; $0.models = [] }; resetConnection() }
    }
    var apiKey: String {
        get { activeProvider.apiKey }
        set { changeProvider { $0.apiKey = newValue; $0.models = [] }; resetConnection() }
    }
    @AppStorage("systemPrompt") var systemPrompt: String = "Ты — полезный ИИ-ассистент. Отвечай на русском, кратко и по делу."
    var selectedModel: String {
        get { activeProvider.selectedModel }
        set { changeProvider { $0.selectedModel = newValue } }
    }
    @AppStorage("temperature") var temperature: Double = 0.7
    @AppStorage("schoolMode") var schoolMode: Bool = true
    @AppStorage("schoolSubject") var schoolSubject: String = "Универсально"
    @AppStorage("schoolFormat") var schoolFormat: String = "Краткие ответы"
    @AppStorage("mellstroyMode") var mellstroyMode: Bool = true
    @AppStorage("mellWallpaper") var mellWallpaper: String = "Градиент"
    @AppStorage("examMode") var examMode: Bool = false
    @AppStorage("verifyAnswers") var verifyAnswers: Bool = false
    var checkerModel: String {
        get { activeProvider.checkerModel }
        set { changeProvider { $0.checkerModel = newValue } }
    }
    @AppStorage("textbooks") var textbooks: String = ""
    @AppStorage("meshMinutes") var meshMinutes: Double = 10
    @AppStorage("voiceMode") var voiceMode: Bool = false
    @AppStorage("humanCDZ") var humanCDZ: Bool = true
    @AppStorage("offlineMode") var offlineMode: Bool = true
    @AppStorage("myStyle") var myStyle: String = ""
    @AppStorage("noWaterMode") var noWaterMode: Bool = false
    @AppStorage("notebookLargeFont") var notebookLargeFont: Bool = true
    @AppStorage("onlyUnsolvedCDZ") var onlyUnsolvedCDZ: Bool = true
    init(providerDefaults: UserDefaults = .standard) {
        self.providerDefaults = providerDefaults
        if let data = providerDefaults.data(forKey: "providerConfiguration"),
           let configuration = try? JSONDecoder().decode(ProviderConfiguration.self, from: data),
           !configuration.profiles.isEmpty {
            providers = configuration.profiles
            activeProviderID = providers.contains(where: { $0.id == configuration.activeID }) ? configuration.activeID : providers[0].id
        } else {
            if let data = providerDefaults.data(forKey: "providerConfiguration") {
                providerDefaults.set(data, forKey: "providerConfiguration.recovery")
                providerError = "Список провайдеров повреждён. Исходные данные сохранены для восстановления."
            }
            let url = providerDefaults.string(forKey: "baseURL") ?? "https://positionapi.top/v1"
            let profile = ProviderProfile(name: url.contains("positionapi.top") ? "PositionAPI" : "Мой провайдер", baseURL: url,
                                          apiKey: providerDefaults.string(forKey: "apiKey") ?? "",
                                          selectedModel: providerDefaults.string(forKey: "selectedModel") ?? "",
                                          checkerModel: providerDefaults.string(forKey: "checkerModel") ?? "")
            providers = [profile]; activeProviderID = profile.id
            persistProviders()
        }
        switch schoolFormat {
        case "Краткие ответы", "Ответы с решением", "Подробные ответы": break
        case "Пошаговое решение", "Как ученик, для тетради": schoolFormat = "Ответы с решением"
        case "Объяснение как учитель", "Вся контрольная": schoolFormat = "Подробные ответы"
        default: schoolFormat = "Краткие ответы"
        }
    }
    var availableModels: [AIModel] {
        get { activeProvider.models }
        set { changeProvider { $0.models = newValue } }
    }
    @Published var modelsError: String?
    @Published var isLoadingModels = false
    @Published var connectionOK: Bool?
    private func persistProviders() {
        do { providerDefaults.set(try JSONEncoder().encode(ProviderConfiguration(profiles: providers, activeID: activeProviderID)), forKey: "providerConfiguration") }
        catch { providerError = "Не удалось сохранить провайдеров: " + error.localizedDescription }
    }
    private func changeProvider(_ change: (inout ProviderProfile) -> Void) {
        guard let index = providers.firstIndex(where: { $0.id == activeProviderID }) else { return }
        change(&providers[index]); persistProviders()
    }
    private func resetConnection() {
        modelsRequestID = UUID(); isLoadingModels = false; modelsError = nil; connectionOK = nil
    }
    func selectProvider(_ id: UUID) {
        guard id != activeProviderID, providers.contains(where: { $0.id == id }) else { return }
        activeProviderID = id; resetConnection(); persistProviders()
    }
    func saveProvider(_ profile: ProviderProfile) throws {
        var value = profile
        value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        value.baseURL = value.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        value.apiKey = value.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.name.isEmpty, let url = URL(string: value.baseURL), url.host != nil,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(url.host ?? "")) else {
            throw NSError(domain: "Provider", code: 1, userInfo: [NSLocalizedDescriptionKey: "Введи название и полный HTTPS-адрес API, например https://example.com/v1."])
        }
        if let index = providers.firstIndex(where: { $0.id == value.id }) {
            let old = providers[index]
            value.models = old.baseURL == value.baseURL && old.apiKey == value.apiKey ? old.models : []
            providers[index] = value
        } else { value.models = []; providers.append(value) }
        activeProviderID = value.id; resetConnection(); persistProviders()
    }
    func deleteProvider(_ id: UUID) {
        guard providers.count > 1, providers.contains(where: { $0.id == id }) else { return }
        providers.removeAll { $0.id == id }
        if activeProviderID == id { activeProviderID = providers[0].id; resetConnection() }
        persistProviders()
    }
    var cleanBaseURL: String {
        var u = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while u.hasSuffix("/") { u.removeLast() }
        if u.hasSuffix("/chat/completions") { u = String(u.dropLast("/chat/completions".count)) }
        if u.hasSuffix("/models") { u = String(u.dropLast("/models".count)) }
        return u.isEmpty ? "https://positionapi.top/v1" : u
    }
}

class ChatStore: ObservableObject {
    @Published var drafts: [UUID: String] = [:]
    @Published var sessions: [ChatSession] = []
    @Published var currentId: UUID?
    @Published var storageError: String?
    private let fileURL: URL
    private let saveQueue = DispatchQueue(label: "AIChat.history", qos: .utility)
    init(fileURL: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("chats.json")) {
        self.fileURL = fileURL
        load()
    }
    var current: ChatSession? { sessions.first { $0.id == currentId } }
    func newChat() -> ChatSession {
        if let first = sessions.first, first.messages.isEmpty, first.draft.isEmpty, first.draftAttachments.isEmpty, drafts[first.id] == nil { currentId = first.id; return first }
        let s = ChatSession(title: "Новый чат")
        sessions.insert(s, at: 0)
        currentId = s.id
        save()
        return s
    }
    func update(_ session: ChatSession) {
        // A late stream callback must never resurrect a deleted chat.
        guard let i = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[i] = session
        save()
    }
    func updateMessage(sessionID: UUID, messageID: UUID, _ change: (inout ChatMessage) -> Void) {
        guard let s = sessions.firstIndex(where: { $0.id == sessionID }),
              let m = sessions[s].messages.firstIndex(where: { $0.id == messageID }) else { return }
        change(&sessions[s].messages[m])
        save()
    }
    func delete(_ id: UUID) {
        drafts.removeValue(forKey: id)
        sessions.removeAll { $0.id == id }
        if currentId == id { currentId = sessions.first?.id }
        save()
    }
    func togglePin(_ id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].isPinned.toggle()
        sessions.sort { if $0.isPinned != $1.isPinned { return $0.isPinned }; return $0.createdAt > $1.createdAt }
        save()
    }
    func rename(_ id: UUID, _ title: String) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { sessions[i].title = t }
        save()
    }
    func deleteAll() {
        drafts = [:]
        sessions = []
        currentId = nil
        save()
        _ = newChat()
    }
    func setDraft(sessionID: UUID, text: String, attachments: [Attachment]) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[index].draft != text || sessions[index].draftAttachments != attachments else { return }
        sessions[index].draft = text
        sessions[index].draftAttachments = attachments
        save()
    }
    /// Retry starts at the selected answer's preceding question, preserving its photos.
    @discardableResult func prepareRetry(sessionID: UUID, messageID: UUID) -> Bool {
        guard let s = sessions.firstIndex(where: { $0.id == sessionID }),
              let m = sessions[s].messages.firstIndex(where: { $0.id == messageID }),
              sessions[s].messages[m].role == "assistant",
              let question = sessions[s].messages[..<m].lastIndex(where: { $0.role == "user" }) else { return false }
        sessions[s].messages.removeSubrange((question + 1)...)
        save()
        return true
    }
    func exportBackup() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AIChat-backup-\(UUID().uuidString).json")
        try JSONEncoder().encode(sessions).write(to: url, options: .atomic)
        return url
    }
    @discardableResult func importBackup(_ data: Data) throws -> Int {
        let imported = try JSONDecoder().decode([ChatSession].self, from: data)
        var known = Set(sessions.map(\.id))
        let additions = imported.filter { known.insert($0.id).inserted }
        sessions.append(contentsOf: additions)
        sessions.sort { if $0.isPinned != $1.isPinned { return $0.isPinned }; return $0.createdAt > $1.createdAt }
        if currentId == nil { currentId = sessions.first?.id }
        saveNow()
        return additions.count
    }
    private var saveWork: DispatchWorkItem?
    func save() {
        saveWork?.cancel()
        let snapshot = sessions
        let url = fileURL
        let work = DispatchWorkItem { [weak self] in
            do { try JSONEncoder().encode(snapshot).write(to: url, options: .atomic) }
            catch { let message = error.localizedDescription; DispatchQueue.main.async { self?.storageError = "История не сохранена: " + message } }
        }
        saveWork = work
        saveQueue.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
    func saveNow() {
        saveWork?.cancel()
        let snapshot = sessions
        do { try saveQueue.sync { try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic) } }
        catch { storageError = "История не сохранена: " + error.localizedDescription }
    }
    func load() {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            let old = fileURL.deletingLastPathComponent().appendingPathComponent("chats.corrupted.json")
            if let d = try? Data(contentsOf: old), let v = try? JSONDecoder().decode([ChatSession].self, from: d) {
                sessions = v; currentId = v.first?.id; saveNow(); return
            }
        }
        guard let d = try? Data(contentsOf: fileURL) else { return }
        if let v = try? JSONDecoder().decode([ChatSession].self, from: d) { sessions = v; currentId = v.first?.id; return }
        let backup = fileURL.deletingLastPathComponent().appendingPathComponent("chats-recovery-\(UUID().uuidString).json")
        do {
            try d.write(to: backup, options: .atomic)
            // Recover intact sessions independently; never discard the original bytes.
            if let entries = try JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
                sessions = entries.compactMap { entry in
                    guard let data = try? JSONSerialization.data(withJSONObject: entry) else { return nil }
                    return try? JSONDecoder().decode(ChatSession.self, from: data)
                }
                currentId = sessions.first?.id
            }
            storageError = "Часть истории не читается. Восстановлено чатов: \(sessions.count). Исходный файл сохранён: \(backup.lastPathComponent)."
        } catch { storageError = "Не удалось восстановить историю: " + error.localizedDescription }
    }
}
