import SwiftUI
import UIKit

struct SchoolToolsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var formulaQuery = ""
    @State private var gradesText = ""
    @State private var a = ""
    @State private var b = ""
    @State private var division = false
    @State private var numerator = ""
    @State private var denominator = ""
    @State private var otherNumerator = ""
    @State private var otherDenominator = ""
    @State private var number = ""
    @State private var percent = ""
    @State private var text = ""
    @State private var taskKind = "Объяснить условие"
    @State private var result = ""
    @State private var busy = false
    @State private var archiveQuery = ""
    @State private var shareURL: URL?
    @State private var sharing = false
    private let tasks = ["Объяснить условие", "Переписать проще", "Проверить сочинение", "Составить сочинение", "Составить презентацию", "Сжать для тетради"]
    private var grades: [Int] { gradesText.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.filter { (2...5).contains($0) } }
    var body: some View {
        List {
            Section("Посчитать без интернета") {
                DisclosureGroup("Умножение и деление в столбик") {
                    Toggle("Деление", isOn: $division)
                    HStack { TextField("Число", text: $a).keyboardType(.numberPad); Text(division ? "÷" : "×"); TextField("Число", text: $b).keyboardType(.numberPad) }
                    if let x = Int(a), let y = Int(b) {
                        ScrollView(.horizontal) { Text(division ? ColumnMath.divide(x, y) : ColumnMath.multiply(x, y)).font(.system(.body, design: .monospaced)).textSelection(.enabled) }
                    }
                }
                DisclosureGroup("Дроби и проценты") {
                    HStack { TextField("1", text: $numerator); Text("/"); TextField("2", text: $denominator); Text("+"); TextField("1", text: $otherNumerator); Text("/"); TextField("3", text: $otherDenominator) }.keyboardType(.numbersAndPunctuation)
                    if let a = Int(numerator), let b = Int(denominator), let c = Int(otherNumerator), let d = Int(otherDenominator) {
                        Text(FractionCalc.add(a, b, c, d)).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        Text(FractionCalc.multiply(a, b, c, d)).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    }
                    HStack { TextField("Число", text: $number); TextField("Процент", text: $percent) }.keyboardType(.decimalPad)
                    if let n = Double(number.replacingOccurrences(of: ",", with: ".")), let p = Double(percent.replacingOccurrences(of: ",", with: ".")) { Text(FractionCalc.percent(of: n, p: p)).font(.system(.callout, design: .monospaced)).textSelection(.enabled) }
                }
                DisclosureGroup("Формулы") {
                    TextField("Площадь, скорость, процент…", text: $formulaQuery)
                    ForEach(Formulas.search(formulaQuery)) { f in VStack(alignment: .leading, spacing: 4) { Text(f.title).bold(); Text(f.formula); Text(f.example).font(.caption).foregroundStyle(.secondary) } }
                }
                DisclosureGroup("Средний балл") {
                    TextField("Оценки: 4 5 3 5", text: $gradesText).keyboardType(.numbersAndPunctuation)
                    if !grades.isEmpty { Text("Средний балл: " + String(format: "%.2f", Grades.average(grades))); Text("Пятёрок до 4,5: \(Grades.neededFor(grades, target: 4.5))"); Text("Это расчёт без весов. Четвертную выставляет учитель.").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Section("Поработать с текстом") {
                Picker("Задача", selection: $taskKind) { ForEach(tasks, id: \.self) { Text($0) } }
                TextEditor(text: $text).frame(minHeight: 100).accessibilityLabel("Текст или тема задания")
                Button(busy ? "Готовлю ответ…" : "Выполнить") { runTool() }.disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || settings.selectedModel.isEmpty)
                if !result.isEmpty {
                    MarkdownView(text: result).textSelection(.enabled)
                    HStack {
                        Button("Копировать") { UIPasteboard.general.string = result }
                        Button("PDF") { shareURL = Exporter.makePDF(title: taskKind, text: TodayTools.clean(result)); sharing = shareURL != nil }
                    }
                    DisclosureGroup("Переписывать по строкам") { CopyStepsView(text: result) }
                }
            }
            Section("Фото и тетрадь") {
                NavigationLink("Собрать фото страниц в PDF") { PhotoPDFView() }
                Button("Переписать фото тетради в текст") { openPhotoTask(TodayTools.notebookOCRPrompt()) }
                Button("Заполнить пропуски по фото") { openPhotoTask(QuickTools.photoAnswersPrompt()) }
                Text("Откроется чат с заданием. Прикрепи фото и нажми отправку.").font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("Как выглядят пометки") {
                    MarkdownView(text: "[[u:Кошка]] [[ud:спит]] [[dash:на окне]].\n\n[[box:Ответ: 42]]\n\n```scheme\nКлетка -> Ядро -> Наследственная информация\n```")
                }
            }
            Section("Архив решений") {
                TextField("Найти по предмету или тексту", text: $archiveQuery)
                let items = TodayTools.searchArchive(query: archiveQuery, items: FinalTools.archiveLoad())
                if items.isEmpty { Text("Завершённые ответы автоматически появятся здесь.").foregroundStyle(.secondary) }
                ForEach(Array(items.reversed())) { item in
                    DisclosureGroup(item.subject + " · " + item.date) {
                        Text(item.text).font(.caption).foregroundStyle(.secondary)
                        MarkdownView(text: item.answer)
                        Button("Копировать") { UIPasteboard.general.string = item.answer }
                    }
                }
                let today = TodayTools.todayText(items: FinalTools.archiveLoad())
                if !today.isEmpty { ShareLink("Поделиться ответами за сегодня", item: today) }
            }
        }
        .navigationTitle("Для учёбы")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }
        .sheet(isPresented: $sharing) { if let shareURL { ShareSheet(items: [shareURL]) } }
    }
    private func runTool() {
        let prompt: String
        switch taskKind {
        case "Переписать проще": prompt = QuickTools.noPalevoPrompt(text: text)
        case "Проверить сочинение": prompt = EssayChecker.prompt(text: text)
        case "Составить сочинение": prompt = EssayHelper.prompt(topic: text, type: "сочинение")
        case "Составить презентацию": prompt = "Подготовь содержимое презентации для 6 класса на 5 слайдов по теме: \(text). Для каждого: заголовок, 3 конкретных тезиса и короткая заметка выступающему. Не выдумывай источники."
        case "Сжать для тетради": prompt = FinalTools.fitPrompt(text)
        default: prompt = QuickTools.simplePrompt(text: text)
        }
        busy = true
        Task { @MainActor in
            let answer = await APIClient.complete(settings: settings, model: settings.selectedModel, system: "Ты школьный помощник для 6 класса. Выполни выбранную задачу на русском. Не выдумывай факты и сохраняй числа исходного текста.", user: prompt)
            result = answer ?? "Не удалось получить ответ. Проверь подключение, ключ и модель в настройках."
            if let answer { FinalTools.archiveSave(subject: settings.schoolSubject, text: text, answer: answer) }
            busy = false
        }
    }
    private func openPhotoTask(_ prompt: String) {
        let chat = store.newChat()
        store.drafts[chat.id] = prompt
        dismiss()
    }
}
