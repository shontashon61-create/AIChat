import Foundation

struct ModelsResponse: Decodable {
    let data: [ModelItem]
    enum CodingKeys: String, CodingKey { case data }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let items = try? c.decode([ModelItem].self, forKey: .data) { data = items }
        else if let strs = try? c.decode([String].self, forKey: .data) { data = strs.map { ModelItem(id: $0) } }
        else { throw DecodingError.dataCorruptedError(forKey: .data, in: c, debugDescription: "Сервер вернул неизвестный формат списка моделей") }
    }
}
struct ModelItem: Decodable { let id: String }
struct StreamDelta: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable { let content: String?; let reasoning_content: String?; let reasoning: String?; let thinking: String? }
        let delta: Delta?
        let message: Delta?
    }
    let choices: [Choice]?
}

struct APIError: LocalizedError {
    let message: String
    let retryable: Bool
    var code: Int = 0
    var errorDescription: String? { message }
}

/// Decodes one OpenAI-compatible SSE data event. Protocol failures are explicit.
enum StreamEvent {
    case delta(content: String, thinking: String, finishReason: String?)
    case done
    case metadata

    static func parse(_ payload: String) throws -> StreamEvent {
        if payload == "[DONE]" { return .done }
        guard let data = payload.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError(message: "Повреждённый ответ сервера (1001).", retryable: false, code: 1001)
        }
        if let error = root["error"] {
            let details = error as? [String: Any]
            let code = (details?["code"] as? Int) ?? Int(details?["code"] as? String ?? "") ?? 1002
            throw APIError(message: details?["message"] as? String ?? "Ошибка потока: \(error)", retryable: code == 429 || (500...599).contains(code), code: code)
        }
        guard let choices = root["choices"] as? [[String: Any]] else {
            throw APIError(message: "Неподдерживаемый формат ответа (1003).", retryable: false, code: 1003)
        }
        guard let choice = choices.first else { return .metadata } // usage-only chunk
        let delta = (choice["delta"] ?? choice["message"]) as? [String: Any] ?? [:]
        if let content = delta["content"], !(content is NSNull), !(content is String) {
            throw APIError(message: "Модель вернула неподдерживаемый тип содержимого (1003).", retryable: false, code: 1003)
        }
        let content = delta["content"] as? String ?? ""
        let thinking = (delta["reasoning_content"] ?? delta["reasoning"] ?? delta["thinking"]) as? String ?? ""
        if !content.isEmpty || !thinking.isEmpty { return .delta(content: content, thinking: thinking, finishReason: choice["finish_reason"] as? String) }
        if let reason = choice["finish_reason"] as? String {
            if reason == "length" { throw APIError(message: "Ответ обрезан лимитом модели (1005).", retryable: false, code: 1005) }
            if reason == "content_filter" { throw APIError(message: "Провайдер остановил ответ фильтром (1006).", retryable: false, code: 1006) }
            return .done
        }
        return .metadata
    }
}

