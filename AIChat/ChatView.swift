import SwiftUI
import UIKit

struct ChatView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var store: ChatStore
    let sessionID: UUID
    var session: ChatSession {
        get { store.sessions.first(where: { $0.id == sessionID }) ?? ChatSession(title: "Чат удалён") }
        nonmutating set { store.update(newValue) }
    }
    @State private var input = ""
    @State private var attachments: [Attachment] = []
    @State private var isSending = false
    @State private var retryAttempt = 0
    @State private var retryDelay = 0
    @State private var errorText: String?
    @State private var showPicker = false
    @State private var showCamera = false
    @State private var showAttachMenu = false
    @State private var previewAttachment: Attachment?
    @State private var isAtBottom = true
    @FocusState private var inputFocused: Bool
    @State private var streamTask: Task<Void, Never>?
    @State private var generationID: UUID?
    @State private var emptyMeme = Mellstroy.randomEmpty()
    @State private var emptyJoke = Mellstroy.jokes.randomElement() ?? ""
    @StateObject private var speaker = VoiceSpeaker()
    @State private var showSettings = false
    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                if settings.mellstroyMode { MellWallpaperView(style: settings.mellWallpaper) }
                VStack(spacing: 0) {
                    if settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HStack {
                            Image(systemName: "key.fill")
                            Text("Подключи модель, чтобы получить ответ.").font(.caption)
                            Spacer()
                            Button("Настроить") { showSettings = true }.font(.caption.bold())
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                        .background(Color.orange.opacity(0.15))
                    }
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            if session.messages.isEmpty {
                                VStack(spacing: 12) {
                                    Group { if settings.mellstroyMode { MellAvatarView(size: 72) } else { Image(systemName: "sparkles").font(.system(size: 40)) } }
                                    Text(settings.mellstroyMode ? emptyMeme.0 : "Чем помочь?").font(.title2.bold())
                                    Text(settings.mellstroyMode ? emptyMeme.1 : (settings.selectedModel.isEmpty ? "Выберите модель в меню сверху" : settings.selectedModel)).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                    HStack(spacing: 8) {
                                        Button("Кратко") { settings.schoolFormat = "Краткие ответы"; inputFocused = true }
                                        Button("С решением") { settings.schoolFormat = "Ответы с решением"; inputFocused = true }
                                        Button("Подробно") { settings.schoolFormat = "Подробные ответы"; inputFocused = true }
                                    }
                                    .font(.caption)
                                    .buttonStyle(.bordered)
                                }
                                .padding(.vertical, 32)
                            }
                            ForEach(session.messages) { msg in MessageRow(message: msg, onRegenerate: { regenerate(msg) }, onDelete: { deleteMessage(msg) }, onEdit: { editMessage(msg) }, onPreview: { previewAttachment = $0 }, onSpeak: { speaker.speak($0) }) }
                            if isSending {
                                HStack {
                                    ProgressView()
                                    Text(statusText).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Стоп") { stopGeneration() }.font(.caption.bold()).foregroundStyle(.red)
                                }
                                .padding(.leading, 4)
                            }
                            Color.clear.frame(height: 1).id("bottom").onAppear { isAtBottom = true }.onDisappear { isAtBottom = false }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 12)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: session.messages.count) { _ in if isAtBottom { scrollToLast(proxy) } }
                    .onChange(of: session.messages.last?.content ?? "") { _ in if isAtBottom { scrollToLast(proxy) } }
                    if settings.schoolMode { schoolBar }
                    attachmentPreview
                    inputBar
                }
                if !isAtBottom && !session.messages.isEmpty {
                    Button { withAnimation { proxy.scrollTo("bottom", anchor: .bottom); isAtBottom = true } } label: { Image(systemName: "arrow.down").font(.callout.bold()).padding(10).background(Color(.secondarySystemBackground)).clipShape(Circle()).shadow(radius: 4) }
                        .padding(.trailing, 16)
                        .padding(.bottom, 76)
                }
            }
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { inputFocused = false } } }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .confirmationDialog("Вложение", isPresented: $showAttachMenu) { Button("Фото из галереи") { showPicker = true }; Button("Снять фото") { showCamera = true }; Button("Отмена", role: .cancel) {} }
        .sheet(isPresented: $showPicker) { PhotoPicker(onPick: addAttachment) }
        .sheet(isPresented: $showCamera) { CameraPicker(onPick: addAttachment) }
        .sheet(item: $previewAttachment) { a in AttachmentPreviewView(attachment: a) }
        .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) { Button("OK") {} } message: { Text(errorText ?? "") }
        .onDisappear { persistDraft(); stopGeneration() }
        .onAppear {
            input = store.drafts.removeValue(forKey: sessionID) ?? session.draft
            attachments = session.draftAttachments
        }
        .onChange(of: input) { _ in persistDraft() }
        .onChange(of: attachments) { _ in persistDraft() }
        .onChange(of: store.drafts[sessionID]) { draft in if let draft { input = draft; store.drafts.removeValue(forKey: sessionID) } }
    }
    var statusText: String {
        if retryAttempt > 1 {
            if retryDelay > 0 { return "Повтор " + String(retryAttempt) + "/15, пауза " + String(retryDelay) + " с..." }
            return "Повтор " + String(retryAttempt) + "/15..."
        }
        return "ИИ печатает..."
    }
    func scrollToLast(_ proxy: ScrollViewProxy) { proxy.scrollTo("bottom", anchor: .bottom) }
    func persistDraft() { store.setDraft(sessionID: sessionID, text: input, attachments: attachments) }
    var schoolBar: some View {
        HStack(spacing: 8) {
            Menu { ForEach(SchoolSkills.subjects, id: \.self) { s in Button { settings.schoolSubject = s } label: { Label(s, systemImage: settings.schoolSubject == s ? "checkmark" : "book") } } } label: { Label(settings.schoolSubject, systemImage: "graduationcap").font(.caption.bold()) }
            Menu { ForEach(SchoolSkills.formats, id: \.self) { f in Button { settings.schoolFormat = f } label: { Label(f, systemImage: settings.schoolFormat == f ? "checkmark" : "text.alignleft") } } } label: { Label(settings.schoolFormat, systemImage: "list.bullet").font(.caption).lineLimit(1) }
            Spacer()
        }.padding(.horizontal).padding(.vertical, 6).background(Color(.secondarySystemBackground).opacity(0.6))
    }
    var attachmentPreview: some View {
        Group {
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(attachments) { a in ZStack(alignment: .topTrailing) { Button { previewAttachment = a } label: { AttachmentThumbView(attachment: a) }; Button { attachments.removeAll { $0.id == a.id } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.6)) }.offset(x: 6, y: -6) } } }.padding(.horizontal) }.padding(.vertical, 6)
            }
        }
    }
    var inputBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            Button { showAttachMenu = true } label: { Image(systemName: "plus.circle.fill").font(.title2).frame(width: 44, height: 44) }.accessibilityLabel("Прикрепить фото")
            TextField("Сообщение...", text: $input, axis: .vertical).focused($inputFocused).lineLimit(1...5).padding(10).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
            if isSending { Button { stopGeneration() } label: { Image(systemName: "stop.circle.fill").font(.title2).foregroundStyle(.red).frame(width: 44, height: 44) }.accessibilityLabel("Остановить ответ") } else { Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2).frame(width: 44, height: 44) }.accessibilityLabel("Отправить сообщение").disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty) }
        }.padding(.horizontal).padding(.vertical, 10).overlay(alignment: .top) { Divider() }
    }
    func addAttachment(_ data: Data, _ kind: String, _ mime: String) {
        if data.count > 15_000_000 { errorText = "Файл слишком большой. Максимум 15 МБ."; return }
        if attachments.count >= 5 { errorText = "Максимум 5 вложений за раз."; return }
        attachments.append(Attachment(kind: kind, fileName: "file-" + String(attachments.count + 1) + ".jpg", mimeType: mime, base64: data.base64EncodedString()))
    }
    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSending, (!text.isEmpty || !attachments.isEmpty) else { return }
        guard !settings.selectedModel.isEmpty else { errorText = "Сначала выберите модель в меню сверху или в настройках."; return }
        let content = text.isEmpty ? "Реши задание с фото" : text
        session.messages.append(ChatMessage(role: "user", content: content, attachments: attachments))
        if session.title == "Новый чат" || session.title.isEmpty { let t = text.isEmpty ? "Фото" : text; session.title = t.count > 36 ? String(t.prefix(36)) + "…" : t }
        store.update(session); input = ""; attachments = []; isAtBottom = true
        persistDraft()
        startAssistantReply()
    }
    func isRetryable(_ error: Error) -> Bool {
        if let api = error as? APIError { return api.retryable }
        if let url = error as? URLError {
            switch url.code {
            case .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed, .badServerResponse: return true
            default: return false
            }
        }
        return false
    }
    func friendlyError(_ error: Error?) -> String {
        guard let e = error else { return "Неизвестная ошибка. Попробуйте ещё раз." }
        let raw = e.localizedDescription
        if raw.contains("401") { return "Неверный API-ключ (401). Проверьте ключ в Настройках." }
        if raw.contains("404") { return "Модель не найдена (404). Выберите другую модель в меню сверху." }
        if raw.contains("429") { return "Слишком много запросов (429). Сервер перегружен, подождите минуту." }
        if raw.contains("402") { return "Лимит провайдера исчерпан (402). Проверьте баланс PositionAPI." }
        if isRetryable(e) { return "Запрос прерван: " + raw }
        return "Ошибка: " + raw + ". Проверьте Base URL, ключ и модель."
    }
    func startAssistantReply() {
        let history = session.messages
        let providerID = settings.activeProviderID
        let request: URLRequest
        do { request = try APIClient.chatRequest(settings: settings, messages: history) }
        catch { errorText = error.localizedDescription; return }
        let reply = ChatMessage(role: "assistant", content: "", model: settings.selectedModel)
        let runID = UUID()
        generationID = runID
        isSending = true
        retryAttempt = 1
        retryDelay = 0
        session.messages.append(reply)
        store.update(session)
        let subject = settings.schoolSubject == "Авто" ? SchoolSkills.detectSubject(text: history.last?.content ?? "") : settings.schoolSubject
        streamTask = Task { @MainActor in
            var finalError: Error?
            for attempt in 1...15 {
                guard !Task.isCancelled, generationID == runID else { return }
                retryAttempt = attempt
                retryDelay = 0
                if attempt > 1 {
                    store.updateMessage(sessionID: sessionID, messageID: reply.id) { $0.thinking = nil }
                }
                do {
                    try await APIClient.streamChat(request: request, onContent: { chunk in
                        guard generationID == runID else { return }
                        store.updateMessage(sessionID: sessionID, messageID: reply.id) { $0.content += chunk }
                    }, onThinking: { chunk in
                        guard generationID == runID else { return }
                        store.updateMessage(sessionID: sessionID, messageID: reply.id) { $0.thinking = ($0.thinking ?? "") + chunk }
                    })
                    guard !Task.isCancelled, generationID == runID else { return }
                    let spoken = session.messages.first(where: { $0.id == reply.id })?.content ?? ""
                    if !spoken.isEmpty, let question = history.last(where: { $0.role == "user" }) {
                        FinalTools.archiveSave(subject: subject, text: question.content, answer: spoken)
                    }
                    if settings.activeProviderID == providerID, settings.verifyAnswers, history.last?.attachments.isEmpty == true,
                       let verdict = await APIClient.verifyAnswer(settings: settings, question: history.last?.content ?? "", answer: spoken),
                       !Task.isCancelled, generationID == runID {
                        store.updateMessage(sessionID: sessionID, messageID: reply.id) { $0.content += "\n\n" + verdict }
                    }
                    guard generationID == runID else { return }
                    isSending = false; retryAttempt = 0; retryDelay = 0; generationID = nil
                    if settings.voiceMode, !spoken.isEmpty { speaker.speak(spoken) }
                    return
                } catch {
                    if Task.isCancelled || generationID != runID { return }
                    finalError = error
                    let partial = session.messages.first(where: { $0.id == reply.id })?.content.isEmpty == false
                    if !isRetryable(error) || partial || attempt >= 15 { break }
                    let delay = Double(min(8, 1 << (attempt - 1)))
                    retryDelay = Int(delay)
                    do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    catch { return }
                }
            }
            guard generationID == runID else { return }
            store.updateMessage(sessionID: sessionID, messageID: reply.id) { message in
                if message.content.isEmpty { message.content = friendlyError(finalError) }
                message.isError = true
                message.errorCode = (finalError as? APIError)?.code ?? (finalError as NSError?)?.code ?? 0
                message.errorMessage = friendlyError(finalError)
            }
            isSending = false; retryAttempt = 0; retryDelay = 0; generationID = nil
        }
    }
    func stopGeneration() {
        if isSending, let reply = session.messages.last, reply.role == "assistant" {
            store.updateMessage(sessionID: sessionID, messageID: reply.id) {
                if $0.content.isEmpty { $0.content = "Генерация остановлена." }
                $0.isError = true; $0.errorCode = URLError.cancelled.rawValue
                $0.errorMessage = "Генерация остановлена. Сохранена полученная часть ответа."
            }
        }
        generationID = nil; streamTask?.cancel(); streamTask = nil
        isSending = false; retryAttempt = 0; retryDelay = 0; speaker.stop(); store.saveNow()
    }
    func regenerate(_ message: ChatMessage) {
        guard !isSending else { return }
        guard store.prepareRetry(sessionID: sessionID, messageID: message.id) else { return }
        startAssistantReply()
    }
    func deleteMessage(_ msg: ChatMessage) { stopGeneration(); session.messages.removeAll { $0.id == msg.id }; store.update(session) }
    func editMessage(_ msg: ChatMessage) {
        guard msg.role == "user", let idx = session.messages.firstIndex(where: { $0.id == msg.id }) else { return }
        stopGeneration()
        input = msg.content
        attachments = msg.attachments
        session.messages.removeSubrange(idx...)
        store.update(session)
    }
}

