import Foundation

func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { fatalError("FAIL: \(name)") }
    print("PASS: \(name)")
}

let legacy = Data("""
[{"title":"Старая домашка","messages":[{"role":"user","content":"1 + 1"},{"role":"assistant","content":"2","isError":false}]}]
""".utf8)
let sessions = try JSONDecoder().decode([ChatSession].self, from: legacy)
check(sessions[0].messages[1].errorCode == 0, "Legacy history defaults")
check(sessions[0].messages[0].attachments.isEmpty, "Legacy attachments")
let roundTrip = try JSONDecoder().decode([ChatSession].self, from: JSONEncoder().encode(sessions))
check(roundTrip == sessions, "History round trip")

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let file = directory.appendingPathComponent("chats.json")
try legacy.write(to: file)
let store = ChatStore(fileURL: file)
let originalID = store.sessions[0].id
let messageID = store.sessions[0].messages[1].id
_ = store.newChat()
store.updateMessage(sessionID: originalID, messageID: messageID) { $0.content += "!" }
check(store.current?.messages.isEmpty == true, "Stream does not leak into selected chat")
check(store.sessions.first { $0.id == originalID }?.messages[1].content == "2!", "Stream targets original message")
let deleted = store.sessions.first { $0.id == originalID }!
store.delete(originalID)
store.update(deleted)
store.updateMessage(sessionID: originalID, messageID: messageID) { $0.content = "late" }
check(!store.sessions.contains { $0.id == originalID }, "Late callback does not resurrect deleted chat")
store.saveNow()
check(ChatStore(fileURL: file).sessions == store.sessions, "Atomic persistence reload")

let brokenFile = directory.appendingPathComponent("partial.json")
try Data("[{\"title\":\"good\",\"messages\":[]},{\"title\":\"bad\",\"messages\":false}]".utf8).write(to: brokenFile)
let recovered = ChatStore(fileURL: brokenFile)
check(recovered.sessions.count == 1 && recovered.storageError != nil, "Partial recovery with visible error")
let recoveryFiles = try FileManager.default.contentsOfDirectory(atPath: directory.path)
check(recoveryFiles.contains { $0.hasPrefix("chats-recovery-") }, "Recovery preserves source bytes")

if case .delta(let content, let reasoning, _) = try StreamEvent.parse("{\"choices\":[{\"delta\":{\"content\":\"42\",\"reasoning_content\":\"check\"}}]}") {
    check(content == "42" && reasoning == "check", "Content and reasoning parsing")
} else { fatalError("Missing delta") }
for payload in ["not-json", "{\"error\":{\"message\":\"bad key\",\"code\":401}}", "{\"choices\":[{\"finish_reason\":\"length\"}]}"] {
    do { _ = try StreamEvent.parse(payload); fatalError("Silent protocol failure") }
    catch is APIError { print("PASS: Explicit stream error") }
}
if case .done = try StreamEvent.parse("[DONE]") { print("PASS: Completion marker") } else { fatalError("Done") }

let preferencesName = "AIChat.tests.\(UUID().uuidString)"
let preferences = UserDefaults(suiteName: preferencesName)!
defer { preferences.removePersistentDomain(forName: preferencesName) }
let settings = SettingsStore(providerDefaults: preferences)
settings.schoolMode = true; settings.schoolSubject = "Математика"; settings.schoolFormat = "Краткие ответы"; settings.examMode = true; settings.noWaterMode = true
let prompt = SchoolSkills.systemPrompt(settings: settings)
check(!prompt.contains("Показывай ход решения, не только ответ"), "Short mode not overridden by subject")
check(!prompt.contains("РЕЖИМ КОНТРОЛЬНОЙ ВКЛЮЧЁН"), "Legacy mode cannot override format")
settings.schoolFormat = "Ответы с решением"
check(SchoolSkills.systemPrompt(settings: settings).contains("Показывай ход решения"), "Solution mode includes working")
let attachment = Attachment(kind: "image", fileName: "test.jpg", mimeType: "image/jpeg", base64: "dGVzdA==")
let photo = ChatMessage(role: "user", content: "Только номер 5", attachments: [attachment])
let request = try APIClient.chatRequest(settings: settings, messages: [photo])
check(photo.content == "Только номер 5", "Photo caption preserved")
let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
let apiMessages = body["messages"] as! [[String: Any]]
let parts = apiMessages.last!["content"] as! [[String: Any]]
check((parts[0]["text"] as! String).contains("Непонятно именно это задание"), "Photo guard only in API payload")

