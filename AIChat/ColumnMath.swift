import Foundation

enum ColumnMath {
    static func multiply(_ a: Int, _ b: Int) -> String {
        guard absSafe(a), absSafe(b) else { return "Для столбика введи числа от 0 до 999 999 999." }
        let result = a * b
        let width = max(String(result).count, max(String(a).count, String(b).count) + 2)
        func pad(_ text: String) -> String { String(repeating: " ", count: max(0, width - text.count)) + text }
        var lines = [pad(String(a)), "×" + String(repeating: " ", count: max(0, width - String(b).count - 1)) + String(b), String(repeating: "─", count: width)]
        let digits = String(b).reversed().compactMap { $0.wholeNumberValue }
        if digits.count > 1 {
            for (shift, digit) in digits.enumerated() {
                lines.append(pad(String(a * digit) + String(repeating: " ", count: shift)))
            }
            lines.append(String(repeating: "─", count: width))
        }
        lines.append(pad(String(result)))
        return lines.joined(separator: "\n")
    }
    private static func absSafe(_ n: Int) -> Bool { (0...999_999_999).contains(n) }

    static func divide(_ a: Int, _ b: Int) -> String {
        guard absSafe(a), absSafe(b), b != 0 else { return "Введи неотрицательные числа до 999 999 999; делитель не равен нулю." }
        var lines = ["\(a) │ \(b)", String(repeating: " ", count: String(a).count) + " ├" + String(repeating: "─", count: String(a / b).count + 1), String(repeating: " ", count: String(a).count) + " │ \(a / b)"]
        var rest = 0
        for (index, digit) in String(a).compactMap({ $0.wholeNumberValue }).enumerated() {
            rest = rest * 10 + digit
            if rest >= b {
                let part = (rest / b) * b
                let indent = String(repeating: " ", count: max(0, index + 1 - String(rest).count))
                lines += [indent + String(rest), indent + "−" + String(part), indent + String(repeating: "─", count: String(rest).count + 1)]
                rest -= part
            }
        }
        lines.append("Остаток: \(rest)")
        lines.append("Проверка: \(b) × \(a / b) + \(rest) = \(a)")
        return lines.joined(separator: "\n")
    }
}
