import Foundation

/// A ServiceNow shell can have the right title while the form is still loading.
/// Require two consecutive reads of the same nonempty record before adding a chip.
enum TicketCapture {
    static func wait(
        for ticket: TicketRef,
        timeout: Duration = .seconds(15),
        interval: Duration = .milliseconds(600),
        read: () async throws -> CapturedContext?
    ) async throws -> CapturedContext? {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var previous: CapturedContext?
        while clock.now < deadline {
            try Task.checkCancellation()
            let page = try await read()
            try Task.checkCancellation()
            guard clock.now < deadline else { return nil }
            if let page, ticket.matches(page), hasDetails(page.body, ticket: ticket) {
                // A live form can rewrite its own text between reads. The same record on the
                // same address is enough; identical body text is not required.
                if previous?.url == page.url { return page }
                previous = page
            } else {
                previous = nil
            }
            try await clock.sleep(until: min(clock.now.advanced(by: interval), deadline))
        }
        return nil
    }

    private static func hasDetails(_ body: String, ticket: TicketRef) -> Bool {
        let details = body.replacingOccurrences(of: ticket.number, with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !details.isEmpty else { return false }
        let placeholders = ["loading", "please wait", "sign in", "(no readable text", "(page text unavailable"]
        return !placeholders.contains { details.lowercased().hasPrefix($0) }
    }
}