check(ColumnMath.multiply(1421, 4414).hasSuffix("6272294"), "Column multiplication product")
check(ColumnMath.multiply(12, 34).contains("36 "), "Partial products shifted left")
check(ColumnMath.multiply(Int.max, 2).contains("999"), "Overflow rejected")
check(ColumnMath.divide(123, 5).contains("Остаток: 3"), "Long division remainder")
check(FractionCalc.simplify(1, -2) == "-1/2", "Negative denominator normalized")
check(FractionCalc.add(1, 2, 1, 3).contains("5/6"), "Fraction sum")
check(FractionCalc.add(1, 0, 1, 3).contains("нулю"), "Zero denominator rejected")
check(FractionCalc.percent(of: 12.5, p: 2.5).contains("0,3125"), "Decimal percent preserved")
check(!FractionCalc.percent(of: .infinity, p: 2).isEmpty, "Nonfinite input rejected safely")
print("ALL REGRESSION CHECKS PASSED")
let draftStore = ChatStore(fileURL: directory.appendingPathComponent("drafts.json"))
let draftChat = draftStore.newChat()
draftStore.setDraft(sessionID: draftChat.id, text: "Реши номер 5", attachments: [attachment])
draftStore.saveNow()
let draftReload = ChatStore(fileURL: directory.appendingPathComponent("drafts.json"))
check(draftReload.current?.draft == "Реши номер 5" && draftReload.current?.draftAttachments.count == 1, "Photo drafts survive relaunch")
check(draftStore.newChat().id != draftChat.id, "New chat does not reuse an unsent draft")
var conversation = draftStore.sessions.first(where: { $0.id == draftChat.id })!
let oldAnswer = ChatMessage(role: "assistant", content: "Старый ответ")
conversation.messages = [photo, oldAnswer, ChatMessage(role: "user", content: "Другой вопрос"), ChatMessage(role: "assistant", content: "Другой ответ")]
draftStore.update(conversation)
check(draftStore.prepareRetry(sessionID: conversation.id, messageID: oldAnswer.id), "Retry selected answer succeeds")
check(draftStore.sessions.first(where: { $0.id == conversation.id })?.messages == [photo], "Retry uses selected question and photos")
let backup = try draftStore.exportBackup()
defer { try? FileManager.default.removeItem(at: backup) }
let importStore = ChatStore(fileURL: directory.appendingPathComponent("import.json"))
let imported = try importStore.importBackup(Data(contentsOf: backup))
let duplicates = try importStore.importBackup(Data(contentsOf: backup))
check(imported == 2 && duplicates == 0, "Backup import adds chats without duplicates")
let beforeInvalidImport = importStore.sessions
do { _ = try importStore.importBackup(Data("broken".utf8)); fatalError("Invalid backup accepted") } catch {}
check(importStore.sessions == beforeInvalidImport, "Invalid backup leaves history intact")
let stringModels = try JSONDecoder().decode(ModelsResponse.self, from: Data("{\"data\":[\"model-a\",\"model-b\"]}".utf8))
check(stringModels.data.count == 2, "String model lists supported")
do { _ = try JSONDecoder().decode(ModelsResponse.self, from: Data("{\"unexpected\":[]}".utf8)); fatalError("Malformed model list accepted") } catch {}

let providerSuiteName = "AIChat.providers.\(UUID().uuidString)"
let providerPrefs = UserDefaults(suiteName: providerSuiteName)!
defer { providerPrefs.removePersistentDomain(forName: providerSuiteName) }
providerPrefs.set("https://legacy.example/v1", forKey: "baseURL")
providerPrefs.set("legacy-key", forKey: "apiKey")
providerPrefs.set("legacy-model", forKey: "selectedModel")
let providerStore = SettingsStore(providerDefaults: providerPrefs)
let legacyProviderID = providerStore.activeProviderID
check(providerStore.providers.count == 1 && providerStore.apiKey == "legacy-key" && providerStore.selectedModel == "legacy-model", "Legacy connection migrates intact")
providerStore.availableModels = [AIModel(id: "legacy-model")]
let addedProvider = ProviderProfile(name: "Second API", baseURL: "https://second.example/v1", apiKey: "second-key", selectedModel: "second-model")
try providerStore.saveProvider(addedProvider)
check(providerStore.availableModels.isEmpty && providerStore.apiKey == "second-key", "New provider has isolated credentials and models")
providerStore.availableModels = [AIModel(id: "second-model")]
providerStore.checkerModel = "checker-second"
let restoredProviders = SettingsStore(providerDefaults: providerPrefs)
check(restoredProviders.providers.count == 2 && restoredProviders.activeProviderID == addedProvider.id && restoredProviders.checkerModel == "checker-second", "Providers and active selection survive relaunch")
restoredProviders.selectProvider(legacyProviderID)
check(restoredProviders.selectedModel == "legacy-model" && restoredProviders.apiKey == "legacy-key" && restoredProviders.availableModels.count == 1 && restoredProviders.checkerModel.isEmpty, "Switch restores provider-specific settings")
restoredProviders.apiKey = "edited-key"
check(restoredProviders.availableModels.isEmpty, "Credential edit invalidates cached models")
check(SettingsStore(providerDefaults: providerPrefs).apiKey == "edited-key", "Inline credential edits persist")
let beforeInvalidProvider = restoredProviders.providers
do { try restoredProviders.saveProvider(ProviderProfile(name: "Invalid", baseURL: "not a URL")); fatalError("Invalid provider accepted") } catch {}
check(restoredProviders.providers == beforeInvalidProvider, "Invalid provider leaves profiles intact")
restoredProviders.deleteProvider(legacyProviderID)
check(restoredProviders.activeProviderID == addedProvider.id && restoredProviders.apiKey == "second-key", "Deleting active provider selects remaining profile")
restoredProviders.deleteProvider(addedProvider.id)
check(restoredProviders.providers.count == 1, "Last provider remains available")
check(SettingsStore(providerDefaults: providerPrefs).providers.count == 1, "Provider deletion persists")
if case .delta(let content, _, let reason) = try StreamEvent.parse("{\"choices\":[{\"delta\":{\"content\":\"last\"},\"finish_reason\":\"length\"}]}") {
    check(content == "last" && reason == "length", "Final content preserves finish reason")
    do { try APIClient.validateFinish(reason); fatalError("Truncation ignored") }
    catch is APIError { print("PASS: Final chunk truncation reported") }
} else { fatalError("Final content lost") }
