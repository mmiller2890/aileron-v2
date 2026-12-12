import os
import XCTest
@testable import AileronCore

final class LiveReliabilityTests: XCTestCase {
    @MainActor
    private func makeEngine(stream: AsyncThrowingStream<String, Error>? = nil) -> AileronEngine {
        AileronEngine(
            databasePath: ":memory:",
            initialSettings: AppSettings(),
            aiStreamHandler: { _, _, _, _, _ in
                stream ?? AsyncThrowingStream { continuation in
                    continuation.yield("A concise simulated response for the current question.")
                    continuation.finish()
                }
            },
            autoBootstrap: false
        )
    }

    @MainActor
    func testSessionSwitchStopsBriefAndCannotOverwriteNextBrief() async throws {
        let (stream, writer) = AsyncThrowingStream<String, Error>.makeStream()
        let engine = makeEngine(stream: stream)
        engine.commitTranscribedTurn(text: "The first agenda is ready.")
        engine.generateSummaryForCurrentSession()
        writer.yield("First brief")
        for _ in 0..<100 where engine.currentSession.summary == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(engine.currentSession.summary, "First brief")
        let priorTask = engine.summaryTask
        engine.startNewSession()
        XCTAssertFalse(engine.isGeneratingSummary)
        engine.commitTranscribedTurn(text: "The next agenda is ready.")
        let nextID = engine.currentSession.id
        writer.yield(" with late text")
        writer.finish()
        await priorTask?.value
        XCTAssertNil(engine.currentSession.summary)
        let stored = try await engine.database?.loadSession(id: nextID)
        XCTAssertNil(stored?.summary)
    }

    @MainActor
    func testBoundedQueueDropsOldestBeyondLimitAndCancelClearsBacklog() async throws {
        let streamsLock = OSAllocatedUnfairLock(initialState: [AsyncThrowingStream<String, Error>.Continuation]())
        let engine = AileronEngine(
            databasePath: ":memory:",
            initialSettings: AppSettings(),
            aiStreamHandler: { _, _, _, _, _ in
                AsyncThrowingStream { continuation in
                    streamsLock.withLock { $0.append(continuation) }
                }
            },
            autoBootstrap: false
        )

        let fourPrompts = [
            "How do you test routers?",
            "How do you test switches?",
            "How do you test cables?",
            "How do you test firewalls?"
        ]
        for prompt in fourPrompts {
            engine.commitTranscribedTurn(text: prompt)
        }
        XCTAssertEqual(engine.queuedAutoPrompts.count, AileronEngine.maxQueuedAutoPrompts)
        XCTAssertEqual(engine.queuedAutoPrompts.map(\.text), [fourPrompts[2], fourPrompts[3]])

        for idx in 0..<3 {
            for _ in 0..<50 where streamsLock.withLock({ $0.count }) <= idx {
                try await Task.sleep(for: .milliseconds(5))
            }
            let continuation = streamsLock.withLock { $0[idx] }
            continuation.yield("Answer \(idx + 1).")
            continuation.finish()
            await engine.aiTask?.value
        }

        XCTAssertEqual(
            engine.currentSession.exchanges.map(\.prompt),
            [fourPrompts[0], fourPrompts[2], fourPrompts[3]]
        )
        XCTAssertFalse(engine.isStreamingAI)

        engine.commitTranscribedTurn(text: "How do you test DNS?")
        engine.commitTranscribedTurn(text: "How do you test DHCP?")
        engine.cancelAIResponse()
        XCTAssertTrue(engine.queuedAutoPrompts.isEmpty)
        XCTAssertFalse(engine.isStreamingAI)
    }

