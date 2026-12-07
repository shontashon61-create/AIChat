import SwiftUI
import UIKit
import CoreText

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

enum Exporter {
    static func makePDF(title: String, text: String) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("answer-\(UUID().uuidString).pdf")
        let body = title + "\n\n" + text
        do {
            try renderer.writePDF(to: url) { ctx in
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.black]
                let attributed = NSAttributedString(string: body, attributes: attrs)
                let framesetter = CTFramesetterCreateWithAttributedString(attributed)
                var location = 0
                while location < attributed.length {
                    ctx.beginPage()
                    let cg = ctx.cgContext
                    cg.saveGState(); cg.translateBy(x: 0, y: page.height); cg.scaleBy(x: 1, y: -1)
                    let path = CGPath(rect: page.insetBy(dx: 36, dy: 36), transform: nil)
                    let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
                    CTFrameDraw(frame, cg); cg.restoreGState()
                    let visible = CTFrameGetVisibleStringRange(frame)
                    guard visible.length > 0 else { break }
                    location += visible.length
                }
            }
            return url
        } catch { return nil }
    }
    static func makeImage(title: String, text: String) -> UIImage? {
        let size = CGSize(width: 900, height: 1200)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor.systemBackground.setFill(); UIRectFill(CGRect(origin: .zero, size: size))
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.label]
            (title + "\n\n" + text).draw(with: CGRect(x: 40, y: 40, width: size.width - 80, height: size.height - 80), options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
        }
    }
    static func makeDocument(title: String, text: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("answer-\(UUID().uuidString).txt")
        do { try (title + "\n\n" + text).write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }
}

struct PhotoPDFView: View {
    private struct Page: Identifiable { let id = UUID(); var image: UIImage }
    @State private var photos: [Page] = []
    @State private var showPicker = false
    @State private var document: URL?
    @State private var sharing = false
    var body: some View {
        List {
            Section("Фото → PDF") {
                Text("Страницы сохранят пропорции и порядок выбора. Поверни или удали лишнюю страницу перед экспортом.").font(.caption).foregroundStyle(.secondary)
                Button("Добавить страницы") { showPicker = true }
                ForEach(photos) { page in
                    HStack {
                        Image(uiImage: page.image).resizable().scaledToFit().frame(width: 80, height: 110)
                        Text("Страница \((photos.firstIndex(where: { $0.id == page.id }) ?? 0) + 1)")
                        Spacer()
                        Button("Повернуть") { if let index = photos.firstIndex(where: { $0.id == page.id }) { photos[index].image = rotate(photos[index].image) } }.buttonStyle(.borderless)
                    }
                }.onDelete { photos.remove(atOffsets: $0) }.onMove { photos.move(fromOffsets: $0, toOffset: $1) }
                Button("Создать PDF") { document = QuickTools.pdfFromImages(images: photos.map(\.image)); sharing = document != nil }.disabled(photos.isEmpty)
            }
        }.navigationTitle("Фото в PDF").toolbar { EditButton() }
        .sheet(isPresented: $showPicker) { PhotoPicker { data, _, _ in if let image = UIImage(data: data) { photos.append(Page(image: image)) } } }
        .sheet(isPresented: $sharing) { if let document { ShareSheet(items: [document]) } }
    }
    private func rotate(_ image: UIImage) -> UIImage {
        let size = CGSize(width: image.size.height, height: image.size.width)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            context.cgContext.rotate(by: .pi / 2)
            image.draw(in: CGRect(x: -image.size.width / 2, y: -image.size.height / 2, width: image.size.width, height: image.size.height))
        }
    }
}