struct AttachmentThumbView: View {
    let attachment: Attachment
    var body: some View {
        Group {
            if attachment.kind == "image", let data = Data(base64Encoded: attachment.base64), let ui = UIImage(data: data) { Image(uiImage: ui).resizable().scaledToFill().frame(width: 72, height: 72).clipped().cornerRadius(12) }
            else { VStack { Image(systemName: "photo"); Text(String(format: "%.1f МБ", attachment.sizeMB)).font(.caption2) }.frame(width: 72, height: 72).background(Color(.secondarySystemBackground)).cornerRadius(12) }
        }
    }
}

struct AttachmentPreviewView: View {
    let attachment: Attachment
    @Environment(\.dismiss) var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    var body: some View {
        NavigationStack {
            Group {
                if attachment.kind == "image", let data = Data(base64Encoded: attachment.base64), let ui = UIImage(data: data) { Image(uiImage: ui).resizable().scaledToFit().padding().scaleEffect(scale).gesture(MagnificationGesture().onChanged { v in scale = max(1, min(4, lastScale * v)) }.onEnded { _ in lastScale = scale }).onTapGesture(count: 2) { scale = scale > 1 ? 1 : 2; lastScale = scale } }
                else { VStack(spacing: 12) { Image(systemName: "photo").font(.largeTitle); Text(attachment.fileName) } }
            }.navigationTitle(attachment.fileName).toolbar { ToolbarItem(placement: .topBarLeading) { if attachment.kind == "image", let data = Data(base64Encoded: attachment.base64), let ui = UIImage(data: data) { Button("Сохранить") { UIImageWriteToSavedPhotosAlbum(ui, nil, nil, nil) } } }; ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } } }
        }
    }
}

