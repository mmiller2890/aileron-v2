import Foundation

extension AileronEngine {
    public func captureScreen(analyzeImmediately: Bool = false) {
        Task {
            do {
                let shot = try await ScreenCaptureService.captureActiveDisplay()
                permissions.screenRecording = .granted
                pendingScreenshot = shot
                DiagnosticsLog.shared.record(category: "screen", message: "Captured display \(shot.width)x\(shot.height)")
                if analyzeImmediately {
                    ask(
                        "Analyze what is on my screen right now and give me the clearest, highest-value answer or next step.",
                        usePendingScreenshot: true,
                        isCapturedSpeech: false
                    )
                } else {
                    bannerNotice = EngineNotice(level: .info, message: "Screen captured (\(shot.width)x\(shot.height)) — attached to your next question.")
                }
            } catch {
                permissions.screenRecording = .denied
                DiagnosticsLog.shared.record(category: "screen", message: "Screen capture failed: \(error.localizedDescription)")
                bannerNotice = EngineNotice(
                    level: .error,
                    message: error.localizedDescription,
                    permissionAction: .screenRecording
                )
            }
        }
    }

    public func clearPendingScreenshot() {
        pendingScreenshot = nil
    }

    public func answerLastUtterance() {
        guard let last = currentSession.turns.last else {
            bannerNotice = EngineNotice(level: .warning, message: "No captured speech yet to answer.")
            return
        }
        ask(last.text, usePendingScreenshot: true, isCapturedSpeech: true)
    }

    public func answerTurn(_ turn: TranscriptTurn) {
        ask(turn.text, usePendingScreenshot: true, isCapturedSpeech: true)
    }

    public func runQuickAction(_ action: QuickAction) {
        ask(action.instruction, usePendingScreenshot: true, isCapturedSpeech: false)
    }

    public func cancelAIResponse() {
        aiTask?.cancel()
        aiTask = nil
        queuedAutoPrompts.removeAll()
        isStreamingAI = false
        streamingExchangeId = nil
    }

    public func ask(
        _ prompt: String,
        usePendingScreenshot: Bool = true,
        isCapturedSpeech: Bool = false,
        triggeredAutomatically: Bool = false
    ) {
        let request = AnswerPrompt(text: prompt, turnCount: currentSession.turns.count, speechEndedAt: nil)
        startAnswer(
            request,
            usePendingScreenshot: usePendingScreenshot,
            isCapturedSpeech: isCapturedSpeech,
            triggeredAutomatically: triggeredAutomatically
        )
    }

    internal func answerNextQuestionIfReady() {
        guard !isStreamingAI, !queuedAutoPrompts.isEmpty else { return }
        guard settings.autoAnswerQuestions else {
            queuedAutoPrompts.removeAll()
            return
        }
        startAnswer(
            queuedAutoPrompts.removeFirst(),
            usePendingScreenshot: false,
            isCapturedSpeech: true,
            triggeredAutomatically: true
        )
    }

