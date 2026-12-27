import Foundation

func timecode(_ seconds: Double, milliseconds: Bool = false) -> String {
    let scale = milliseconds ? 1000 : 100
    let ticks = (max(0, seconds) * Double(scale)).rounded()
    guard seconds.isFinite, ticks < Double(Int.max) else { return "--:--.--" }
    let whole = Int(ticks) / scale
    let hours = whole >= 3600 ? "\(whole / 3600):" : ""
    let format = milliseconds ? "%02lld:%02lld.%03lld" : "%02lld:%02lld.%02lld"
    return hours + String(format: format, whole / 60 % 60, whole % 60, Int(ticks) % scale)
}

struct TimeEntry {
    private let original: Double
    var text: String

    init(_ seconds: Double) {
        original = seconds
        text = timecode(seconds, milliseconds: true)
    }

    func range(to end: TimeEntry, duration: Double) -> Range<Double>? {
        guard let start = seconds(upTo: duration),
              let finish = end.seconds(upTo: duration, relativeTo: start),
              finish - start > 0.00001 else { return nil }
        return start..<finish
    }

    func seconds(upTo duration: Double, relativeTo position: Double? = nil) -> Double? {
        // Keep the exact frame boundary when editing only the other field.
        if text == timecode(original, milliseconds: true) {
            return original >= 0 && original <= duration ? original : nil
        }
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let negative = input.hasPrefix("-") || input.hasPrefix("−")
        let relative = negative || input.hasPrefix("+")
        if relative { input.removeFirst() }
        let parts = input.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 3, let last = parts.last else { return nil }
        var value = 0.0
        for (index, part) in parts.dropLast().enumerated() {
            guard part.allSatisfy(\.isNumber), let number = Double(part),
                  index == 0 || number < 60 else { return nil }
            value = value * 60 + number
        }
        let decimal = last.replacingOccurrences(of: ",", with: ".")
        guard decimal.allSatisfy({ $0.isNumber || $0 == "." }),
              let seconds = Double(decimal), parts.count == 1 || seconds < 60 else { return nil }
        value = value * 60 + seconds
        if relative {
            guard let position else { return nil }
            value = negative ? position - value : position + value
        }
        // 0.1 + 0.2 can be slightly greater than a 0.3 s project.
        guard value.isFinite, value >= -1e-9, value <= duration + 1e-9 else { return nil }
        return min(duration, max(0, value))
    }
}
