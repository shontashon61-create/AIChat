import SwiftUI
import WebKit

struct CDZAutoPlayer: View {
    let homework: MeshHomework
    let token: String
    let minutes: Double
    @Environment(\.dismiss) private var dismiss
    @State private var tasks: [CDZTask] = []
    @State private var status = "Загружаю доступные ответы…"
    @State private var loading = true
    @State private var webView: WKWebView?
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack { if loading { ProgressView() }; Text(status).font(.caption); Spacer() }.padding(10)
                if !tasks.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(tasks) { task in
                                Button { UIPasteboard.general.string = task.answer } label: {
                                    VStack(alignment: .leading) { Text(task.question).lineLimit(2); Text(task.answer).bold(); Text("Копировать").font(.caption2) }.frame(width: 200)
                                }.buttonStyle(.bordered)
                            }
                        }.padding(.horizontal)
                    }.frame(maxHeight: 140)
                }
                CDZWebView(urlString: homework.link, token: token, webView: $webView)
            }
            .navigationTitle("Задание МЭШ")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } } }
            .task {
                let found = await CDZResolver.fetch(link: homework.link, token: token)
                guard !Task.isCancelled else { return }
                tasks = found ?? []; loading = false
                status = tasks.isEmpty ? "Ответы через API недоступны. Открой задание или отправь фото в чат." : "Сверь условие перед переносом ответа. Статус сдачи показан на сайте."
            }
        }
    }
}

struct CDZWebView: UIViewRepresentable {
    let urlString: String
    let token: String
    @Binding var webView: WKWebView?
    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView()
        DispatchQueue.main.async { webView = w }
        if let url = URL(string: urlString), url.scheme == "https",
           let host = url.host, host == "mos.ru" || host.hasSuffix(".mos.ru") {
            // Shared website cookie storage supplies credentials only to their own domain.
            w.load(URLRequest(url: url))
        } else { w.loadHTMLString("<p>Некорректная ссылка МЭШ.</p>", baseURL: nil) }
        return w
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
