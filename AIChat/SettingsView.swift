import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var store: ChatStore
    @Environment(\.dismiss) var dismiss
    @State private var showKey = false
    @State private var testResult: String?
    @State private var showDeleteAllConfirm = false
    @State private var backupURL: URL?
    @State private var sharingBackup = false
    @State private var importingBackup = false
    @State private var dataMessage: String?
    @State private var editingProvider: ProviderProfile?
    @State private var deletingProvider: ProviderProfile?
    var body: some View {
        NavigationStack {
            Form {
                Section("Провайдеры") {
                    Picker("Активный провайдер", selection: Binding(get: { settings.activeProviderID }, set: { settings.selectProvider($0); testResult = nil })) {
                        ForEach(settings.providers) { Text($0.name).tag($0.id) }
                    }
                    ForEach(settings.providers) { provider in
                        HStack {
                            Button { settings.selectProvider(provider.id); testResult = nil } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack { Text(provider.name); if provider.id == settings.activeProviderID { Image(systemName: "checkmark.circle.fill") } }
                                    Text(provider.baseURL).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }.buttonStyle(.borderless)
                            Spacer()
                            Button { editingProvider = provider } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).accessibilityLabel("Изменить \(provider.name)")
                            if settings.providers.count > 1 {
                                Button(role: .destructive) { deletingProvider = provider } label: { Image(systemName: "trash") }.buttonStyle(.borderless).accessibilityLabel("Удалить \(provider.name)")
                            }
                        }
                    }
                    Button { editingProvider = ProviderProfile(name: "", baseURL: "") } label: { Label("Добавить провайдера", systemImage: "plus.circle") }
                    Text("Адрес, ключ, выбранная модель и список моделей сохраняются отдельно для каждого провайдера. Поддерживается OpenAI-совместимый API.").font(.caption).foregroundStyle(.secondary)
                    if let error = settings.providerError { Text(error).font(.caption).foregroundStyle(.red) }
                }
                Section("Подключение") {
                    TextField("API Base URL", text: $settings.baseURL).autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.URL)
                    HStack { if showKey { TextField("API Key", text: $settings.apiKey) } else { SecureField("API Key", text: $settings.apiKey) }; Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") } }
                    Button { Task { await APIClient.fetchModels(settings: settings); testResult = settings.connectionOK == true ? "Подключение OK, моделей: \(settings.availableModels.count)" : (settings.modelsError ?? "Ошибка") } } label: { HStack { if settings.isLoadingModels { ProgressView() }; Text("Проверить подключение и обновить модели") } }.disabled(settings.isLoadingModels)
                    if let r = testResult { Text(r).font(.caption).foregroundStyle(settings.connectionOK == true ? .green : .red) }
                    if let e = settings.modelsError { Text(e).foregroundStyle(.red).font(.caption) }
                    Picker("Модель", selection: $settings.selectedModel) {
                        Text("Не выбрана").tag("")
                        if !settings.selectedModel.isEmpty && !settings.availableModels.contains(where: { $0.id == settings.selectedModel }) { Text(settings.selectedModel).tag(settings.selectedModel) }
                        ForEach(settings.availableModels) { Text($0.id).tag($0.id) }
                    }
                    TextField("Или точный ID модели", text: $settings.selectedModel).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Мои учебники") {
                    TextField("Предмет, автор, класс, издание", text: $settings.textbooks, axis: .vertical).lineLimit(2...5)
                    Text("Для задания со страницы прикрепи её фото: название учебника не даёт модели доступ к странице.").font(.caption).foregroundStyle(.secondary)
                    TextField("Пример моего стиля письма", text: $settings.myStyle, axis: .vertical).lineLimit(2...5)
                }
                Section("Школьный режим") {
                    Toggle("Включён (6 класс)", isOn: $settings.schoolMode)
                    Toggle("Проверка второй моделью", isOn: $settings.verifyAnswers)
                    if settings.verifyAnswers { Picker("Проверяющая модель", selection: $settings.checkerModel) { Text("Авто (другая модель)").tag(""); ForEach(settings.availableModels.filter { $0.id != settings.selectedModel }) { Text($0.id).tag($0.id) } } }
                    Picker("Предмет", selection: $settings.schoolSubject) { ForEach(SchoolSkills.subjects, id: \.self) { Text($0).tag($0) } }
                    Picker("Формат", selection: $settings.schoolFormat) { ForEach(SchoolSkills.formats, id: \.self) { Text($0).tag($0) } }
                    Text("Режимы ответов — только три: «Краткие ответы» — только ответ, «Ответы с решением» — шаги и ответ, «Подробные ответы» — объяснение, шаги и ответ. Для кратких температура автоматически не выше 0.2.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Голос и архив") {
                    Toggle("Голосовые ответы", isOn: $settings.voiceMode)
                    Text("История, архив решений, формулы и калькуляторы доступны без сети. Новые ответы требуют подключения. Сохранённые ответы не подставляются вместо нового запроса.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Меллстрой") {
                    Toggle("Тема Меллстроя", isOn: $settings.mellstroyMode)
                    Picker("Обои чата", selection: $settings.mellWallpaper) { ForEach(Mellstroy.wallpapers, id: \.self) { Text($0).tag($0) } }
                    Text("Фотоаватар и фото-реакции на обоях. Оформление фанатское; ответы пишет выбранная модель. На ответы тема не влияет.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Системный промт") { TextEditor(text: $settings.systemPrompt).frame(minHeight: 120) }
                Section("Генерация") { HStack { Text("Температура"); Slider(value: $settings.temperature, in: 0...2, step: 0.1); Text(String(format: "%.1f", settings.temperature)) } }
                Section("Данные") {
                    Button("Сохранить резервную копию") {
                        do { backupURL = try store.exportBackup(); sharingBackup = true }
                        catch { dataMessage = error.localizedDescription }
                    }
                    Button("Восстановить из копии") { importingBackup = true }
                    Text("Копия содержит историю, фото и черновики. При восстановлении добавляются только чаты с новыми ID; текущие чаты сохраняются.").font(.caption).foregroundStyle(.secondary)
                    Button(role: .destructive) { showDeleteAllConfirm = true } label: { Text("Удалить все чаты") }
                }
                Text("При временных сетевых ошибках, HTTP 429 и 5xx — до 15 попыток. После получения части ответа автоматического повтора нет. Ошибки 401, 402 и 404 требуют изменения настроек или проверки баланса.").font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("Настройки")
            .sheet(item: $editingProvider) { provider in ProviderEditor(profile: provider) }
            .alert("Удалить провайдера?", isPresented: Binding(get: { deletingProvider != nil }, set: { if !$0 { deletingProvider = nil } })) {
                Button("Удалить", role: .destructive) { if let provider = deletingProvider { settings.deleteProvider(provider.id); testResult = nil }; deletingProvider = nil }
                Button("Отмена", role: .cancel) { deletingProvider = nil }
            } message: { Text("Профиль «\(deletingProvider?.name ?? "")» будет удалён с этого устройства. История чатов останется.") }
            .onChange(of: settings.activeProviderID) { _ in testResult = nil; showKey = false }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }
            .alert("Удалить все чаты?", isPresented: $showDeleteAllConfirm) { Button("Удалить всё", role: .destructive) { store.deleteAll() }; Button("Отмена", role: .cancel) {} } message: { Text("Это действие нельзя отменить.") }
            .sheet(isPresented: $sharingBackup) { if let backupURL { ShareSheet(items: [backupURL]) } }
            .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let count = try store.importBackup(Data(contentsOf: url))
                    dataMessage = "Добавлено чатов: \(count)."
                } catch { dataMessage = "Копия не загружена: " + error.localizedDescription }
            }
            .alert("Резервная копия", isPresented: Binding(get: { dataMessage != nil }, set: { if !$0 { dataMessage = nil } })) { Button("Понятно") { dataMessage = nil } } message: { Text(dataMessage ?? "") }
        }
    }
}

struct ProviderEditor: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    // The form is an intentional draft: Cancel never changes the saved profile.
    @State private var profile: ProviderProfile
    @State private var error: String?
    @State private var showKey = false
    init(profile: ProviderProfile) { _profile = State(initialValue: profile) }
    var body: some View {
        NavigationStack {
            Form {
                Section("Профиль") {
                    TextField("Название, например Мой API", text: $profile.name)
                    TextField("https://example.com/v1", text: $profile.baseURL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    HStack {
                        Group {
                            if showKey { TextField("API-ключ", text: $profile.apiKey) }
                            else { SecureField("API-ключ", text: $profile.apiKey) }
                        }.textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") }.accessibilityLabel(showKey ? "Скрыть ключ" : "Показать ключ")
                    }
                    TextField("ID модели — необязательно", text: $profile.selectedModel).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    Text("После сохранения профиль станет активным. Нажми «Проверить подключение и обновить модели», чтобы загрузить его модели.").font(.caption).foregroundStyle(.secondary)
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Провайдер")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        do { try settings.saveProvider(profile); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }.disabled(profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
