import Foundation

/// How saved files are called: words with places for what is known about each capture, such as "{app} {date}".
public struct FileNamePattern: Codable, Hashable, Sendable {
    public enum Part: String, CaseIterable, Sendable {
        case app, window, date, time, width, height
    }

    public static let standard = FileNamePattern("PixelShot {date} {time}")
    /// File systems stop at 255 bytes, and a number and an ending still have to fit.
    private static let longest = 200

    public var text: String

    public init(_ text: String) { self.text = text }

    /// A capture that somebody named keeps that name.
    public func name(of record: ShotRecord, in timeZone: TimeZone = .current) -> String {
        if let name = record.name { return Self.cleaned(name) }
        let name = fill(record, in: timeZone)
        return name.isEmpty ? Self.standard.fill(record, in: timeZone) : name
    }

    private func fill(_ record: ShotRecord, in timeZone: TimeZone) -> String {
        Self.cleaned(Part.allCases.reduce(text) { name, part in
            name.replacingOccurrences(of: "{\(part.rawValue)}", with: Self.value(of: part, in: record, timeZone), options: .caseInsensitive)
        })
    }

    private static func value(of part: Part, in record: ShotRecord, _ timeZone: TimeZone) -> String {
        func date(_ format: Date.FormatString) -> String {
            record.createdAt.formatted(Date.VerbatimFormatStyle(format: format, timeZone: timeZone, calendar: Calendar(identifier: .gregorian)))
        }
        return switch part {
        case .app: record.appName ?? ""
        case .window: record.windowTitle ?? ""
        case .date: date("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)")
        case .time: date("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)")
        case .width: "\(record.pixelWidth)"
        case .height: "\(record.pixelHeight)"
        }
    }

    /// Without what Finder refuses, and without the holes that something unknown leaves.
    private static func cleaned(_ name: String) -> String {
        var name = name.replacing(/[\/:\p{Cc}]/, with: "-").replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-_.–—")))
        while name.utf8.count > longest { name.removeLast() }
        return name.trimmingCharacters(in: .whitespaces)
    }
}
