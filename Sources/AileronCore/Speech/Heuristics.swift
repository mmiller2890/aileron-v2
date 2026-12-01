import Foundation

public enum BackchannelFilter {
    private static let maxLength = 80
    private static let tokenRegex = try! NSRegularExpression(
        pattern: "^(?:oh\\s+)?(?:yeah|yes|yep|yup|mm+[-\\s]?hm+|mmm+|hmm+|okay|ok|sure|right|uh[-\\s]?huh|oh|wow|ha|no|nope|cool|awesome|got it|i see|makes sense)$",
        options: [.caseInsensitive]
    )
    private static let wordCharRegex = try! NSRegularExpression(
        pattern: "[\\p{L}\\p{N}]",
        options: []
    )
    private static let separators = CharacterSet(charactersIn: ".,!;")

    public static func isBackchannel(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.contains("?") { return false }

        let fullRange = NSRange(trimmed.startIndex..., in: trimmed)
        if wordCharRegex.firstMatch(in: trimmed, range: fullRange) == nil {
            return true
        }
        if trimmed.count > maxLength {
            return false
        }

        let pieces = trimmed
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !pieces.isEmpty else { return true }
        return pieces.allSatisfy { piece in
            let range = NSRange(piece.startIndex..., in: piece)
            return tokenRegex.firstMatch(in: piece, range: range) != nil
        }
    }
}

public enum QuestionGate {
    public static let minAutoAnswerWords: Int = 4
    public static let minAutoAnswerConfidence: Float = 0.70

    private static let trivialQuestionPattern = try! NSRegularExpression(
        pattern: "^(?:oh[,\\s]+|well[,\\s]+|um[,\\s]+|uh[,\\s]+|wait[,\\s]+|so[,\\s]+)*(?:what|huh|really|right|yeah|yes|no|okay|ok|sure|sorry|pardon|excuse me|you know|isn't it|aren't they|don't you|didn't it)\\?*$",
        options: [.caseInsensitive]
    )
    private static let questionMarkPattern = try! NSRegularExpression(
        pattern: "\\?",
        options: []
    )
    private static let leadingPromptPattern = try! NSRegularExpression(
        pattern: "^(?:so[,\\s]+|and[,\\s]+|now[,\\s]+|okay[,\\s]+|ok[,\\s]+|well[,\\s]+|um[,\\s]+|uh[,\\s]+)*(?:tell me|explain|describe|walk me through|talk me through|talk about|give me|define|compare|name|list|share|elaborate)\\b",
        options: [.caseInsensitive]
    )
    private static let leadingWhQuestionPattern = try! NSRegularExpression(
        pattern: "^(?:so[,\\s]+|and[,\\s]+|now[,\\s]+|okay[,\\s]+|ok[,\\s]+|well[,\\s]+|um[,\\s]+|uh[,\\s]+)*(?:(?:what|which)(?:['’](?:s|d|re|ve)|\\s+(?:[a-z]+\\s+){0,2}(?:is|are|was|were|do|does|did|would|could|should|will|can|have|has|had|makes?|happens?|comes?|about|if))|how(?:['’](?:s|d|re)|\\s+(?:many|much|long|often|far|well|do|does|did|would|could|should|will|can|is|are|was|were|have|has|had|about|to))|(?:why|when|where|who|whom|whose)(?:['’](?:s|d|re|ve)|\\s+(?:is|are|was|were|do|does|did|would|could|should|will|can|have|has|had|owns?|handles?|manages?)))\\b",
        options: [.caseInsensitive]
    )
    private static let leadingAuxiliaryQuestionPattern = try! NSRegularExpression(
        pattern: "^(?:so[,\\s]+|and[,\\s]+|now[,\\s]+|okay[,\\s]+|ok[,\\s]+|well[,\\s]+|um[,\\s]+|uh[,\\s]+)*(?:(?:have\\s+(?:you|we|they|i))|(?:(?:can|could|would|will|should|shall|do|does|did|is|are|was|were|has|had|may|might)\\s+(?:you|we|they|i|it|this|that|there|he|she|your|anyone|someone)))\\b",
        options: [.caseInsensitive]
    )
    private static let embeddedPattern = try! NSRegularExpression(
        pattern: "\\b(?:can you|could you|would you|will you|do you|did you|have you|are you|tell me about|tell me how|tell me why|explain how|explain why|describe a time|describe how|walk me through|what is|what are|what['’]s|what was|what were|what do you|what you(?:['’]d|\\s+would) do differently|how do you|how would you|how did you|how does|how (?:did|would) that turn out|how you(?:['’]d|\\s+(?:would|handle|determine|communicate|prioritize|view))|why do you|why would you|why is|give me an example|give an example|any examples? (?:of|where|when)|a time (?:when|where)|lessons? learned|go over your|feel free to (?:share|walk|go over|explain|describe))\\b",
        options: [.caseInsensitive]
    )

    public static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    public static func isLikelyQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if trivialQuestionPattern.firstMatch(in: trimmed, range: range) != nil {
            return false
        }
        if questionMarkPattern.firstMatch(in: trimmed, range: range) != nil {
            return true
        }
        if leadingPromptPattern.firstMatch(in: trimmed, range: range) != nil {
            return true
        }
        if leadingWhQuestionPattern.firstMatch(in: trimmed, range: range) != nil {
            return true
        }
        if leadingAuxiliaryQuestionPattern.firstMatch(in: trimmed, range: range) != nil {
            return true
        }
        return embeddedPattern.firstMatch(in: trimmed, range: range) != nil
    }

    public static func shouldAutoAnswer(_ text: String, confidence: Float = 1.0) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isLikelyQuestion(trimmed) else { return false }
        guard confidence >= minAutoAnswerConfidence else { return false }
        return wordCount(trimmed) >= minAutoAnswerWords
    }
}

public enum DominantSpeakerSelector {
    public static let minActiveFrames: Int32 = 3

    public static func selectSpeaker(from counts: [Int32]) -> String? {
        var bestSlot: Int?
        var bestCount: Int32 = 0
        for (slot, count) in counts.enumerated() {
            if count >= minActiveFrames && count > bestCount {
                bestSlot = slot
                bestCount = count
            }
        }
        guard let slot = bestSlot else { return nil }
        return "Speaker \(slot + 1)"
    }
}
