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
    private static let longMonologueWordThreshold: Int = 65
    private static let monologueTrailingWords: Int = 55
    private static let monologueOpeningWords: Int = 25

    private static let trivialQuestionPattern = try! NSRegularExpression(
        pattern: "^(?:oh[,\\s]+|well[,\\s]+|um[,\\s]+|uh[,\\s]+|wait[,\\s]+|so[,\\s]+)*(?:what|huh|really|right|yeah|yes|no|okay|ok|sure|sorry|pardon|excuse me|you know|isn't it|aren't they|don't you|didn't it)\\?*$",
        options: [.caseInsensitive]
    )
    private static let shortConfirmEchoPattern = try! NSRegularExpression(
        pattern: "^[\\p{L}\\p{N}'\\-]{1,24}\\?(?:\\s+(?:okay|ok|oh|good|great|got it|sure|yeah|yes|right|cool|awesome)[.,!\\s]*)+$",
        options: [.caseInsensitive]
    )
    private static let smallTalkGreetingPattern = try! NSRegularExpression(
        pattern: #"^(?:(?:(?:hi|hey|hello)(?:[,\s]+[\p{L}'’\-]{1,24})?|awesome|good morning|good afternoon|good evening|sorry|"# +
            #"thanks for joining(?:\s+us)?|thank you for joining(?:\s+us)?|thanks for your time|thank you for your time|thanks|thank you|"# +
            #"oh|okay|ok|well|um|uh|yeah|yes|alright|all right|good|there we go)[,\s.!]*)*(?:how are(?:\s+how are)?\s+you(?:\s+(?:doing|feeling))?|"# +
            #"how['’]s it going|how have you been|are you feeling better|can you hear me(?:\s+(?:okay|ok|now|alright|clearly|fine))?|"# +
            #"can you see me(?:\s+(?:okay|ok|now|alright|yet))?(?:[?.!\s]+no[,\s]+you can['’]t\.?)?|how['’]s that|"# +
            #"is my (?:mic|audio|camera|video|screen) working|how you liking it|how do you like it)(?:\s+(?:so far|today|tonight|this morning|this afternoon|this evening))*[?!.,\s]*$"#,
        options: [.caseInsensitive]
    )
    private static let farewellPattern = try! NSRegularExpression(
        pattern: "\\b(?:bye[\\-\\s]?bye|goodbye|have a (?:good|great|nice|wonderful) (?:rest of your )?day|take care|see you|talk (?:to you )?soon|good talking to you)\\b",
        options: [.caseInsensitive]
    )
    private static let rhetoricalTagQuestionPattern = try! NSRegularExpression(
        pattern: "(?:,|\\s)+(?:right|correct|okay|ok|huh|yeah|you know|isn['’]t it|aren['’]t they|wouldn['’]t you|don['’]t you|doesn['’]t it|how about that|does that make sense)\\?",
        options: [.caseInsensitive]
    )
    private static let trailingRightCheckPattern = try! NSRegularExpression(
        pattern: "(?:,|\\s)+(?:right|correct)\\?\\s*$",
        options: [.caseInsensitive]
    )
    private static let candidateConfirmationPredicatePattern = try! NSRegularExpression(
        pattern: "\\b(?:you(?:['’]ve|\\s+have)\\s+(?:ever\\s+|also\\s+|already\\s+|mostly\\s+|mainly\\s+)?(?:used|worked|managed|supported|handled|configured|administered|deployed|built|done|dealt|touched|had\\s+experience|experience)|you(?:['’]ve|\\s+have)\\s+got\\b[^.?!]{0,36}\\b(?:experience|exposure|background|hands[\\-\\s]on|knowledge)|you(?:['’]re|\\s+are)\\s+(?:pretty\\s+|fairly\\s+|very\\s+)?(?:comfortable|familiar|experienced|proficient|fluent|used\\s+to|good)\\s+with|you\\s+(?:also\\s+|already\\s+|regularly\\s+|currently\\s+)?(?:use|support|manage|handle|administer|configure|have\\s+experience|worked\\s+with)|you\\s+know\\s+(?!how\\s+(?!to\\b)|what\\b|why\\b|when\\b|where\\b|that\\b|this\\b|it\\b|they\\b|we\\b|i\\b|sometimes\\b|actually\\b|my\\b|our\\b|the\\s+drill\\b)[a-z0-9]|you\\s+did\\s+(?:[a-z0-9'\\-]+\\s+){0,4}(?:at|for|with|in|support|desk|admin|work|it|engineering|ops|operations)\\b)",
        options: [.caseInsensitive]
    )
    private static let openingStrongPromptPattern = try! NSRegularExpression(
        pattern: "\\b(?:tell\\s+me\\s+(?:a\\s+little\\s+)?(?:more\\s+)?(?:about|what|how|why)|walk\\s+me\\s+through|talk\\s+me\\s+through|describe\\s+(?:a\\s+time|how)|give\\s+me\\s+an\\s+example\\s+(?:of|where|when)|how\\s+would\\s+you|what\\s+would\\s+you)\\b",
        options: [.caseInsensitive]
    )
    private static let conversationalPromptPattern = try! NSRegularExpression(
        pattern: #"\b(?:(?:would|['’]d)\s+love\s+to\s+hear\s+(?:(?:more\s+)?about|what|how|why|(?:like\s+)?an?\s+example)|"# +
            #"walk\s+(?:me|us|as)\s+(?:like\s+)?through|tell\s+me,?\s+[\p{L}'’\-]{1,24},\s+(?:about|what|how|why))\b"#,
        options: [.caseInsensitive]
    )
    private static let reportedSpeechQuestionPattern = try! NSRegularExpression(
        pattern: #"\b(?:(?:asked\s+(?:me|us|them)|(?:asked|said)\s*(?:[:,]\s*)?(?=[“"]))\s*(?:[“"][^”"]{1,400}[”"]|[:,]\s*[^.!?]{1,240}\?)|"# +
            #"(?:he|she|they|i)(?:['’](?:s|re|m)|\s+(?:was|were|is|are|am))\s+like\b[:,]?\s*"# +
            #"(?:[“"][^”"]{1,400}[”"]|[^.!?]{1,240}\?(?:\s*(?:what|are|is|do|did|can|could|would)\b[^.!?]{0,180}\?)*))"#,
        options: [.caseInsensitive]
    )
    private static let selfAnsweredPattern = try! NSRegularExpression(
        pattern: #"\b(?:(?:is\s+(?:that|it)\s+not|isn['’]t\s+(?:that|it))\b[^.!?]{0,200}\?\s*(?:yeah|yes|no)\b[,.!\s]*|"# +
            #"(?:could|can|should)\s+i\b[^.!?]{0,180}\?(?:\s*[^.!?]{1,60}[.!])?\s*(?:it['’]s\s+like,?\s+)?(?:no|yeah|yes)\b[,.!\s]*)"#,
        options: [.caseInsensitive]
    )
    private static let closingQuestionPattern = try! NSRegularExpression(
        pattern: #"^(?:(?:ok(?:ay)?|well|um|uh|so|and|now|yeah|then)[,.!\s]+)*(?:do you have )?any (?:more |other )?questions (?:for us|for me)[?!.\s]*$"#,
        options: [.caseInsensitive]
    )
    private static let selfDirectedRhetoricalPattern = try! NSRegularExpression(
        pattern: #"\b(?:how do i|what do i|what now|what else (?:have we got|do we do|is there)|what (?:[a-z]+\s+){0,2}do we|how would i|(?:are we|do we)\b[^.?!]{0,40}\?\s*(?:is it|are we|do we))\b[^.?!]*\?"#,
        options: [.caseInsensitive]
    )
    private static let answeredLeadCheckPattern = try! NSRegularExpression(
        pattern: "^(?:you know [^.?!]{1,28}\\?\\s*(?:(?:yeah|yes|okay|ok)[.,!\\s]*)+)+",
        options: [.caseInsensitive]
    )
    private static let questionMarkPattern = try! NSRegularExpression(
        pattern: "\\?",
        options: []
    )
    private static let leadingFillers = #"^(?:(?:so|and|now|okay|ok|well|um|uh|yeah)[,.\s]+)*"#
    private static let leadingPromptPattern = try! NSRegularExpression(
        pattern: leadingFillers + #"(?:tell me|explain|describe|walk me through|talk me through|talk about|give me|define|compare|name|list|share|elaborate)\b"#,
        options: [.caseInsensitive]
    )
    private static let leadingWhQuestionPattern = try! NSRegularExpression(
        pattern: leadingFillers + #"(?:(?:what|which)(?:['’](?:s|d|re|ve)|\s+(?:[a-z]+\s+){0,2}(?:is|are|was|were|do|does|did|would|could|should|will|can|have|has|had|"# +
            #"makes?|happens?|comes?|about|if))|how(?:['’](?:s|d|re)|\s+(?:many|much|long|often|far|well|do|does|did|would|could|should|will|can|is|are|was|were|have|has|had|about|to))|"# +
            #"(?:why|when|where|who|whom|whose)(?:['’](?:s|d|re|ve)|\s+(?:is|are|was|were|do|does|did|would|could|should|will|can|have|has|had|owns?|handles?|manages?)))\b"#,
        options: [.caseInsensitive]
    )
    private static let leadingAuxiliaryQuestionPattern = try! NSRegularExpression(
        pattern: leadingFillers + #"(?:(?:have\s+(?:you|we|they|i))|(?:(?:can|could|would|will|should|shall|do|does|did|is|are|was|were|has|had|may|might)"# +
            #"\s+(?:you|we|they|i|it|this|that|there|he|she|your|anyone|someone)))\b"#,
        options: [.caseInsensitive]
    )
    private static let embeddedPattern = try! NSRegularExpression(
        pattern: "\\b(?:can you|could you|would you|will you|do you|did you|have you|are you|asking (?:you )?(?:what|how|why|about|if|whether)|tell me (?:a little )?(?:more )?(?:about|what|how|why)|explain how|explain why|describe a time|describe how|walk me through|what is|what are|what['’]s|what was|what were|what do you|what about (?:those|that|this|your|the|when|if)|what you(?:['’]d|\\s+would) do differently|how do you|how would you|how did you|how does|how (?:did|would) that turn out|how you(?:['’]d|\\s+(?:would|handle|determine|communicate|prioritize|view))|why do you|why would you|why is|give me an example|give an example|any examples? (?:of|where|when)|a time (?:when|where)|lessons? learned|go over your|feel free to (?:share|walk|go over|explain|describe))\\b",
        options: [.caseInsensitive]
    )

    public static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    public static func isSmallTalkGreeting(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, wordCount(trimmed) <= 20 else { return false }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if smallTalkGreetingPattern.firstMatch(in: trimmed, range: range) != nil {
            return true
        }
        guard wordCount(trimmed) <= 12,
              let boundary = trimmed.lastIndex(where: { ".!".contains($0) }) else {
            return false
        }
        let tail = trimmed[trimmed.index(after: boundary)...].trimmingCharacters(in: .whitespaces)
        guard tail.lowercased().hasPrefix("how are you"),
              smallTalkGreetingPattern.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)) != nil else {
            return false
        }
        return !isLikelyQuestion(String(trimmed[..<boundary]))
    }

    internal static func isClosingQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return closingQuestionPattern.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil
    }

    private static func stripRhetoricalPatterns(_ text: String) -> String {
        var cleaned = text
        let rSelf = NSRange(cleaned.startIndex..., in: cleaned)
        cleaned = selfAnsweredPattern.stringByReplacingMatches(in: cleaned, range: rSelf, withTemplate: " ")
        let r0 = NSRange(cleaned.startIndex..., in: cleaned)
        cleaned = answeredLeadCheckPattern.stringByReplacingMatches(in: cleaned, range: r0, withTemplate: "")
        let r1 = NSRange(cleaned.startIndex..., in: cleaned)
        cleaned = rhetoricalTagQuestionPattern.stringByReplacingMatches(in: cleaned, range: r1, withTemplate: ".")
        let r2 = NSRange(cleaned.startIndex..., in: cleaned)
        cleaned = selfDirectedRhetoricalPattern.stringByReplacingMatches(in: cleaned, range: r2, withTemplate: "")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isCandidateConfirmationCheck(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        guard let tagMatch = trailingRightCheckPattern.firstMatch(in: text, range: range),
              let tagRange = Range(tagMatch.range, in: text) else {
            return false
        }
        let beforeTag = String(text[..<tagRange.lowerBound])
        let lastSentence: String
        if let boundary = beforeTag.lastIndex(where: { ".!?".contains($0) }) {
            lastSentence = String(beforeTag[beforeTag.index(after: boundary)...])
        } else {
            lastSentence = beforeTag
        }
        let clause = lastSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clause.isEmpty, wordCount(clause) <= 20 else { return false }
        let clauseRange = NSRange(clause.startIndex..., in: clause)
        return candidateConfirmationPredicatePattern.firstMatch(in: clause, range: clauseRange) != nil
    }

    private static func focusWindow(for text: String) -> (text: String, startsAtSentenceBoundary: Bool) {
        let words = text.split { $0.isWhitespace || $0.isNewline }
        guard words.count > longMonologueWordThreshold else {
            return (text, true)
        }
        let tail = Array(words.suffix(monologueTrailingWords))
        let scanLimit = min(15, max(0, tail.count - 5))
        for idx in 0..<scanLimit {
            if let lastChar = tail[idx].last, ".!?".contains(lastChar) {
                let snapped = tail[(idx + 1)...].joined(separator: " ")
                if !snapped.isEmpty {
                    return (snapped, false)
                }
            }
        }
        return (tail.joined(separator: " "), false)
    }

    private static func hasStrongOpeningPrompt(_ text: String) -> Bool {
        let words = text.split { $0.isWhitespace || $0.isNewline }
        guard words.count > longMonologueWordThreshold else { return false }
        let opening = words.prefix(monologueOpeningWords).joined(separator: " ")
        let range = NSRange(opening.startIndex..., in: opening)
        return openingStrongPromptPattern.firstMatch(in: opening, range: range) != nil
            || conversationalPromptPattern.firstMatch(in: opening, range: range) != nil
    }

    public static func isLikelyQuestion(_ text: String) -> Bool {
        let unquoted = reportedSpeechQuestionPattern.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: " "
        )
        let trimmed = unquoted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let fullRange = NSRange(trimmed.startIndex..., in: trimmed)
        if trivialQuestionPattern.firstMatch(in: trimmed, range: fullRange) != nil {
            return false
        }
        if shortConfirmEchoPattern.firstMatch(in: trimmed, range: fullRange) != nil {
            return false
        }

        if hasStrongOpeningPrompt(trimmed) {
            return true
        }

        let window = focusWindow(for: trimmed)
        if isCandidateConfirmationCheck(window.text) {
            return true
        }
        let stripped = stripRhetoricalPatterns(window.text)
        guard !stripped.isEmpty else { return false }
        let strippedRange = NSRange(stripped.startIndex..., in: stripped)

        if wordCount(trimmed) <= 25 && farewellPattern.firstMatch(in: trimmed, range: fullRange) != nil {
            if embeddedPattern.firstMatch(in: stripped, range: strippedRange) == nil {
                return false
            }
        }

        if questionMarkPattern.firstMatch(in: stripped, range: strippedRange) != nil {
            return true
        }
        if window.startsAtSentenceBoundary {
            if leadingPromptPattern.firstMatch(in: stripped, range: strippedRange) != nil {
                return true
            }
            if leadingWhQuestionPattern.firstMatch(in: stripped, range: strippedRange) != nil {
                return true
            }
            if leadingAuxiliaryQuestionPattern.firstMatch(in: stripped, range: strippedRange) != nil {
                return true
            }
        }
        return embeddedPattern.firstMatch(in: stripped, range: strippedRange) != nil
            || conversationalPromptPattern.firstMatch(in: stripped, range: strippedRange) != nil
    }

    public static func shouldAutoAnswer(_ text: String, confidence: Float = 1.0) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSmallTalkGreeting(trimmed) else { return false }
        guard isLikelyQuestion(trimmed) else { return false }
        guard confidence >= minAutoAnswerConfidence else { return false }
        return wordCount(trimmed) >= minAutoAnswerWords
    }
}

