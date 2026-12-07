import Foundation
import SwiftUI
import Combine
import Security
import WebKit

struct MeshHomework: Identifiable, Codable, Equatable {
    var id: String
    var subject: String
    var text: String
    var date: String
    var isDigital: Bool
    var link: String
    var answer: String?
}

enum MeshKeychain {
    static func save(_ v: String) {
        let d = v.data(using: .utf8) ?? Data()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "mesh_aupd_token"]
        SecItemDelete(q as CFDictionary)
        var add = q; add[kSecValueData as String] = d
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "mesh_aupd_token", kSecReturnData as String: true]
        var r: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func delete() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "mesh_aupd_token"]
        SecItemDelete(q as CFDictionary)
    }
}

struct MeshStudent: Identifiable {
    let id: String
    let name: String
}

@MainActor class MeshStore: ObservableObject {
    @Published var homeworks: [MeshHomework] = []
    @Published var lessons: [LessonItem] = []
    @Published var isLoading = false
    @Published var error: String?
    @Published var solvingStatus: String = ""
    @Published var solvingIndex: Int = 0
    @Published var studentId: String = UserDefaults.standard.string(forKey: "meshStudentId") ?? ""
    @Published var isLoggedIn = false
    @Published var students: [MeshStudent] = []
    private var profileId = ""
    private var profileType = "student"
    private var accountGeneration = UUID()
    init() { isLoggedIn = !(MeshKeychain.load() ?? "").isEmpty }
    var token: String? { MeshKeychain.load() }
    func saveToken(_ t: String) {
        let value = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        MeshKeychain.save(value); isLoggedIn = true
    }
    func logout() {
        accountGeneration = UUID()
        MeshKeychain.delete(); homeworks = []; lessons = []; students = []; studentId = ""; profileId = ""; isLoggedIn = false
        UserDefaults.standard.removeObject(forKey: "meshStudentId")
        WKWebsiteDataStore.default().fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            let meshRecords = records.filter { $0.displayName == "mos.ru" || $0.displayName.hasSuffix(".mos.ru") }
            WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: meshRecords) {}
        }
    }
    func discoverStudents() async {
        guard let token, !token.isEmpty else { return }
        let generation = accountGeneration
        var req = URLRequest(url: URL(string: "https://school.mos.ru/api/family/web/v1/profile")!, timeoutInterval: 30)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("aupd_token=\(token)", forHTTPHeaderField: "Cookie")
        req.setValue("familyweb", forHTTPHeaderField: "X-mes-subsystem")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard generation == accountGeneration else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw APIError(message: "Профиль МЭШ: HTTP \(code). Войди заново или укажи person ID вручную.", retryable: false, code: code) }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.cannotParseResponse) }
            let profile = root["profile"] as? [String: Any] ?? [:]
            profileId = profile["id"].map { String(describing: $0) } ?? ""
            profileType = profile["type"] as? String ?? "student"
            var children = root["children"] as? [[String: Any]] ?? []
            if children.isEmpty, profile["person_id"] != nil || profile["contingent_guid"] != nil { children = [profile] }
            students = children.compactMap { child in
                guard let id = (child["contingent_guid"] ?? child["person_id"]) as? String, !id.isEmpty else { return nil }
                let name = [child["last_name"], child["first_name"], child["class_name"]].compactMap { $0 as? String }.joined(separator: " ")
                return MeshStudent(id: id, name: name.isEmpty ? "Ученик" : name)
            }
            if students.count == 1 { studentId = students[0].id; saveStudentId() }
            else if !students.contains(where: { $0.id == studentId }) { studentId = "" }
            if students.isEmpty { error = "МЭШ не вернул person ID ученика. Можно открыть дневник в браузере или ввести ID вручную." }
            else { error = nil }
        } catch { if generation == accountGeneration { self.error = error.localizedDescription } }
    }
    func saveStudentId() { UserDefaults.standard.set(studentId, forKey: "meshStudentId") }
    func fetchHomeworks() async {
        guard !isLoading else { return }
        let generation = accountGeneration
        defer { isLoading = false }
        await MainActor.run { isLoading = true; error = nil }
        guard let token = token, !token.isEmpty else { await MainActor.run { error = "Сначала войди в МЭШ"; isLoading = false }; return }
        if studentId.isEmpty || profileId.isEmpty { await discoverStudents() }
        guard generation == accountGeneration else { return }
        guard !studentId.trimmingCharacters(in: .whitespaces).isEmpty else { if error == nil { error = "Выбери ученика из списка." }; return }
        saveStudentId()
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        let from = df.string(from: Date())
        let to = df.string(from: Calendar.current.date(byAdding: .day, value: 6, to: Date()) ?? Date())
        var components = URLComponents(string: "https://school.mos.ru/api/eventcalendar/v1/api/events")!
        components.queryItems = [URLQueryItem(name: "person_ids", value: studentId), URLQueryItem(name: "begin_date", value: from), URLQueryItem(name: "end_date", value: to), URLQueryItem(name: "expand", value: "homework,marks")]
        guard let url = components.url else { error = "Некорректный ID ученика"; return }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue("aupd_token=\(token)", forHTTPHeaderField: "Cookie")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(profileType, forHTTPHeaderField: "Profile-Type")
        if !profileId.isEmpty { req.setValue(profileId, forHTTPHeaderField: "Profile-Id") }
        req.setValue("familyweb", forHTTPHeaderField: "X-mes-subsystem")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard generation == accountGeneration else { return }
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { let code = (resp as? HTTPURLResponse)?.statusCode ?? 0; throw NSError(domain: "MESH", code: code, userInfo: [NSLocalizedDescriptionKey: "МЭШ вернул ошибку " + String(code) + ". Токен мог устареть — войди заново."]) }
            let list = parse(data: data)
            let events = Self.events(data: data) ?? []
            guard Self.events(data: data) != nil else { throw APIError(message: "МЭШ изменил формат расписания. Открой дневник через сайт.", retryable: false, code: 1003) }
            let ls = ScheduleParser.lessons(from: events)
            await MainActor.run { homeworks = list; lessons = ls; isLoading = false; if list.isEmpty { error = "Заданий на неделю нет или МЭШ не отдал их по этому ID" } }
        } catch {
            let message = error.localizedDescription
            if generation == accountGeneration { self.error = message }
        }
    }
    func parse(data: Data) -> [MeshHomework] {
        guard let arr = Self.events(data: data) else { return [] }
        var out: [MeshHomework] = []
        for ev in arr {
            let subject = (ev["subject_name"] as? String) ?? (ev["subject"] as? String) ?? "Предмет"
            let date = (ev["date"] as? String) ?? (ev["begin_date"] as? String) ?? ""
            var texts: [String] = []
            var link = ""
            if let hw = ev["homework"] as? [String: Any] {
                if let ds = hw["descriptions"] as? [[String: Any]] { texts = ds.compactMap { $0["description"] as? String } }
                if let d = hw["description"] as? String { texts.append(d) }
                link = (hw["link"] as? String) ?? ""
            }
            if let hws = ev["homeworks"] as? [[String: Any]] { for h in hws { if let d = h["description"] as? String { texts.append(d) } } }
            let text = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let id = "\(ev["id"] ?? UUID().uuidString)-\(out.count)"
            out.append(MeshHomework(id: id, subject: subject, text: text, date: date, isDigital: text.contains("ЦДЗ") || link.contains("uchebnik"), link: link, answer: homeworks.first(where: { $0.id == id && $0.text == text })?.answer))
        }
        return out
    }
    static func events(data: Data) -> [[String: Any]]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let list = root as? [[String: Any]] { return list }
        if let dict = root as? [String: Any] { return (dict["response"] ?? dict["events"] ?? dict["data"]) as? [[String: Any]] }
        return nil
    }
    func solve(_ hw: MeshHomework, settings: SettingsStore) async -> String? {
        if hw.isDigital, !hw.link.isEmpty, let token = token, let tasks = await CDZResolver.fetch(link: hw.link, token: token), !tasks.isEmpty { return CDZResolver.format(tasks) }
        let q = "Предмет: \(hw.subject)\nЗадание:\n\(hw.text)"
        return await APIClient.complete(settings: settings, model: settings.selectedModel, system: SchoolSkills.systemPrompt(settings: settings, lastUserText: q), user: q)
    }
    func solveAll(settings: SettingsStore, minutes: Double = 10) async {
        let pending = homeworks.filter { $0.answer == nil }
        guard !pending.isEmpty else { return }
        let generation = accountGeneration
        for (n, hw) in pending.enumerated() {
            guard !Task.isCancelled, generation == accountGeneration else { return }
            await MainActor.run { solvingIndex = n + 1; solvingStatus = "Решаю " + String(n + 1) + " из " + String(pending.count) }
            if let a = await solve(hw, settings: settings), !Task.isCancelled, generation == accountGeneration,
               let i = homeworks.firstIndex(where: { $0.id == hw.id }) {
                homeworks[i].answer = a
                FinalTools.archiveSave(subject: hw.subject, text: hw.text, answer: a)
                if !hw.link.isEmpty { CDZDatabase.save(link: hw.link, answer: a) }
            }
        }
        solvingStatus = "Ответы получены: \(homeworks.filter { $0.answer != nil }.count) из \(homeworks.count). Сдачу проверь в МЭШ."
    }
    func fetchAndSolveAll(settings: SettingsStore, minutes: Double = 10) async {
        if homeworks.isEmpty { await fetchHomeworks() }
        await solveAll(settings: settings, minutes: minutes)
    }
}
