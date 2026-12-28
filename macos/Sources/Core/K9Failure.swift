import Foundation

enum K9Failure {
    private static let explanatoryPrefixes = [
        "couldn't", "couldn’t", "could not", "can't", "can’t", "cannot", "failed to", "无法"
    ]
    private static let sentenceEndings: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]

    static func message(_ sentence: String, reason: String?) -> String {
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let last = trimmed.last else { return sentence }
        let closed = sentenceEndings.contains(last) ? trimmed : trimmed + "."
        let lowercased = trimmed.lowercased()
        if explanatoryPrefixes.contains(where: { lowercased.hasPrefix($0) }) {
            return closed
        }
        return String(localized: "store.failure", defaultValue: "\(sentence) \(closed)")
    }
}
