import SwiftUI
import UIKit

enum Mellstroy {
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.62, blue: 0.24, alpha: 1) : UIColor(red: 0.69, green: 0.25, blue: 0.03, alpha: 1)
    })
    static let accent2 = Color(red: 0.98, green: 0.20, blue: 0.32)
    static let dark = Color(red: 0.08, green: 0.05, blue: 0.02)
    static let wallpapers = ["Градиент", "Мемы", "Тёмный стрим", "Выкл"]
    static let icons: [String: String] = [
        "newChat": "bolt.fill",
        "history": "clock.arrow.circlepath",
        "settings": "slider.horizontal.3",
        "send": "paperplane.fill",
        "photo": "camera.fill",
        "gallery": "photo.fill",
        "school": "graduationcap.fill",
        "mesh": "book.fill",
        "tools": "backpack.fill",
        "test": "checklist",
        "copy": "doc.on.doc.fill",
        "speak": "speaker.wave.2.fill",
        "regen": "arrow.clockwise",
        "delete": "trash.fill",
        "edit": "pencil",
        "stop": "stop.circle.fill",
        "down": "arrow.down",
        "fire": "flame.fill",
        "crown": "crown.fill",
        "money": "banknote.fill",
        "meme": "theatermasks.fill",
        "key": "key.fill"
    ]
    static let emptyTitles = ["Легенда на связи", "Что решаем, чемпион?", "Кидай задание — разнесём", "Меллстрой режим: ON", "Стрим пошёл, домашка горит"]
    static let emptySubtitles = ["Фото листочка, тест или домашка — только по делу и кратко.", "Нечитаемо на фото? Честно скажу: непонятно именно это задание.", "Три режима: кратко, с решением, подробно. Выбирай и кидай задание."]
    static let jokes = ["Фото → решение → тетрадь.", "Разбираем по одному заданию.", "Кратко. С решением. Подробно."]
    static func randomEmpty() -> (String, String) {
        let i = Int.random(in: 0..<emptyTitles.count)
        return (emptyTitles[i], emptySubtitles[i % emptySubtitles.count])
    }
}

struct MellAvatarView: View {
    var size: CGFloat = 64
    var body: some View {
        Image("MellPortrait").resizable().scaledToFill()
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
        .shadow(color: Mellstroy.accent2.opacity(0.45), radius: 6)
        .accessibilityLabel("Меллстрой — оформление чата")
    }
}

struct MellWallpaperView: View {
    let style: String
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        ZStack {
            if style != "Выкл" {
                Color(.systemBackground)
                LinearGradient(colors: [Mellstroy.accent.opacity(colorScheme == .dark ? 0.09 : 0.07), Color(.systemBackground)], startPoint: .topLeading, endPoint: .bottomTrailing)
                if style == "Мемы" || style == "Тёмный стрим" {
                    VStack(spacing: 56) {
                        ForEach(0..<6, id: \.self) { row in
                            HStack(spacing: 48) {
                                ForEach(["MellPortrait", "MellReaction", "MellSmile"], id: \.self) { name in
                                    Image(name).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 16)).rotationEffect(.degrees(row % 2 == 0 ? -12 : 12))
                                }
                            }
                            .opacity(colorScheme == .dark ? 0.12 : 0.08)
                        }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
