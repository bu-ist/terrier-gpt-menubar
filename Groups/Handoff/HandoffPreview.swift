import Foundation

/// One frozen snapshot. Constructing or dismissing it must never publish a handoff.
struct HandoffPreview {
    let brief: String
    let sources: HandoffSources
    let match: HandoffExtractor.Match?
    let pageTitle: String
    let pageURL: URL?

    init(sources: HandoffSources, pageTitle: String, pageURL: URL?, task: String, contexts: [CapturedContext]) {
        self.sources = sources
        self.pageTitle = pageTitle
        self.pageURL = pageURL
        let match = HandoffExtractor.extract(from: sources, contract: nil, untypedBlocks: false)
        self.match = match

        var answer = sources.answer
        var structured: (contract: String?, json: String)?
        if let match, let prose = sources.prose(for: match), prose != answer,
           let json = try? HandoffStore.encode(match.payload) {
            answer = prose
            structured = (match.contract, json)
        }
        brief = HandoffBrief(
            task: task,
            question: sources.lastUserMessage,
            contexts: contexts,
            answer: answer,
            structured: structured,
            conversationTitle: pageTitle,
            conversationURL: pageURL
        ).markdown
    }
}
