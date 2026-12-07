import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var store: ChatStore
    @State private var showSettings = false
    @State private var showHistory = false
    @State private var showMesh = false
    @State private var showTools = false
    var body: some View {
        NavigationStack {
            Group {
                if let session = store.current ?? store.sessions.first { ChatView(sessionID: session.id).id(session.id) } else { VStack(spacing: 16) { Text("Чем помочь?").font(.title2.bold()); Button("Новый чат") { _ = store.newChat() }.buttonStyle(.borderedProminent) } }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { showHistory = true } label: { Image(systemName: "sidebar.left") }.accessibilityLabel("История чатов") }
                ToolbarItem(placement: .principal) { ModelPickerMenu() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { _ = store.newChat() } label: { Label("Новый чат", systemImage: "square.and.pencil") }
                        Button { showTools = true } label: { Label("Для учёбы", systemImage: "backpack") }
                        Button { showMesh = true } label: { Label("Дневник МЭШ", systemImage: "book") }
                        Button { showSettings = true } label: { Label("Настройки", systemImage: "gearshape") }
                    } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Действия и настройки")
                }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showHistory) { HistoryView() }
        .sheet(isPresented: $showMesh) { MeshView() }
        .sheet(isPresented: $showTools) { NavigationStack { SchoolToolsView() } }
        .alert("История чатов", isPresented: Binding(get: { store.storageError != nil }, set: { if !$0 { store.storageError = nil } })) { Button("Понятно") { store.storageError = nil } } message: { Text(store.storageError ?? "") }
        .task {
            if store.sessions.isEmpty { _ = store.newChat() }
            #if DEBUG
            if ProcessInfo.processInfo.environment["AICHAT_VISUAL_CHECK"] == "1" {
                settings.selectedModel = "Проверка интерфейса"
                settings.schoolFormat = "Ответы с решением"
                var chat = store.current ?? store.newChat()
                chat.messages = [ChatMessage(role: "user", content: "Подчеркни: Кошка спит. Покажи схему клетки."), ChatMessage(role: "assistant", content: "[[u:Кошка]] [[ud:спит]].\n\n```scheme\nКлетка -> Ядро\n```\n\n[[box:Ответ: ядро хранит наследственную информацию.]]")]
                store.update(chat)
                // Allow layout and TextKit drawing to finish before the CI screenshot.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                          let window = scene.windows.first(where: { $0.isKeyWindow }) else { exit(2) }
                    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                    let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("visual-check.png")
                    do { try image.pngData()!.write(to: url); exit(0) } catch { exit(3) }
                }
                return
            }
            #endif
            await APIClient.fetchModels(settings: settings)
        }
    }
}

