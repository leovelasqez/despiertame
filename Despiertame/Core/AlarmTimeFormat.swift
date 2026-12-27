import Foundation

/// Texto para el momento en que sonó una alarma: "a las 14:32" o "el 24 dic, 14:32".
enum AlarmTimeFormat {
    static func since(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard calendar.isDate(date, inSameDayAs: now) else {
            return "el \(date.formatted(.dateTime.day().month().hour().minute()))"
        }
        let time = date.formatted(.dateTime.hour().minute())
        let isOneOClock = time.hasPrefix("1:") || time.hasPrefix("01:")
        return "\(isOneOClock ? "a la" : "a las") \(time)"
    }
}
