import Foundation

struct RecapPeriod {
  let calendar: Calendar
  let start: Date
  let previous: Date
  let end: Date
  let through: Date
  var key: String {
    String(
      format: "%04d-%02d", calendar.component(.year, from: start),
      calendar.component(.month, from: start))
  }
  var lastDay: Int { calendar.component(.day, from: min(through, end.addingTimeInterval(-1))) }

  init(month: Date, now: Date, zone: TimeZone = .current) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    calendar = cal
    let interval = cal.dateInterval(of: .month, for: month)!
    start = interval.start
    previous = cal.date(byAdding: .month, value: -1, to: interval.start)!
    end = interval.end
    through = min(interval.end, now)
  }

  // Persist the next due month. A sleeping Mac catches up on the next refresh.
  static func due(now: Date, since: Date, zone: TimeZone = .current) -> RecapPeriod? {
    let current = Self(month: now, now: now, zone: zone)
    for month in [current.start, current.previous] {
      let period = Self(month: month, now: now, zone: zone)
      let last = period.calendar.date(byAdding: .day, value: -1, to: period.end)!
      let due = period.calendar.date(bySettingHour: 20, minute: 0, second: 0, of: last)!
      if since < due && now >= due { return period }
    }
    return nil
  }
}

enum Recap {
  enum Source: Int { case local, mini, cloud, gravity, claude }
  struct Event {
    let date: Date
    let source: Source
    var id: String? = nil
    var turn: String? = nil
  }
  struct Point: Codable { let m, a: Int }
  struct Day: Codable {
    let d: Int
    var events: [Point] = []
  }
  struct Input: Codable {
    var days, previous: [Day]
    let firstWeekday: Int
    var unavailable: [String] = []
  }

  static var directory: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Codemon/Recaps", isDirectory: true)
  }

  static func file(_ key: String) -> URL? {
    guard key.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil else {
      return nil
    }
    return directory.appendingPathComponent("Codemon-\(key).html")
  }

  static func input(_ events: [Event], period: RecapPeriod) -> Input {
    let cal = period.calendar
    let count = cal.range(of: .day, in: .month, for: period.previous)!.count
    var input = Input(
      days: (1...period.lastDay).map { Day(d: $0) },
      previous: (1...count).map { Day(d: $0) },
      firstWeekday: (cal.component(.weekday, from: period.start) + 5) % 7)
    var seen = Set<String>()
    let turns = Set(events.filter { $0.source != .cloud }.compactMap(\.turn))
    for event in events.sorted(by: { $0.date < $1.date }) {
      guard event.date >= period.previous, event.date < period.through else { continue }
      if event.source == .cloud, let turn = event.turn, turns.contains(turn) { continue }
      if let id = event.id, !seen.insert(id).inserted { continue }
      let c = cal.dateComponents([.day, .hour, .minute], from: event.date)
      let point = Point(m: c.hour! * 60 + c.minute!, a: event.source.rawValue)
      if event.date < period.start {
        input.previous[c.day! - 1].events.append(point)
      } else {
        input.days[c.day! - 1].events.append(point)
      }
    }
    return input
  }

  static func render(_ input: Input, period: RecapPeriod, resources: URL) throws -> String {
    func data(_ name: String) throws -> Data {
      try Data(contentsOf: resources.appendingPathComponent(name))
    }
    func text(_ name: String) throws -> String { String(decoding: try data(name), as: UTF8.self) }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = period.calendar.timeZone
    func month(_ date: Date, _ format: String) -> String {
      formatter.dateFormat = format
      return formatter.string(from: date)
    }
    let json = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
      .replacingOccurrences(of: "<", with: "\\u003c")
    let app = try text("recap.js").replacingOccurrences(of: "// CATALOG", with: text("catalog.js"))
      .replacingOccurrences(of: "// SLIDESHOW", with: text("slideshow.js"))
    var html = try text("template.html").replacingOccurrences(of: "/*APP*/", with: app)
    for (key, value) in [
      "monthDays": String(period.calendar.range(of: .day, in: .month, for: period.start)!.count),
      "input": json, "month": month(period.start, "MMMM"), "short": month(period.start, "MMM"),
      "previousMonth": month(period.previous, "MMMM"), "prev": month(period.previous, "MMM"),
      "year": month(period.start, "yyyy"),
      "caravan": try data("caravan.png").base64EncodedString(),
      "pixel": try data("jersey-10-latin-400-normal.woff2").base64EncodedString(),
      "sans": try data("plus-jakarta-sans-latin-wght-normal.woff2").base64EncodedString(),
    ] {
      html = html.replacingOccurrences(of: "@\(key)@", with: value)
    }
    for font in ["jersey-10", "plus-jakarta-sans"] {
      html += "<!--\n" + (try text("LICENSE-\(font).txt")) + "\n-->"
    }
    return html
  }
}