public enum TranscriptEchoFilter {
    private static func normalizedTokens(_ text: String) -> [(norm: String, range: Range<String.Index>)] {
        var result: [(String, Range<String.Index>)] = []
        var idx = text.startIndex
        while idx < text.endIndex {
            while idx < text.endIndex && (text[idx].isWhitespace || text[idx].isNewline) {
                idx = text.index(after: idx)
            }
            guard idx < text.endIndex else { break }
            var end = idx
            while end < text.endIndex && !text[end].isWhitespace && !text[end].isNewline {
                end = text.index(after: end)
            }
            let raw = String(text[idx..<end])
            let norm = raw.lowercased().filter { $0.isLetter || $0.isNumber }
            if !norm.isEmpty {
                result.append((norm, idx..<end))
            }
            idx = end
        }
        return result
    }

    public static func stripEcho(micText: String, recentRemoteTexts: [String]) -> String {
        let trimmed = micText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !recentRemoteTexts.isEmpty else { return trimmed }

        let micTokens = normalizedTokens(trimmed)
        guard !micTokens.isEmpty else { return trimmed }
        let micNorms = micTokens.map(\.norm)

        var bestTrimCount = 0

        for remote in recentRemoteTexts {
            let remoteNorms = normalizedTokens(remote).map(\.norm)
            guard remoteNorms.count >= 2 else { continue }

            let remoteSet = Set(remoteNorms)
            if micNorms.count >= 3 && micNorms.count <= remoteNorms.count + 4 {
                let hits = micNorms.filter { remoteSet.contains($0) }.count
                if Double(hits) / Double(micNorms.count) >= 0.80 && containsSubsequenceOverlap(micNorms, in: remoteNorms) {
                    return ""
                }
            }

            let maxPrefix = min(micNorms.count, remoteNorms.count)
            for start in 0..<remoteNorms.count {
                var r = start
                var m = 0
                var matched = 0
                var misses = 0
                var lastMatchedM = 0
                while m < maxPrefix && r < remoteNorms.count {
                    if micNorms[m] == remoteNorms[r] {
                        matched += 1
                        lastMatchedM = m + 1
                        m += 1
                        r += 1
                    } else if m + 1 < maxPrefix && micNorms[m + 1] == remoteNorms[r] && misses < 2 {
                        misses += 1
                        m += 1
                    } else if r + 1 < remoteNorms.count && micNorms[m] == remoteNorms[r + 1] && misses < 2 {
                        misses += 1
                        r += 1
                    } else {
                        break
                    }
                }
                if matched >= 3 && lastMatchedM > bestTrimCount {
                    let matchRatio = Double(matched) / Double(lastMatchedM)
                    if matchRatio >= 0.72 {
                        bestTrimCount = lastMatchedM
                    }
                }
            }
        }

        if bestTrimCount >= micTokens.count {
            return ""
        }
        if bestTrimCount > 0 {
            let cutStart = micTokens[bestTrimCount].range.lowerBound
            let leadingTrimSet = CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: ".,;:!?-"))
            let remainder = String(trimmed[cutStart...].drop(while: { ch in
                ch.unicodeScalars.allSatisfy { leadingTrimSet.contains($0) }
            }))
            return remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func containsSubsequenceOverlap(_ needle: [String], in haystack: [String]) -> Bool {
        var h = 0
        var matched = 0
        for token in needle {
            while h < haystack.count && haystack[h] != token {
                h += 1
            }
            if h < haystack.count {
                matched += 1
                h += 1
            }
        }
        return Double(matched) / Double(needle.count) >= 0.75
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