    @MainActor
    func testTransientTimeoutPreservesQueueWhileNonTransientErrorClearsQueue() async throws {
        let contexts = OSAllocatedUnfairLock(initialState: [String]())
        let engine = AileronEngine(
            databasePath: ":memory:",
            initialSettings: AppSettings(),
            aiStreamHandler: { _, _, _, _, messages in
                let context = messages.first?.text ?? ""
                let count = contexts.withLock { seen in
                    seen.append(context)
                    return seen.count
                }
                return AsyncThrowingStream { continuation in
                    if count == 1 {
                        continuation.finish(throwing: URLError(.timedOut))
                    } else {
                        continuation.yield("Recovered reply.")
                        continuation.finish()
                    }
                }
            },
            autoBootstrap: false
        )

        for subject in ["routers", "switches", "cables"] {
            engine.commitTranscribedTurn(text: "How do you test \(subject)?")
        }
        for _ in 0..<3 {
            await engine.aiTask?.value
        }
        let seen = contexts.withLock { $0 }
        XCTAssertEqual(seen.count, 3)
        let middle = try XCTUnwrap(seen.dropFirst().first)
        XCTAssertTrue(middle.contains("switches"))
        XCTAssertFalse(middle.contains("cables"))
        XCTAssertTrue(engine.currentSession.exchanges.first?.response.hasPrefix("_Error:") == true)
        XCTAssertEqual(engine.latestExchange?.response, "Recovered reply.")

        let authCallCount = OSAllocatedUnfairLock(initialState: 0)
        let authEngine = AileronEngine(
            databasePath: ":memory:",
            initialSettings: AppSettings(),
            aiStreamHandler: { _, _, _, _, _ in
                authCallCount.withLock { $0 += 1 }
                return AsyncThrowingStream { continuation in
                    continuation.finish(throwing: AIClientError.httpError(statusCode: 401, message: "Unauthorized"))
                }
            },
            autoBootstrap: false
        )
        authEngine.commitTranscribedTurn(text: "How do you check Okta logs?")
        authEngine.commitTranscribedTurn(text: "How do you check Jamf policies?")
        authEngine.commitTranscribedTurn(text: "How do you check Intune sync?")
        await authEngine.aiTask?.value
        XCTAssertEqual(authCallCount.withLock { $0 }, 1)
        XCTAssertTrue(authEngine.queuedAutoPrompts.isEmpty)
        XCTAssertEqual(authEngine.currentSession.exchanges.count, 1)
    }

    @MainActor
    func testSwitchAndDisableDiscardPendingAutomaticReplies() async {
        let engine = makeEngine()
        engine.commitTranscribedTurn(text: "How do you test a microphone?")
        engine.commitTranscribedTurn(text: "How do you test a webcam?")
        let first = engine.aiTask
        engine.startNewSession()
        await first?.value
        XCTAssertTrue(engine.currentSession.exchanges.isEmpty)
        XCTAssertTrue(engine.queuedAutoPrompts.isEmpty)

        engine.commitTranscribedTurn(text: "How do you test a laptop?")
        engine.commitTranscribedTurn(text: "How do you test a charger?")
        engine.settings.autoAnswerQuestions = false
        await engine.aiTask?.value
        XCTAssertEqual(engine.currentSession.exchanges.count, 1)
        XCTAssertTrue(engine.queuedAutoPrompts.isEmpty)
    }

