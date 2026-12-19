import Foundation

extension Date {
    /// Start at the minute boundary. Setting seconds to zero *after* adding minutes
    /// asks Calendar for the next match, which can advance the result by another minute.
    func nextQuarterHour(in calendar: Calendar = .current) -> Date {
        let minute = calendar.dateInterval(of: .minute, for: self)?.start ?? self
        let remaining = 15 - calendar.component(.minute, from: minute) % 15
        return minute.addingTimeInterval(TimeInterval(remaining * 60))
    }
}