class APIClient {
    static func complete(settings: SettingsStore, model: String, system: String, user: String) async -> String? {
        guard let url = URL(string: settings.cleanBaseURL + "/chat/completions") else { return nil }
        let body: [String: Any] = ["model": model, "messages": [["role": "system", "content": system], ["role": "user", "content": user]], "stream": false, "temperature": 0.1]
        var req = URLRequest(url: url, timeoutInterval: 90)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !settings.apiKey.isEmpty { req.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req), let http = resp as? HTTPURLResponse, http.statusCode == 200, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let choices = json["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any], let content = message["content"] as? String else { return nil }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func verifyAnswer(settings: SettingsStore, question: String, answer: String) async -> String? {
        guard settings.verifyAnswers else { return nil }
        let checker = settings.checkerModel.isEmpty ? settings.availableModels.first(where: { $0.id != settings.selectedModel && !$0.id.lowercased().contains("image") })?.id ?? "" : settings.checkerModel
        guard !checker.isEmpty, checker != settings.selectedModel else { return nil }
        let system = "Ты — строгий проверяющий для 6 класса. Проверь ответ на задание. Если ответ верный — верни только слово ВЕРНО. Если есть ошибка — верни одной строкой: ОШИБКА: что именно неверно и правильный ответ. Ничего больше не пиши."
        let user = "Задание:\n" + question + "\n\nОтвет ученика:\n" + answer
        guard let verdict = await complete(settings: settings, model: checker, system: system, user: user), !verdict.isEmpty else { return nil }
        if verdict.uppercased().hasPrefix("ВЕРНО") { return "✅ Проверено второй моделью (" + checker + "): верно." }
        return "⚠️ Проверка второй моделью (" + checker + "): " + verdict
    }
    @MainActor static func fetchModels(settings: SettingsStore) async {
        guard !settings.isLoadingModels else { return }
        let endpoint = settings.cleanBaseURL
        let key = settings.apiKey
        let providerID = settings.activeProviderID
        let requestID = UUID()
        settings.modelsRequestID = requestID
        defer { if settings.modelsRequestID == requestID { settings.isLoadingModels = false } }
        await MainActor.run { settings.isLoadingModels = true; settings.modelsError = nil; settings.connectionOK = nil }
        do {
            guard let url = URL(string: endpoint + "/models") else { throw URLError(.badURL) }
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.httpMethod = "GET"
            if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard http.statusCode == 200 else {
                let body = String(data: data, encoding: .utf8) ?? ""
                throw NSError(domain: "API", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(String(body.prefix(300)))"])
            }
            let decoded = try JSONDecoder().decode(ModelsResponse.self, from: data)
            let models = Set(decoded.data.map(\.id).filter { !$0.isEmpty }).map { AIModel(id: $0) }.sorted { $0.id < $1.id }
            guard providerID == settings.activeProviderID, requestID == settings.modelsRequestID, endpoint == settings.cleanBaseURL, key == settings.apiKey else { return }
            await MainActor.run {
                settings.availableModels = models
                settings.connectionOK = true
                if models.isEmpty { settings.modelsError = "Сервер вернул пустой список моделей"; settings.connectionOK = false }
                if settings.selectedModel.isEmpty { settings.selectedModel = models.first(where: { let id = $0.id.lowercased(); return !id.contains("image") && !id.contains("audio") && !id.contains("tts") })?.id ?? models.first?.id ?? "" }
                settings.isLoadingModels = false
            }
        } catch {
            guard providerID == settings.activeProviderID, requestID == settings.modelsRequestID, endpoint == settings.cleanBaseURL, key == settings.apiKey else { return }
            await MainActor.run { settings.modelsError = error.localizedDescription; settings.connectionOK = false; settings.isLoadingModels = false }
        }
    }
    static func chatRequest(settings: SettingsStore, messages: [ChatMessage]) throws -> URLRequest {
        guard let url = URL(string: settings.cleanBaseURL + "/chat/completions") else { throw URLError(.badURL) }
        let clean = messages.filter { !$0.isError && !($0.role == "assistant" && $0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        let trimmed = Array(clean.suffix(30))
        var apiMessages: [[String: Any]] = []
        let prompt = SchoolSkills.systemPrompt(settings: settings, lastUserText: trimmed.last(where: { $0.role == "user" })?.content ?? "")
        if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { apiMessages.append(["role": "system", "content": prompt]) }
        for m in trimmed {
            if m.role == "user" && !m.attachments.isEmpty {
                let instruction = m.content + (m.attachments.count > 1 ? "\nФото несколько: сохраняй исходные номера и порядок фото. Если пользователь указал конкретные номера, решай только их." : "") + "\nВажно: если ты не уверен на 90%, что на фото именно это задание и ты точно прочитал его номер, условие, числа и все варианты ответа — не решай догадку. Напиши: «Непонятно именно это задание» и укажи, что именно нечитаемо и какой угол или часть переснять крупнее."
                var parts: [[String: Any]] = [["type": "text", "text": instruction]]
                for a in m.attachments where a.kind == "image" { parts.append(["type": "image_url", "image_url": ["url": "data:\(a.mimeType);base64,\(a.base64)"]]) }
                apiMessages.append(["role": "user", "content": parts])
            } else { apiMessages.append(["role": m.role, "content": m.content]) }
        }
        let effectiveTemp = settings.schoolMode && settings.schoolFormat == "Краткие ответы" ? min(settings.temperature, 0.2) : settings.temperature
        let body: [String: Any] = ["model": settings.selectedModel, "messages": apiMessages, "stream": true, "temperature": effectiveTemp]
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !settings.apiKey.isEmpty { req.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return req
    }

    static func streamChat(request: URLRequest, onContent: @escaping @MainActor (String) -> Void, onThinking: @escaping @MainActor (String) -> Void) async throws {
        try Task.checkCancellation()
        let (bytes, resp) = try await URLSession.shared.bytes(for: request)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode != 200 {
            var errText = ""
            for try await line in bytes.lines { errText += line + "\n"; if errText.count > 2000 { break } }
            let code = http.statusCode
            throw APIError(message: "HTTP \(code): \(String(errText.prefix(500)))", retryable: code == 429 || code >= 500, code: code)
        }
        var receivedContent = false
        var finished = false
        let isSSE = http.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true
        var jsonBody = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            if !isSSE && !line.hasPrefix("data:") { jsonBody += line; continue }
            guard line.hasPrefix("data:") else { continue } // comments/event/id fields
            let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard !payload.isEmpty else { continue }
            switch try StreamEvent.parse(payload) {
            case .delta(let content, let thinking, let reason):
                if !thinking.isEmpty { await onThinking(thinking) }
                if !content.isEmpty { receivedContent = true; await onContent(content) }
                try validateFinish(reason)
                if reason != nil { finished = true }
            case .done: finished = true
            case .metadata: break
            }
            if payload == "[DONE]" { break }
        }
        if !jsonBody.isEmpty {
            switch try StreamEvent.parse(jsonBody) {
            case .delta(let content, let thinking, let reason):
                if !thinking.isEmpty { await onThinking(thinking) }
                if !content.isEmpty { receivedContent = true; await onContent(content) }
                try validateFinish(reason)
                finished = true
            case .done: finished = true
            case .metadata: break
            }
        }
        try Task.checkCancellation()
        guard receivedContent else { throw APIError(message: "Модель не прислала текст ответа (1004).", retryable: true, code: 1004) }
        guard finished else { throw APIError(message: "Поток оборвался. Ответ сохранён не полностью (1007).", retryable: true, code: 1007) }
    }
    static func validateFinish(_ reason: String?) throws {
        if reason == "length" { throw APIError(message: "Ответ обрезан лимитом модели (1005).", retryable: false, code: 1005) }
        if reason == "content_filter" { throw APIError(message: "Провайдер остановил ответ фильтром (1006).", retryable: false, code: 1006) }
    }
}
