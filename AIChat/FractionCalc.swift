import Foundation

enum FractionCalc {
    static func gcd(_ a: Int, _ b: Int) -> Int { var x = a.magnitude; var y = b.magnitude; while y != 0 { let r = x % y; x = y; y = r }; return Int(min(max(x, 1), UInt(Int.max))) }
    static func simplify(_ n: Int, _ d: Int) -> String {
        guard d != 0, n != Int.min, d != Int.min else { return "Недопустимая дробь" }
        let g = gcd(n, d); let sign = d < 0 ? -1 : 1
        let numerator = n / g * sign; let denominator = d / g * sign
        return denominator == 1 ? "\(numerator)" : "\(numerator)/\(denominator)"
    }
    private static func valid(_ values: Int...) -> Bool { values.allSatisfy { (-1_000_000...1_000_000).contains($0) } }
    static func add(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> String {
        guard b != 0, d != 0, valid(a, b, c, d) else { return "Знаменатели не равны нулю; модуль числа не больше 1 000 000." }
        let lcm = abs(b / gcd(b, d) * d)
        let n1 = a * (lcm / b); let n2 = c * (lcm / d)
        return "\(a)/\(b) + \(c)/\(d)\nОбщий знаменатель: \(lcm)\nДополнительные множители: \(lcm / b) и \(lcm / d)\n= \(n1)/\(lcm) + \(n2)/\(lcm)\n= \(n1 + n2)/\(lcm)\nОтвет: \(simplify(n1 + n2, lcm))"
    }
    static func multiply(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> String {
        guard b != 0, d != 0, valid(a, b, c, d) else { return "Знаменатели не равны нулю; модуль числа не больше 1 000 000." }
        return "\(a)/\(b) × \(c)/\(d)\n= (\(a) × \(c)) / (\(b) × \(d))\n= \(a * c)/\(b * d)\nОтвет: \(simplify(a * c, b * d))"
    }
    static func percent(of number: Double, p: Double) -> String {
        guard number.isFinite, p.isFinite, abs(number) <= 1_000_000, abs(p) <= 1_000_000 else { return "Введи конечные числа по модулю не больше 1 000 000." }
        func fmt(_ v: Double) -> String { String(format: "%.10g", locale: Locale(identifier: "ru_RU"), v) }
        let product = number * p
        var steps = "\(fmt(p))% от \(fmt(number))\n"
        if number >= 0, p >= 0, number.rounded() == number, p.rounded() == p {
            steps += ColumnMath.multiply(Int(number), Int(p)) + "\n"
        } else { steps += "\(fmt(number)) × \(fmt(p)) = \(fmt(product))\n" }
        return steps + "Делим на 100: \(fmt(product)) / 100 = \(fmt(product / 100))\nОтвет: \(fmt(product / 100))"
    }
    static func percentPrompt() -> String { "Проценты: умножь число на процент и раздели на 100. Сохраняй десятичные знаки." }
}