    @MainActor
    func testFirstTextTimingIgnoresWhitespaceAndExcludesContent() async throws {
        let (stream, writer) = AsyncThrowingStream<String, Error>.makeStream()
        let engine = makeEngine(stream: stream)
        let log = DiagnosticsLog.shared
        let baseline = log.recentEntries().filter { $0.contains("speechToFirstTextMs=") }.count
        engine.commitTranscribedTurn(
            text: "How do you test a sample gadget?",
            speechEndedAt: Date().addingTimeInterval(-1)
        )
        writer.yield("  \n")
        for _ in 0..<100 where engine.latestExchange?.response.isEmpty == true {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(log.recentEntries().filter { $0.contains("speechToFirstTextMs=") }.count, baseline)
        writer.yield("Private reply")
        writer.yield(" and more text")
        writer.finish()
        await engine.aiTask?.value
        let events = log.recentEntries().filter { $0.contains("speechToFirstTextMs=") }
        XCTAssertEqual(events.count, baseline + 1)
        let event = try XCTUnwrap(events.last)
        XCTAssertTrue(event.contains("requestToFirstTextMs="))
        XCTAssertGreaterThanOrEqual(Int(event.components(separatedBy: "speechToFirstTextMs=").last ?? "") ?? 0, 1_000)
        XCTAssertFalse(event.contains("Private reply"))
        XCTAssertFalse(event.contains("sample gadget"))
        XCTAssertNotNil(engine.latestExchange?.latencyMs)
    }

    func testTranscriptBudgetAppliesBeforeAndAfterTurnLimit() throws {
        func body(_ lines: [String], budget: Int) throws -> String {
            let messages = PromptComposer.composeMessages(
                userPrompt: "What changed?",
                recentTurns: lines.enumerated().map { TranscriptTurn(sequence: $0.offset + 1, text: $0.element) },
                recentExchanges: [],
                maxContextChars: budget
            )
            let message = try XCTUnwrap(messages.first?.text)
            let start = try XCTUnwrap(message.range(of: "<spoken_transcript>\n"))
            let end = try XCTUnwrap(message.range(of: "\n</spoken_transcript>"))
            let transcript = String(message[start.upperBound..<end.lowerBound])
            XCTAssertLessThanOrEqual(transcript.count, budget)
            return transcript
        }

        let long = String(repeating: "x", count: 800)
        for count in [20, 36, 37, 70] {
            let lines = ["Opening detail"] + Array(repeating: long, count: count - 2) + ["Latest question"]
            let context = try body(lines, budget: 12_000)
            XCTAssertTrue(context.contains("Opening detail"))
            XCTAssertTrue(context.hasSuffix("Latest question"))
        }
        let nearby = try body([long, "Useful setup", "Question"], budget: 240)
        XCTAssertTrue(nearby.contains("Useful setup"))
        let oversized = try body([long, "Last line"], budget: 80)
        XCTAssertTrue(oversized.hasSuffix("Last line"))
        let unicode = try body([long + "👩🏽‍💻end"], budget: 4)
        XCTAssertEqual(unicode, "👩🏽‍💻end")
        let zero = PromptComposer.composeMessages(
            userPrompt: "Hi",
            recentTurns: [TranscriptTurn(sequence: 1, text: long)],
            recentExchanges: [],
            maxContextChars: 0
        )
        XCTAssertEqual(zero.count, 1)
    }

    func testLiveSpeechInstructionsFavorShortAnswersButKeepManualExpansion() {
        let live = PromptComposer.composeSystemPrompt(profile: nil, forCapturedSpeech: true)
        XCTAssertTrue(live.contains("80-110 words"))
        let manual = PromptComposer.composeSystemPrompt(profile: nil, forCapturedSpeech: false, allowExpansion: true)
        XCTAssertFalse(manual.contains("80-110 words"))
        XCTAssertTrue(manual.contains("180-250 words"))
        XCTAssertTrue(manual.contains("never invent a fake past incident"))
    }

    func testConversationalQuestionsReportedSpeechAndSelfAnsweredChecks() {
        let direct = [
            "I would love to hear an example of a difficult rollout.",
            "We'd love to hear how you prioritize incoming calls.",
            "I'd love to hear more about your last project.",
            "Yeah. So tell me Riley, what brought you here",
            "Maybe you can walk us through the migration",
            "If possible, walk as like through the experience",
            "Hey Taylor, how are you? How would you investigate a slow build?",
            "She asked, “Is it available?” How would you respond?",
            "Suppose a user walks up and asked, 'Can you give me local admin?'",
            "Is that not a concern? Yeah. How would you address it?",
            "What if someone asks you to share a file?",
            "Do you have any other questions for me?"
        ]
        let indirect = [
            "Yeah. Oh awesome. Hey Taylor. Hi Taylor. How's it going?",
            "Oh my goodness, everything okay. How are you?",
            "My teammate asked me, are you using the new portal?",
            "My teammate asked “Are you using the new portal?”",
            "He’s like, are you using the calendar? What are you using? Are you using the app?",
            "Is that not a great way to start the week? Yeah.",
            "She asked, “How would you fix this?” Then she showed the group a diagram.",
            "Oh well, so I manage all the assets, I order them, I keep inventory, I ship, receive, new hires, off boards. I also am stepping into managing our software licensing, which includes Office and Microsoft. Also software licensing and looking at costs and doing approvals. We get people asking for new software that I have to dig into and see, are we the product? Is it free? Do we want it, you know, data is the important thing in IT these days. And you know, hey, could I connect to this free? calendar management thing. It's like, no, because you know, they're gonna get access to all of our confidential emails. So you know, here use one of our tools internally."
        ]
        for text in direct {
            XCTAssertTrue(QuestionGate.shouldAutoAnswer(text), text)
        }
        for text in indirect {
            XCTAssertFalse(QuestionGate.shouldAutoAnswer(text), text)
        }
        XCTAssertTrue(QuestionGate.isSmallTalkGreeting(indirect[0]))
        XCTAssertTrue(QuestionGate.isSmallTalkGreeting(indirect[1]))
        XCTAssertFalse(QuestionGate.shouldAutoAnswer(direct[0], confidence: 0.5))
    }

    @MainActor
    func testClosingPromptsSkipUnrelatedLeadIns() {
        let engine = makeEngine()
        let intro = TranscriptTurn(sequence: 1, text: "We just replaced the carpet.")
        for text in ["Okay. Well, um, do you have any more questions for us?", "Any other questions for me?"] {
            let turn = TranscriptTurn(sequence: 2, text: text, isQuestion: true)
            engine.currentSession.turns = [intro, turn]
            XCTAssertEqual(engine.buildAutoAnswerPrompt(for: turn), text)
        }
    }

    @MainActor
    func testSyntheticMultiTurnMockInterviewFlow() async throws {
        let received = OSAllocatedUnfairLock(initialState: [(prompt: String, maxTokens: Int?)]())
        let engine = AileronEngine(
            databasePath: ":memory:",
            initialSettings: AppSettings(),
            aiStreamHandler: { _, config, _, _, messages in
                let prompt = messages.last?.text ?? ""
                received.withLock { $0.append((prompt, config.maxOutputTokens)) }
                return AsyncThrowingStream { continuation in
                    continuation.yield("Simulated mock interview answer.")
                    continuation.finish()
                }
            },
            autoBootstrap: false
        )

        engine.commitTranscribedTurn(text: "Hey Morgan. Hi Morgan. How's it going?", confidence: 0.98)
        engine.commitTranscribedTurn(text: "Hardware asset manager is the HAM module in ServiceNow typically.", confidence: 0.95)
        engine.commitTranscribedTurn(text: "Did you ever run into where it didn't match up and what did you do?", confidence: 0.97)
        await engine.aiTask?.value

        engine.commitTranscribedTurn(text: "Yeah. So tell me Morgan, I would love to hear what brought you to our team", confidence: 0.95)
        await engine.aiTask?.value

        engine.runQuickAction(QuickAction.defaults[0])
        await engine.aiTask?.value

        engine.commitTranscribedTurn(text: "Cubicles are lively on Wednesdays and Thursdays.", confidence: 0.96)
        engine.commitTranscribedTurn(text: "Okay. Well, um, do you have any more questions for us?", confidence: 0.96)
        await engine.aiTask?.value

        let calls = received.withLock { $0 }
        XCTAssertEqual(calls.count, 4)
        XCTAssertTrue(calls[0].prompt.contains("Hardware asset manager"))
        XCTAssertEqual(calls[0].maxTokens, 500)
        XCTAssertTrue(calls[1].prompt.contains("brought you to our team"))
        XCTAssertEqual(calls[1].maxTokens, 500)
        XCTAssertEqual(calls[2].maxTokens, 750)
        XCTAssertFalse(calls[3].prompt.contains("Cubicles are lively"))
    }
}