struct MessageRow: View {
    @EnvironmentObject var settings: SettingsStore
    @State private var showThinking = true
    @State private var copied = false
    let message: ChatMessage
    let onRegenerate: () -> Void
    let onDelete: () -> Void
    let onEdit: () -> Void
    let onPreview: (Attachment) -> Void
    let onSpeak: (String) -> Void
    var body: some View {
        VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: 6) {
            if message.role == "assistant" && settings.mellstroyMode { HStack(spacing: 6) { MellAvatarView(size: 28); Text("Помощник").font(.caption.bold()).foregroundStyle(.secondary) } }
            if let thinking = message.thinking, !thinking.isEmpty, message.role == "assistant" { DisclosureGroup("Раздумывание", isExpanded: $showThinking) { Text(thinking).font(.caption).foregroundStyle(.secondary) }.padding(10).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12)) }
            ForEach(message.attachments) { a in Button { onPreview(a) } label: { AttachmentThumbView(attachment: a) } }
            Group { if message.role == "assistant" { MarkdownView(text: message.content.isEmpty ? "..." : message.content) } else { Text(message.content.isEmpty ? "..." : message.content) } }
            .padding(12).background(message.role == "user" ? (settings.mellstroyMode ? Color(red: 0.69, green: 0.25, blue: 0.03) : Color.accentColor) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16)).foregroundStyle(message.role == "user" ? .white : .primary).frame(maxWidth: .infinity, alignment: message.role == "user" ? .trailing : .leading).textSelection(.enabled)
            .contextMenu { Button { UIPasteboard.general.string = message.content } label: { Label("Копировать", systemImage: "doc.on.doc") }; if message.role == "user" { Button(action: onEdit) { Label("Изменить", systemImage: "pencil") } }; Button(role: .destructive, action: onDelete) { Label("Удалить", systemImage: "trash") } }
            if message.isError, let explanation = message.errorMessage, explanation != message.content {
                Text(explanation).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack(spacing: 10) {
                Text(message.createdAt, style: .time).font(.caption2).foregroundStyle(.secondary)
                if message.role == "assistant" && !message.content.isEmpty { Button { UIPasteboard.general.string = message.content; copied = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false } } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }; Button { onSpeak(message.content) } label: { Image(systemName: "speaker.wave.2") }; Button(action: onRegenerate) { Image(systemName: "arrow.clockwise") }; if let m = message.model { Text(m).font(.caption2).foregroundStyle(.secondary).lineLimit(1) } }
                if message.role == "user" { Button { UIPasteboard.general.string = message.content } label: { Image(systemName: "doc.on.doc") }; Button(action: onEdit) { Image(systemName: "pencil") }; Button(action: onDelete) { Image(systemName: "trash") } }
                if message.isError { if message.errorCode != 0 { Text("Ошибка " + String(message.errorCode)).font(.caption.bold()).foregroundStyle(.red) }; Button("Повторить") { onRegenerate() }.font(.caption.bold()).foregroundStyle(.red) }
            }.font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: message.role == "user" ? .trailing : .leading)
    }
}