struct ModelPickerMenu: View {
    @EnvironmentObject var settings: SettingsStore
    @State private var showSearch = false
    var shortName: String { settings.selectedModel.isEmpty ? "Модель" : settings.selectedModel }
    var groups: [(String, [AIModel])] {
        let models = settings.availableModels
        let families: [(String, String)] = [("Claude", "claude"), ("GPT", "gpt"), ("Gemini", "gemini"), ("DeepSeek", "deepseek"), ("Qwen", "qwen"), ("Grok", "grok"), ("GLM", "glm")]
        var claimed = Set<String>()
        var out: [(String, [AIModel])] = []
        for (name, p) in families {
            let ms = models.filter { $0.id.lowercased().hasPrefix(p) }
            if !ms.isEmpty { out.append((name, ms)); ms.forEach { claimed.insert($0.id) } }
        }
        let rest = models.filter { !claimed.contains($0.id) }
        if !rest.isEmpty { out.append(("Другие", rest)) }
        return out
    }
    var body: some View {
        Menu {
            Section("Провайдер") {
                ForEach(settings.providers) { provider in
                    Button { settings.selectProvider(provider.id) } label: { Label(provider.name, systemImage: settings.activeProviderID == provider.id ? "checkmark" : "network") }
                }
            }
            if settings.availableModels.isEmpty { Text(settings.isLoadingModels ? "Загрузка моделей..." : "Модели не загружены") }
            ForEach(groups, id: \.0) { g in
                Section(g.0) {
                    ForEach(g.1) { m in Button { settings.selectedModel = m.id } label: { Label(m.id, systemImage: settings.selectedModel == m.id ? "checkmark" : "cpu") } }
                }
            }
            Divider()
            Button("Найти модель…") { showSearch = true }
            Button("Обновить модели") { Task { await APIClient.fetchModels(settings: settings) } }
            if let e = settings.modelsError { Text(e) }
        } label: {
            HStack(spacing: 4) {
                VStack(spacing: 1) {
                    Text(settings.activeProvider.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Text(shortName).lineLimit(1).truncationMode(.middle).font(.callout.bold())
                }
                Image(systemName: "chevron.down").font(.caption2)
            }
        }
        .sheet(isPresented: $showSearch) { ModelSearchView() }
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: ChatStore
    @Environment(\.dismiss) var dismiss
    @State private var searchText = ""
    @State private var renameSession: ChatSession?
    @State private var renameText = ""
    @State private var exportURL: URL?
    @State private var sharing = false
    var filtered: [ChatSession] {
        var list = store.sessions.sorted { if $0.isPinned != $1.isPinned { return $0.isPinned }; return $0.createdAt > $1.createdAt }
        if !searchText.isEmpty { list = list.filter { $0.title.localizedCaseInsensitiveContains(searchText) || $0.messages.contains { $0.content.localizedCaseInsensitiveContains(searchText) } } }
        return list
    }
    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { s in
                    Button { store.currentId = s.id; dismiss() } label: { VStack(alignment: .leading, spacing: 4) { HStack { if s.isPinned { Image(systemName: "pin.fill").font(.caption) }; Text(s.title).bold().lineLimit(1); Spacer(); Text("\(s.messages.count)").font(.caption2).foregroundStyle(.secondary) }; if !s.lastPreview.isEmpty { Text(s.lastPreview).font(.caption).foregroundStyle(.secondary).lineLimit(1) }; Text(s.createdAt, style: .date).font(.caption).foregroundStyle(.secondary) } }
                    .swipeActions(edge: .leading) { Button { store.togglePin(s.id) } label: { Label(s.isPinned ? "Открепить" : "Закрепить", systemImage: "pin") } }
                    .swipeActions(edge: .trailing) { Button(role: .destructive) { store.delete(s.id) } label: { Label("Удалить", systemImage: "trash") }; Button { renameSession = s; renameText = s.title } label: { Label("Переименовать", systemImage: "pencil") } }
                    .contextMenu {
                        Button("Экспорт текста в PDF") {
                            let text = s.messages.map { ($0.role == "user" ? "Ты" : "Помощник") + ":\n" + $0.content }.joined(separator: "\n\n")
                            exportURL = Exporter.makePDF(title: s.title, text: text)
                            sharing = exportURL != nil
                        }
                    }
                }
                if filtered.isEmpty { Text(searchText.isEmpty ? "Здесь будут твои чаты." : "Ничего не найдено. Попробуй другое слово.").foregroundStyle(.secondary) }
            }
            .searchable(text: $searchText, prompt: "Поиск по чатам")
            .navigationTitle("История чатов")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Готово") { dismiss() } }; ToolbarItem(placement: .topBarTrailing) { Button("Новый") { _ = store.newChat(); dismiss() } } }
            .sheet(isPresented: $sharing) { if let exportURL { ShareSheet(items: [exportURL]) } }
            .alert("Переименовать чат", isPresented: Binding(get: { renameSession != nil }, set: { if !$0 { renameSession = nil } })) { TextField("Название", text: $renameText); Button("Сохранить") { if let s = renameSession { store.rename(s.id, renameText) }; renameSession = nil }; Button("Отмена", role: .cancel) { renameSession = nil } }
        }
    }
}

struct ModelSearchView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private var models: [AIModel] { settings.availableModels.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) } }
    var body: some View {
        NavigationStack {
            List {
                ForEach(models) { model in
                    Button { settings.selectedModel = model.id; dismiss() } label: {
                        HStack { Text(model.id); Spacer(); if model.id == settings.selectedModel { Image(systemName: "checkmark") } }
                    }
                }
                if models.isEmpty { Text(settings.isLoadingModels ? "Загружаю список…" : "Модель не найдена. Обнови список или введи точный ID в настройках.").foregroundStyle(.secondary) }
            }
            .searchable(text: $query, prompt: "Название или ID модели")
            .navigationTitle("Выбрать модель")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Готово") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Обновить") { Task { await APIClient.fetchModels(settings: settings) } }.disabled(settings.isLoadingModels) }
            }
        }
    }
}