    private static func isNonTransientProviderError(_ error: Error) -> Bool {
        if let clientError = error as? AIClientError {
            return clientError.isNonTransient
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .secureConnectionFailed, .dnsLookupFailed:
                return true
            default:
                return false
            }
        }
        return false
    }

    private func startAnswer(
        _ prompt: AnswerPrompt,
        usePendingScreenshot: Bool,
        isCapturedSpeech: Bool,
        triggeredAutomatically: Bool
    ) {
        let trimmed = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if !triggeredAutomatically {
            queuedAutoPrompts.removeAll()
        }
        aiTask?.cancel()
        bannerNotice = nil

        let provider = settings.activeProvider
        let config = settings.config(for: provider)
        let apiKey = resolvedAPIKey(for: provider)
        let screenshot = usePendingScreenshot ? pendingScreenshot : nil
        if usePendingScreenshot {
            pendingScreenshot = nil
        }

        let allowExpansion = !isCapturedSpeech && PromptComposer.isElaborationRequest(trimmed)
        var requestConfig = config
        if !requestConfig.enableThinking {
            requestConfig.maxOutputTokens = allowExpansion ? 750 : 500
        }
        let systemPrompt = PromptComposer.composeSystemPrompt(
            profile: activeProfile,
            forCapturedSpeech: isCapturedSpeech,
            allowExpansion: allowExpansion
        )
        let contextTurns = prompt.turnCount == currentSession.turns.count
            ? currentSession.turns
            : Array(currentSession.turns.prefix(prompt.turnCount))
        let messages = PromptComposer.composeMessages(
            userPrompt: trimmed,
            screenshotJPEG: screenshot?.jpegData,
            forCapturedSpeech: isCapturedSpeech,
            recentTurns: contextTurns,
            recentExchanges: currentSession.exchanges,
            speakerAliases: currentSession.speakerAliases
        )

        let now = Date()
        if currentSession.turns.isEmpty && currentSession.exchanges.isEmpty {
            currentSession.createdAt = now
        }
        let exchange = AIExchange(
            prompt: trimmed,
            response: "",
            providerName: provider.effectiveDisplayName(model: config.model),
            modelName: config.model,
            hasScreenshot: screenshot != nil,
            triggeredAutomatically: triggeredAutomatically,
            timestamp: now
        )
        currentSession.exchanges.append(exchange)
        currentSession.updatedAt = now
        if currentSession.exchanges.count == 1 && currentSession.turns.isEmpty && currentSession.title.hasPrefix("Session ") {
            currentSession.title = Self.deriveTitle(from: trimmed)
        }

        let exchangeId = exchange.id
        isStreamingAI = true
        streamingExchangeId = exchangeId
        let startedAt = Date()
        let streamer = aiStreamHandler
        let hint = provider == .ollama && config.enableThinking
            ? "Try turning Thinking off in Models for faster, reliable live replies."
            : "Try asking again or switching models in Models."
        let emptyMessage = "\(config.model) returned an empty response. \(hint)"

        aiTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.streamingExchangeId == exchangeId else { return }
            let stream = streamer(provider, requestConfig, apiKey, systemPrompt, messages)
            await self.consumeAnswer(
                stream,
                exchangeId: exchangeId,
                startedAt: startedAt,
                speechEndedAt: prompt.speechEndedAt,
                emptyMessage: emptyMessage
            )
        }
    }

    private func consumeAnswer(
        _ stream: AsyncThrowingStream<String, Error>,
        exchangeId: UUID,
        startedAt: Date,
        speechEndedAt: Date?,
        emptyMessage: String
    ) async {
        var waitingForText = true
        var clearQueueOnFailure = false
        do {
            for try await chunk in stream {
                guard !Task.isCancelled, streamingExchangeId == exchangeId else { return }
                if let idx = currentSession.exchanges.firstIndex(where: { $0.id == exchangeId }) {
                    currentSession.exchanges[idx].response += chunk
                }
                if waitingForText && chunk.contains(where: { !$0.isWhitespace }) {
                    waitingForText = false
                    let firstTextAt = Date()
                    let requestMs = Int(firstTextAt.timeIntervalSince(startedAt) * 1000)
                    let speechMs = speechEndedAt.map { ", speechToFirstTextMs=\(Int(firstTextAt.timeIntervalSince($0) * 1000))" } ?? ""
                    DiagnosticsLog.shared.record(category: "ai", message: "requestToFirstTextMs=\(requestMs)\(speechMs)")
                }
            }
            guard !Task.isCancelled, streamingExchangeId == exchangeId else { return }
            if let idx = currentSession.exchanges.firstIndex(where: { $0.id == exchangeId }) {
                if waitingForText {
                    currentSession.exchanges[idx].response = "_Error: \(emptyMessage)_"
                    bannerNotice = EngineNotice(level: .warning, message: emptyMessage)
                }
                currentSession.exchanges[idx].latencyMs = Int(Date().timeIntervalSince(startedAt) * 1000)
                currentSession.updatedAt = Date()
                persistExchangeIncrementally(currentSession.exchanges[idx])
            }
        } catch {
            guard !Task.isCancelled, streamingExchangeId == exchangeId else { return }
            clearQueueOnFailure = Self.isNonTransientProviderError(error)
            if let idx = currentSession.exchanges.firstIndex(where: { $0.id == exchangeId }) {
                if waitingForText {
                    currentSession.exchanges[idx].response = "_Error: \(error.localizedDescription)_"
                }
                currentSession.updatedAt = Date()
                persistExchangeIncrementally(currentSession.exchanges[idx])
            }
            let logDetail = (error as? AIClientError)?.safeLogSummary ?? "stream_error"
            DiagnosticsLog.shared.record(category: "ai", message: "AI stream failed: \(logDetail)")
            bannerNotice = EngineNotice(level: .error, message: error.localizedDescription)
        }

        isStreamingAI = false
        streamingExchangeId = nil
        if clearQueueOnFailure {
            queuedAutoPrompts.removeAll()
        } else {
            answerNextQuestionIfReady()
        }
    }

    public func generateSummaryForCurrentSession() {
        guard !isGeneratingSummary else { return }
        guard !currentSession.turns.isEmpty || !currentSession.exchanges.isEmpty else {
            bannerNotice = EngineNotice(level: .warning, message: "Capture speech or ask a question before summarizing.")
            return
        }
        let sessionID = currentSession.id
        let provider = settings.activeProvider
        let config = settings.config(for: provider)
        let apiKey = resolvedAPIKey(for: provider)
        let (system, user) = PromptComposer.composeSummaryPrompt(session: currentSession)
        let streamer = aiStreamHandler

        summaryTask = Task {
            defer {
                if !Task.isCancelled {
                    summaryTask = nil
                }
            }
            guard !Task.isCancelled, currentSession.id == sessionID else { return }
            var accumulated = ""
            do {
                let stream = streamer(provider, config, apiKey, system, [AIChatMessage(role: .user, text: user)])
                for try await chunk in stream {
                    guard !Task.isCancelled, currentSession.id == sessionID else { return }
                    accumulated += chunk
                    currentSession.summary = accumulated
                }
                guard !Task.isCancelled, currentSession.id == sessionID else { return }
                currentSession.updatedAt = Date()
                persistSessionMetadataIncrementally()
            } catch {
                guard !Task.isCancelled, currentSession.id == sessionID else { return }
                bannerNotice = EngineNotice(level: .error, message: "Summary failed: \(error.localizedDescription)")
            }
        }
    }
}
