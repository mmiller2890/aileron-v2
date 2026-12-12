import Foundation

extension AileronEngine {
    public func preloadSpeechModels() {
        Task {
            await ensureSpeechModelsLoaded(includeOptional: true)
        }
    }

    public func ensureSpeechModelsLoaded(includeOptional: Bool) async -> Bool {
        if await !speechEngine.isAsrReady {
            speechStatus.asrPhase = .listing
            speechStatus.asrProgress = 0
            speechStatus.asrDetail = "Initializing Parakeet TDT v3"
            speechStatus.lastError = nil

            do {
                try await speechEngine.initializeAsr { [weak self] phase, progress, detail in
                    Task { @MainActor [weak self] in
                        self?.speechStatus.asrPhase = phase
                        self?.speechStatus.asrProgress = progress
                        self?.speechStatus.asrDetail = detail
                    }
                }
                speechStatus.asrPhase = .ready
                speechStatus.asrProgress = 1.0
                speechStatus.asrDetail = "Parakeet TDT v3 Ready"
            } catch {
                speechStatus.asrPhase = .failed
                speechStatus.lastError = error.localizedDescription
                bannerNotice = EngineNotice(level: .error, message: "Speech model load failed: \(error.localizedDescription)")
                return false
            }
        }

        if await !speechEngine.isVadReady {
            do {
                try await speechEngine.initializeVad(threshold: max(0.25, 1.0 - settings.vad.sensitivity + 0.1))
                speechStatus.vadReady = true
            } catch {
                speechStatus.vadReady = false
            }
        }

        if includeOptional {
            let liveTextAlreadyReady = await speechEngine.isLiveTextReady
            if settings.enableLiveText && !liveTextAlreadyReady {
                do {
                    try await speechEngine.initializeLiveText(latency: settings.streamingLatency) { [weak self] _, _, detail in
                        Task { @MainActor [weak self] in
                            self?.speechStatus.asrDetail = detail
                        }
                    }
                    speechStatus.liveTextReady = true
                    speechStatus.asrDetail = "All Speech Models Ready"
                } catch {
                    speechStatus.liveTextReady = false
                }
            }

            let speakersAlreadyReady = await speechEngine.isLiveSpeakersReady
            if settings.enableSpeakerLabels && !speakersAlreadyReady {
                do {
                    try await speechEngine.initializeLiveSpeakers { [weak self] _, _, detail in
                        Task { @MainActor [weak self] in
                            self?.speechStatus.asrDetail = detail
                        }
                    }
                    speechStatus.speakerLabelsReady = true
                    speechStatus.asrDetail = "All Speech Models Ready"
                } catch {
                    speechStatus.speakerLabelsReady = false
                }
            }
        }

        return true
    }

    public func toggleListening() {
        if telemetry.isCapturing {
            stopListening()
        } else {
            startListening()
        }
    }

    public func startListening() {
        guard !telemetry.isCapturing else { return }
        bannerNotice = staleSessionNoticeIfNeeded()
        telemetry.isCapturing = true
        telemetry.lastAudibleAt = Date()

        captureTask = Task { [weak self] in
            guard let self else { return }
            let ready = await self.ensureSpeechModelsLoaded(includeOptional: true)
            guard ready, !Task.isCancelled else {
                await MainActor.run {
                    self.telemetry.isCapturing = false
                }
                return
            }

            if self.settings.activeProvider == .ollama {
                let ollamaCfg = self.settings.config(for: .ollama)
                Task.detached {
                    await AIClient.warmupOllamaModel(baseURL: ollamaCfg.baseURL, model: ollamaCfg.model)
                }
            }

            await self.runCaptureLoop()
        }
    }

    public func stopListening(reason: EngineNotice? = nil) {
        captureTask?.cancel()
        captureTask = nil
        transcriptionContinuation?.finish()
        transcriptionContinuation = nil
        activeTap?.stop()
        activeTap = nil
        if isContextMicActive {
            contextMicCapture.cancel()
            isContextMicActive = false
        }
        openHardSplitTurnId = nil
        telemetry.isCapturing = false
        telemetry.isSpeechActive = false
        telemetry.rmsLevel = 0
        telemetry.peakLevel = 0
        livePartialText = ""
        livePartialSpeaker = nil
        liveTextBusy = false
        liveSpeakerBusy = false
        flushFTSAndCheckpoint()
        if let reason {
            bannerNotice = reason
        }
    }

    private func runCaptureLoop() async {
        let preferredUID = settings.outputDeviceId == "default" ? nil : settings.outputDeviceId
        let tap: SystemAudioTap
        do {
            tap = try SystemAudioTap(preferredOutputUID: preferredUID)
            permissions.systemAudio = .granted
            DiagnosticsLog.shared.record(category: "audio", message: "Started system audio tap on \(tap.boundDeviceName) at \(Int(tap.currentSampleRate)) Hz")
        } catch {
            permissions.systemAudio = .denied
            DiagnosticsLog.shared.record(category: "audio", message: "System audio tap failed: \(error.localizedDescription)")
            stopListening(reason: EngineNotice(
                level: .error,
                message: error.localizedDescription,
                permissionAction: .systemAudio
            ))
            return
        }

        activeTap = tap
        telemetry.activeDeviceName = tap.boundDeviceName
        telemetry.sampleRate = tap.currentSampleRate
        telemetry.droppedSamples = 0
        telemetry.lastAudibleAt = Date()
        openHardSplitTurnId = nil

        await speechEngine.resetVad()
        await speechEngine.resetLiveText()
        await speechEngine.resetLiveSpeakers()

        var micVadReady = false
        var micContextFailedNoticeShown = false
        let micContextPreprocessor = AudioPreprocessor(noiseGateThreshold: settings.vad.noiseGateThreshold)
        var initialMicVad = settings.vad
        initialMicVad.silenceEndMs = max(settings.vad.silenceEndMs, 1_800)
        let micContextSegmenter = SpeechSegmenter(settings: initialMicVad)
        var micRawScratch: [Float] = []
        var micVadBuffer: [Float] = []
        var micVadCursor = 0
        var micTurnOverlapFrames = 0
        var micTurnTotalVoiceFrames = 0
        var micTurnPeakRms: Float = 0
        var lastRemoteSpeechAt: Date?
        var lastVoiceAt: Date?

        let (turnStream, turnContinuation) = AsyncStream.makeStream(of: CompletedTurnJob.self)
        transcriptionContinuation = turnContinuation
        transcriptionTask?.cancel()
        transcriptionTask = Task { [weak self] in
            for await job in turnStream {
                guard let self else { break }
                await self.processCompletedTurnJob(job)
            }
        }

        let preprocessor = AudioPreprocessor(noiseGateThreshold: settings.vad.noiseGateThreshold)
        let segmenter = SpeechSegmenter(settings: settings.vad)
        var rawScratch: [Float] = []
        var vadBuffer: [Float] = []
        var vadCursor = 0
        var liveTextBatch: [Float] = []
        var liveSpeakerBatch: [Float] = []
        var lastDeviceCheck = Date()
        var currentTap = tap

        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(25))
            if Task.isCancelled { break }

            segmenter.settings = settings.vad
            preprocessor.noiseGateThreshold = settings.vad.noiseGateThreshold
            var liveMicVad = settings.vad
            liveMicVad.silenceEndMs = max(settings.vad.silenceEndMs, 1_800)
            micContextSegmenter.settings = liveMicVad
            micContextPreprocessor.noiseGateThreshold = settings.vad.noiseGateThreshold

            let wantContextMic = settings.includeMicInContext && !isRecordingMic
            if wantContextMic && !isContextMicActive && !micContextFailedNoticeShown {
                if !micVadReady {
                    micVadReady = (try? await speechEngine.initializeMicVad()) != nil
                    await speechEngine.resetMicVad()
                }
                let preferredMic = settings.inputDeviceId == "default" ? nil : settings.inputDeviceId
                do {
                    try await contextMicCapture.start(preferredInputUID: preferredMic)
                    permissions.microphone = .granted
                    isContextMicActive = true
                    micContextPreprocessor.reset()
                    micContextSegmenter.reset()
                    micVadBuffer.removeAll(keepingCapacity: true)
                    micVadCursor = 0
                    micTurnOverlapFrames = 0
                    micTurnTotalVoiceFrames = 0
                    micTurnPeakRms = 0
                    DiagnosticsLog.shared.record(category: "mic", message: "Started background mic context capture at \(Int(contextMicCapture.sampleRate)) Hz")
                } catch {
                    micContextFailedNoticeShown = true
                    let isDenied = (error as? MicCaptureError).map {
                        if case .permissionDenied = $0 { return true }
                        return false
                    } ?? false
                    if isDenied {
                        permissions.microphone = .denied
                    }
                    DiagnosticsLog.shared.record(category: "mic", message: "Mic context capture skipped: \(error.localizedDescription)")
                    bannerNotice = EngineNotice(
                        level: .warning,
                        message: "Mic context skipped — grant Microphone permission to include your answers.",
                        permissionAction: isDenied ? .microphone : nil
                    )
                }
            } else if !wantContextMic && isContextMicActive {
                contextMicCapture.cancel()
                isContextMicActive = false
                micContextSegmenter.reset()
                micVadBuffer.removeAll(keepingCapacity: true)
                micVadCursor = 0
                micTurnOverlapFrames = 0
                micTurnTotalVoiceFrames = 0
                micTurnPeakRms = 0
            }
            if !settings.includeMicInContext {
                micContextFailedNoticeShown = false
            }

            if settings.outputDeviceId == "default",
               Date().timeIntervalSince(lastDeviceCheck) >= 1.2 {
                lastDeviceCheck = Date()
                if let liveDefault = AudioDeviceManager.defaultOutputUID(),
                   liveDefault != currentTap.boundOutputUID {
                    currentTap.stop()
                    do {
                        let rebound = try SystemAudioTap(preferredOutputUID: nil)
                        currentTap = rebound
                        activeTap = rebound
                        preprocessor.reset()
                        telemetry.activeDeviceName = rebound.boundDeviceName
                        telemetry.sampleRate = rebound.currentSampleRate
                        bannerNotice = EngineNotice(level: .info, message: "Switched capture to \(rebound.boundDeviceName)")
                    } catch {
                        stopListening(reason: EngineNotice(level: .error, message: error.localizedDescription))
                        return
                    }
                }
            }

            let dropped = currentTap.drain(into: &rawScratch)
            if dropped > 0 {
                telemetry.droppedSamples &+= dropped
            }

            let rate = currentTap.currentSampleRate
            telemetry.sampleRate = rate

            if !rawScratch.isEmpty {
                let raw16k = preprocessor.resampleTo16k(rawScratch, inputSampleRate: rate)
                let levels = AudioPreprocessor.measureLevels(raw16k)
                telemetry.rmsLevel = levels.rms
                telemetry.peakLevel = levels.peak
                if levels.rms > 0.002 {
                    telemetry.lastAudibleAt = Date()
                }

                vadBuffer.append(contentsOf: raw16k)
                while vadBuffer.count - vadCursor >= SpeechSegmenter.frameSamples {
                    let end = vadCursor + SpeechSegmenter.frameSamples
                    let frame = Array(vadBuffer[vadCursor..<end])
                    vadCursor = end

                    let prob = await speechEngine.vadProbability(samples512: frame)
                    let events = segmenter.process(samples16k: frame, neuralProbability: prob)
                    if segmenter.lastFrameWasVoice {
                        lastVoiceAt = Date()
                    }
                    telemetry.isSpeechActive = segmenter.isInSpeech
                    if segmenter.isInSpeech || levels.rms > 0.008 {
                        lastRemoteSpeechAt = Date()
                    }

                    for event in events {
                        handleSegmentEvent(
                            event,
                            speechEndedAt: lastVoiceAt,
                            liveTextBatch: &liveTextBatch,
                            liveSpeakerBatch: &liveSpeakerBatch
                        )
                    }
                }
                if vadCursor >= 8_192 || (vadCursor > 0 && vadCursor == vadBuffer.count) {
                    vadBuffer.removeFirst(vadCursor)
                    vadCursor = 0
                }
            } else {
                telemetry.rmsLevel *= 0.8
                telemetry.peakLevel *= 0.8
            }

            if isContextMicActive {
                let remoteRecentlyActive = segmenter.isInSpeech
                    || telemetry.rmsLevel > 0.008
                    || (lastRemoteSpeechAt.map { Date().timeIntervalSince($0) < 0.35 } ?? false)
                if remoteRecentlyActive && !micContextSegmenter.isInSpeech {
                    micContextSegmenter.clearPreBuffer()
                }
                _ = contextMicCapture.drainRaw(into: &micRawScratch)
                if !micRawScratch.isEmpty {
                    let mic16k = micContextPreprocessor.resampleTo16k(micRawScratch, inputSampleRate: contextMicCapture.sampleRate)
                    let micLevels = AudioPreprocessor.measureLevels(mic16k)
                    if micLevels.rms > 0.003 {
                        telemetry.lastAudibleAt = Date()
                    }
                    micVadBuffer.append(contentsOf: mic16k)
                    while micVadBuffer.count - micVadCursor >= SpeechSegmenter.frameSamples {
                        let end = micVadCursor + SpeechSegmenter.frameSamples
                        let frame = Array(micVadBuffer[micVadCursor..<end])
                        micVadCursor = end

                        let frameRms = AudioPreprocessor.measureLevels(frame).rms
                        let suppressForRemote = remoteRecentlyActive && (!micContextSegmenter.isInSpeech || frameRms < telemetry.rmsLevel * 1.6)
                        if suppressForRemote && !micContextSegmenter.isInSpeech {
                            micContextSegmenter.clearPreBuffer()
                        }
                        let prob: Float? = suppressForRemote ? 0.0 : await speechEngine.micVadProbability(samples512: frame)
                        let micEvents = micContextSegmenter.process(samples16k: frame, neuralProbability: prob)

                        if micContextSegmenter.isInSpeech {
                            micTurnPeakRms = max(micTurnPeakRms, frameRms)
                            if micContextSegmenter.lastFrameWasVoice {
                                micTurnTotalVoiceFrames += 1
                                if segmenter.isInSpeech {
                                    micTurnOverlapFrames += 1
                                }
                            }
                        }

                        for event in micEvents {
                            switch event {
                            case .speechStarted:
                                micTurnOverlapFrames = 0
                                micTurnTotalVoiceFrames = 0
                                micTurnPeakRms = frameRms
                            case .turnDiscarded:
                                micTurnOverlapFrames = 0
                                micTurnTotalVoiceFrames = 0
                                micTurnPeakRms = 0
                            case .turnCompleted(_, let samples, let duration, let isHardSplit):
                                let overlapRatio = micTurnTotalVoiceFrames > 0
                                    ? Double(micTurnOverlapFrames) / Double(micTurnTotalVoiceFrames)
                                    : 0.0
                                let likelySpeakerBleed = overlapRatio > 0.6 && micTurnPeakRms < 0.06
                                micTurnOverlapFrames = 0
                                micTurnTotalVoiceFrames = 0
                                micTurnPeakRms = 0
                                if !likelySpeakerBleed {
                                    pendingTranscriptionCount += 1
                                    isTranscribing = true
                                    transcriptionContinuation?.yield(CompletedTurnJob(
                                        sessionID: currentSession.id,
                                        samples16k: samples,
                                        duration: duration,
                                        trailingSpeakerSamples: [],
                                        source: .microphone,
                                        isHardSplit: isHardSplit
                                    ))
                                }
                            case .speechAudio:
                                break
                            }
                        }
                    }
                    if micVadCursor >= 8_192 || (micVadCursor > 0 && micVadCursor == micVadBuffer.count) {
                        micVadBuffer.removeFirst(micVadCursor)
                        micVadCursor = 0
                    }
                }
            }

            if settings.idleAutoStopMinutes > 0,
               let lastAudible = telemetry.lastAudibleAt,
               Date().timeIntervalSince(lastAudible) >= Double(settings.idleAutoStopMinutes * 60) {
                let flushed = segmenter.flush()
                for event in flushed {
                    handleSegmentEvent(event, speechEndedAt: lastVoiceAt, liveTextBatch: &liveTextBatch, liveSpeakerBatch: &liveSpeakerBatch)
                }
                stopListening(reason: EngineNotice(
                    level: .warning,
                    message: "Listening stopped after \(settings.idleAutoStopMinutes) minutes of silence."
                ))
                return
            }
        }

        let tailEvents = segmenter.flush()
        for event in tailEvents {
            handleSegmentEvent(event, speechEndedAt: lastVoiceAt, liveTextBatch: &liveTextBatch, liveSpeakerBatch: &liveSpeakerBatch)
        }
        if isContextMicActive {
            for event in micContextSegmenter.flush() {
                if case .turnCompleted(_, let samples, let duration, let isHardSplit) = event {
                    pendingTranscriptionCount += 1
                    isTranscribing = true
                    transcriptionContinuation?.yield(CompletedTurnJob(
                        sessionID: currentSession.id,
                        samples16k: samples,
                        duration: duration,
                        trailingSpeakerSamples: [],
                        source: .microphone,
                        isHardSplit: isHardSplit
                    ))
                }
            }
            contextMicCapture.cancel()
            isContextMicActive = false
        }
        transcriptionContinuation?.finish()
        transcriptionContinuation = nil
        currentTap.stop()
        activeTap = nil
    }

    private func handleSegmentEvent(
        _ event: SpeechSegmentEvent,
        speechEndedAt: Date?,
        liveTextBatch: inout [Float],
        liveSpeakerBatch: inout [Float]
    ) {
        switch event {
        case .speechStarted:
            liveTextBatch.removeAll(keepingCapacity: true)
            liveSpeakerBatch.removeAll(keepingCapacity: true)
            livePartialText = ""
            livePartialSpeaker = nil
            let engine = speechEngine
            Task {
                await engine.resetLiveText()
            }

        case .speechAudio(_, let samples):
            if settings.enableLiveText && speechStatus.liveTextReady {
                liveTextBatch.append(contentsOf: samples)
                if liveTextBatch.count >= settings.streamingLatency.batchSamples16k && !liveTextBusy {
                    let batch = liveTextBatch
                    liveTextBatch.removeAll(keepingCapacity: true)
                    liveTextBusy = true
                    let engine = speechEngine
                    Task { [weak self] in
                        let partial = try? await engine.feedLiveText(samples16k: batch)
                        guard let self else { return }
                        self.liveTextBusy = false
                        if self.telemetry.isSpeechActive, let partial, !partial.isEmpty {
                            self.livePartialText = partial
                        }
                    }
                }
            }
            if settings.enableSpeakerLabels && speechStatus.speakerLabelsReady {
                liveSpeakerBatch.append(contentsOf: samples)
                if liveSpeakerBatch.count >= 5_120 && !liveSpeakerBusy {
                    let batch = liveSpeakerBatch
                    liveSpeakerBatch.removeAll(keepingCapacity: true)
                    liveSpeakerBusy = true
                    let engine = speechEngine
                    Task { [weak self] in
                        let speaker = try? await engine.feedLiveSpeakers(samples16k: batch)
                        guard let self else { return }
                        self.liveSpeakerBusy = false
                        if self.telemetry.isSpeechActive, let speaker {
                            self.livePartialSpeaker = self.currentSession.displaySpeaker(for: speaker) ?? speaker
                        }
                    }
                }
            }

        case .turnDiscarded:
            livePartialText = ""
            livePartialSpeaker = nil
            liveTextBatch.removeAll(keepingCapacity: true)
            liveSpeakerBatch.removeAll(keepingCapacity: true)
            let engine = speechEngine
            Task {
                _ = try? await engine.endLiveSpeakerTurn()
            }
            transcriptionContinuation?.yield(CompletedTurnJob(
                sessionID: currentSession.id,
                speechEndedAt: speechEndedAt,
                samples16k: [],
                duration: 0,
                trailingSpeakerSamples: [],
                source: .system,
                isHardSplit: false,
                finalizeOnly: true
            ))

        case .turnCompleted(_, let samples, let duration, let isHardSplit):
            let trailingSpeakers = liveSpeakerBatch
            livePartialText = ""
            livePartialSpeaker = nil
            liveTextBatch.removeAll(keepingCapacity: true)
            liveSpeakerBatch.removeAll(keepingCapacity: true)
            pendingTranscriptionCount += 1
            isTranscribing = true
            transcriptionContinuation?.yield(CompletedTurnJob(
                sessionID: currentSession.id,
                speechEndedAt: speechEndedAt,
                samples16k: samples,
                duration: duration,
                trailingSpeakerSamples: trailingSpeakers,
                source: .system,
                isHardSplit: isHardSplit
            ))
        }
    }

    private func processCompletedTurnJob(_ job: CompletedTurnJob) async {
        defer {
            if !job.finalizeOnly {
                pendingTranscriptionCount = max(0, pendingTranscriptionCount - 1)
                isTranscribing = pendingTranscriptionCount > 0
            }
        }
        guard job.sessionID == currentSession.id, !Task.isCancelled else { return }
        if job.finalizeOnly {
            finalizeOpenHardSplitTurn(speechEndedAt: job.speechEndedAt)
            return
        }

        var finalSpeaker: String?
        if job.source == .microphone {
            finalSpeaker = "You"
        } else if settings.enableSpeakerLabels && speechStatus.speakerLabelsReady {
            if !job.trailingSpeakerSamples.isEmpty {
                _ = try? await speechEngine.feedLiveSpeakers(samples16k: job.trailingSpeakerSamples)
            }
            finalSpeaker = try? await speechEngine.endLiveSpeakerTurn()
        } else {
            finalSpeaker = "Interviewer"
        }

        do {
            let prepared = AudioPreprocessor.prepareForTranscription(
                job.samples16k,
                noiseGateThreshold: settings.vad.noiseGateThreshold
            )
            let outcome = try await speechEngine.transcribe(samples16k: prepared)
            guard job.sessionID == currentSession.id, !Task.isCancelled else { return }
            telemetry.lastRtfx = outcome.rtfx
            telemetry.lastTranscribeMs = Int(outcome.processingSeconds * 1000)
            commitTranscribedTurn(
                text: outcome.text,
                confidence: outcome.confidence,
                duration: job.duration,
                speaker: finalSpeaker,
                source: job.source,
                isHardSplit: job.isHardSplit,
                speechEndedAt: job.speechEndedAt
            )
        } catch {
            guard job.sessionID == currentSession.id, !Task.isCancelled else { return }
            DiagnosticsLog.shared.record(category: "speech", message: "Transcription failed: \(error.localizedDescription)")
            bannerNotice = EngineNotice(level: .error, message: "Transcription failed: \(error.localizedDescription)")
        }
    }

    internal func finalizeOpenHardSplitTurn(speechEndedAt: Date? = nil) {
        guard let openId = openHardSplitTurnId,
              let idx = currentSession.turns.lastIndex(where: { $0.id == openId && $0.source == .system }) else {
            openHardSplitTurnId = nil
            return
        }
        openHardSplitTurnId = nil
        let completedTurn = currentSession.turns[idx]
        triggerAutoAnswerIfEligible(turn: completedTurn, speechEndedAt: speechEndedAt)
    }

    internal func commitTranscribedTurn(
        text rawText: String,
        confidence: Float = 1.0,
        duration: Double = 1.0,
        speaker: String? = nil,
        source: AudioSourceKind = .system,
        isHardSplit: Bool = false,
        speechEndedAt: Date? = nil
    ) {
        let trimmedRaw = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRaw.isEmpty else {
            if source == .system && !isHardSplit {
                finalizeOpenHardSplitTurn(speechEndedAt: speechEndedAt)
            }
            return
        }

        let now = Date()
        if currentSession.turns.isEmpty && currentSession.exchanges.isEmpty {
            currentSession.createdAt = now
            if currentSession.title.hasPrefix("Session ") {
                currentSession.title = Self.defaultSessionTitle()
            }
        }

        if source == .microphone {
            let recentRemoteTexts = currentSession.turns
                .filter { $0.source == .system && now.timeIntervalSince($0.timestamp) <= 20.0 }
                .suffix(2)
                .map(\.text)
            let cleanedMic = TranscriptEchoFilter.stripEcho(micText: trimmedRaw, recentRemoteTexts: recentRemoteTexts)
            guard !cleanedMic.isEmpty else { return }
            if settings.filterBackchannels && BackchannelFilter.isBackchannel(cleanedMic) {
                return
            }
            if let lastIdx = currentSession.turns.indices.last,
               currentSession.turns[lastIdx].source == .microphone,
               now.timeIntervalSince(currentSession.turns[lastIdx].timestamp) <= 15.0 {
                let existing = currentSession.turns[lastIdx]
                let mergedText = "\(existing.text) \(cleanedMic)"
                let totalDuration = existing.durationSeconds + duration
                let weightedConf = totalDuration > 0
                    ? Float((Double(existing.confidence) * existing.durationSeconds + Double(confidence) * duration) / totalDuration)
                    : min(existing.confidence, confidence)
                currentSession.turns[lastIdx].text = mergedText
                currentSession.turns[lastIdx].durationSeconds = totalDuration
                currentSession.turns[lastIdx].confidence = weightedConf
                currentSession.turns[lastIdx].timestamp = now
                currentSession.updatedAt = now
                persistTurnIncrementally(currentSession.turns[lastIdx])
                DiagnosticsLog.shared.record(
                    category: "mic",
                    message: "Mic context turn #\(existing.sequence) coalesced (\(Int(totalDuration * 1000)) ms)"
                )
                return
            }

            let turn = TranscriptTurn(
                sequence: currentSession.turns.count + 1,
                text: cleanedMic,
                speaker: speaker ?? "You",
                isQuestion: false,
                confidence: confidence,
                durationSeconds: duration,
                timestamp: now,
                source: .microphone
            )
            currentSession.turns.append(turn)
            currentSession.updatedAt = now
            persistTurnIncrementally(turn)
            DiagnosticsLog.shared.record(
                category: "mic",
                message: "Mic context turn #\(turn.sequence) committed (\(Int(duration * 1000)) ms)"
            )
            return
        }

        let text = trimmedRaw
        let resolvedSpeaker = speaker ?? (settings.enableSpeakerLabels ? nil : "Interviewer")

        if let openId = openHardSplitTurnId,
           let idx = currentSession.turns.lastIndex(where: { $0.id == openId && $0.source == .system }) {
            let existing = currentSession.turns[idx]
            let mergedText = "\(existing.text) \(text)"
            let totalDuration = existing.durationSeconds + duration
            let weightedConfidence: Float
            if totalDuration > 0 {
                weightedConfidence = Float(
                    (Double(existing.confidence) * existing.durationSeconds + Double(confidence) * duration) / totalDuration
                )
            } else {
                weightedConfidence = min(existing.confidence, confidence)
            }
            let mergedIsQuestion = QuestionGate.isLikelyQuestion(mergedText)

            currentSession.turns[idx].text = mergedText
            currentSession.turns[idx].durationSeconds = totalDuration
            currentSession.turns[idx].confidence = weightedConfidence
            currentSession.turns[idx].isQuestion = mergedIsQuestion
            if currentSession.turns[idx].speaker == nil {
                currentSession.turns[idx].speaker = resolvedSpeaker
            }
            currentSession.updatedAt = now

            let updatedTurn = currentSession.turns[idx]
            if currentSession.title.hasPrefix("Session ") && updatedTurn.text.count >= 28 && !QuestionGate.isSmallTalkGreeting(updatedTurn.text) {
                currentSession.title = Self.deriveTitle(from: updatedTurn.text)
            }
            persistTurnIncrementally(updatedTurn)
            DiagnosticsLog.shared.record(
                category: "speech",
                message: "Turn #\(updatedTurn.sequence) merged (\(Int(totalDuration * 1000)) ms, hardSplit=\(isHardSplit), question=\(mergedIsQuestion))"
            )

            openHardSplitTurnId = isHardSplit ? updatedTurn.id : nil
            if !isHardSplit {
                triggerAutoAnswerIfEligible(turn: updatedTurn, speechEndedAt: speechEndedAt)
            }
            return
        }

        if !isHardSplit && settings.filterBackchannels && BackchannelFilter.isBackchannel(text) {
            return
        }

        let isQuestion = QuestionGate.isLikelyQuestion(text)
        let turn = TranscriptTurn(
            sequence: currentSession.turns.count + 1,
            text: text,
            speaker: resolvedSpeaker,
            isQuestion: isQuestion,
            confidence: confidence,
            durationSeconds: duration,
            timestamp: now,
            source: .system
        )
        currentSession.turns.append(turn)
        currentSession.updatedAt = now
        if currentSession.title.hasPrefix("Session ") && text.count >= 28 && !QuestionGate.isSmallTalkGreeting(text) {
            currentSession.title = Self.deriveTitle(from: text)
        }
        persistTurnIncrementally(turn)
        DiagnosticsLog.shared.record(
            category: "speech",
            message: "Turn #\(turn.sequence) committed (\(Int(duration * 1000)) ms, hardSplit=\(isHardSplit), question=\(isQuestion))"
        )

        openHardSplitTurnId = isHardSplit ? turn.id : nil
        if !isHardSplit {
            triggerAutoAnswerIfEligible(turn: turn, speechEndedAt: speechEndedAt)
        }
    }

    internal func staleSessionNoticeIfNeeded(now: Date = Date(), staleMinutes: Double = 15) -> EngineNotice? {
        guard !currentSession.turns.isEmpty || !currentSession.exchanges.isEmpty else {
            return nil
        }
        let isTypedOnlyPractice = currentSession.turns.isEmpty && !currentSession.exchanges.isEmpty
        let isIdle = now.timeIntervalSince(currentSession.updatedAt) >= staleMinutes * 60
        guard isTypedOnlyPractice || isIdle else {
            return nil
        }
        return EngineNotice(
            level: .info,
            message: isTypedOnlyPractice
                ? "This session has earlier typed practice — start fresh before listening to a live call."
                : "Continuing an earlier session — start fresh to keep prior practice out of context.",
            suggestNewSession: true
        )
    }

    internal func buildAutoAnswerPrompt(for turn: TranscriptTurn) -> String {
        guard !QuestionGate.isClosingQuestion(turn.text) else { return turn.text }
        let words = QuestionGate.wordCount(turn.text)
        let lower = turn.text.lowercased()
        let startsWithContinuation = lower.hasPrefix("but ") || lower.hasPrefix("and ") || lower.hasPrefix("so ") || lower.hasPrefix("then ") || lower.hasPrefix("now ")
        let hasReference = lower.contains("that one") || lower.contains("this one") || lower.contains("on that") || lower.contains("about that") || lower.contains("that scenario") || lower.contains("for that")
        guard words <= 22 || (words <= 30 && (startsWithContinuation || hasReference)) else {
            return turn.text
        }
        guard let turnIdx = currentSession.turns.lastIndex(where: { $0.id == turn.id }), turnIdx > 0 else {
            return turn.text
        }

        let lastExchangeTs = currentSession.exchanges.last?.timestamp
        var leadIns: [String] = []
        var totalLeadChars = 0
        var anchorTs = turn.timestamp
        var cursor = turnIdx - 1

        while cursor >= 0 && leadIns.count < 2 {
            let candidate = currentSession.turns[cursor]
            guard candidate.source == .system, !candidate.isQuestion else { break }
            if let lastExTs = lastExchangeTs, candidate.timestamp < lastExTs { break }
            guard anchorTs.timeIntervalSince(candidate.timestamp) <= 25.0 else { break }
            guard totalLeadChars + candidate.text.count <= 450 else { break }
            leadIns.append(candidate.text)
            totalLeadChars += candidate.text.count
            anchorTs = candidate.timestamp
            cursor -= 1
        }

        guard !leadIns.isEmpty else { return turn.text }
        return (leadIns.reversed() + [turn.text]).joined(separator: " ")
    }

    private func triggerAutoAnswerIfEligible(turn: TranscriptTurn, speechEndedAt: Date?) {
        guard settings.autoAnswerQuestions,
              turn.source == .system,
              QuestionGate.shouldAutoAnswer(turn.text, confidence: turn.confidence) else {
            return
        }
        queuedAutoPrompts.append(AnswerPrompt(
            text: buildAutoAnswerPrompt(for: turn),
            turnCount: currentSession.turns.count,
            speechEndedAt: speechEndedAt
        ))
        if queuedAutoPrompts.count > Self.maxQueuedAutoPrompts {
            queuedAutoPrompts.removeFirst(queuedAutoPrompts.count - Self.maxQueuedAutoPrompts)
        }
        answerNextQuestionIfReady()
    }

    public func updateStreamingLatency(_ latency: StreamingLatencyPreset) {
        guard settings.streamingLatency != latency else { return }
        settings.streamingLatency = latency
        saveSettings()
        speechStatus.liveTextReady = false
        Task {
            await speechEngine.setStreamingLatency(latency)
        }
    }

    public func cancelMicDictation() {
        micStreamTask?.cancel()
        micStreamTask = nil
        micCapture.cancel()
        isRecordingMic = false
        liveMicText = ""
        micRmsLevel = 0
        accumulatedMicSamples16k.removeAll(keepingCapacity: false)
    }

    public func toggleMicDictation() {
        if isRecordingMic {
            isRecordingMic = false
            micStreamTask?.cancel()
            micStreamTask = nil

            let tail = micCapture.stopAndDrainRaw()
            if !tail.samples.isEmpty {
                let tail16k = micPreprocessor.resampleTo16k(tail.samples, inputSampleRate: tail.sampleRate)
                accumulatedMicSamples16k.append(contentsOf: tail16k)
            }
            let recordedSamples = accumulatedMicSamples16k
            accumulatedMicSamples16k.removeAll(keepingCapacity: false)
            let fallbackText = liveMicText.trimmingCharacters(in: .whitespacesAndNewlines)
            liveMicText = ""
            micRmsLevel = 0

            guard recordedSamples.count > 2_400 || !fallbackText.isEmpty else { return }
            Task {
                var finalSpoken = fallbackText
                var finalConfidence: Float = 1.0
                var finalDuration = Double(recordedSamples.count) / 16_000.0

                if recordedSamples.count > 2_400 {
                    let ready = await ensureSpeechModelsLoaded(includeOptional: false)
                    let prepared = AudioPreprocessor.prepareForTranscription(
                        recordedSamples,
                        noiseGateThreshold: settings.vad.noiseGateThreshold
                    )
                    if ready, let outcome = try? await speechEngine.transcribe(samples16k: prepared) {
                        let refined = outcome.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !refined.isEmpty {
                            finalSpoken = refined
                            finalConfidence = outcome.confidence
                            finalDuration = outcome.durationSeconds
                        }
                    }
                }

                guard !finalSpoken.isEmpty else { return }
                let turn = TranscriptTurn(
                    sequence: currentSession.turns.count + 1,
                    text: finalSpoken,
                    speaker: "You",
                    isQuestion: true,
                    confidence: finalConfidence,
                    durationSeconds: finalDuration,
                    source: .microphone
                )
                currentSession.turns.append(turn)
                currentSession.updatedAt = Date()
                persistTurnIncrementally(turn)
                ask(finalSpoken, usePendingScreenshot: true, isCapturedSpeech: false)
            }
        } else {
            bannerNotice = nil
            liveMicText = ""
            micRmsLevel = 0
            accumulatedMicSamples16k.removeAll(keepingCapacity: true)
            micPreprocessor.reset()

            micStreamTask = Task { [weak self] in
                guard let self else { return }
                let preferredMic = self.settings.inputDeviceId == "default" ? nil : self.settings.inputDeviceId
                do {
                    try await self.micCapture.start(preferredInputUID: preferredMic)
                    self.permissions.microphone = .granted
                    self.isRecordingMic = true
                    DiagnosticsLog.shared.record(category: "mic", message: "Started live streaming mic dictation at \(Int(self.micCapture.sampleRate)) Hz")
                } catch {
                    let isDenied = (error as? MicCaptureError).map {
                        if case .permissionDenied = $0 { return true }
                        return false
                    } ?? false
                    if isDenied {
                        self.permissions.microphone = .denied
                    }
                    DiagnosticsLog.shared.record(category: "mic", message: "Mic start failed: \(error.localizedDescription)")
                    self.bannerNotice = EngineNotice(
                        level: .error,
                        message: error.localizedDescription,
                        permissionAction: isDenied ? .microphone : nil
                    )
                    return
                }

                let latency = self.settings.streamingLatency
                if await !self.speechEngine.isMicLiveTextReady {
                    do {
                        try await self.speechEngine.initializeMicLiveText(latency: latency) { [weak self] phase, progress, detail in
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                if !self.speechStatus.isAsrReady {
                                    self.speechStatus.asrPhase = phase
                                    self.speechStatus.asrProgress = progress
                                }
                                self.speechStatus.asrDetail = detail
                            }
                        }
                        self.speechStatus.liveTextReady = true
                        self.speechStatus.asrDetail = "Streaming ASR Ready"
                    } catch {
                        self.bannerNotice = EngineNotice(level: .warning, message: "Live mic preview unavailable — final transcript will appear on stop.")
                    }
                }

                await self.speechEngine.resetMicLiveText()
                var rawScratch: [Float] = []
                var streamBatch: [Float] = []

                while !Task.isCancelled && self.isRecordingMic {
                    try? await Task.sleep(for: .milliseconds(40))
                    if Task.isCancelled || !self.isRecordingMic { break }

                    _ = self.micCapture.drainRaw(into: &rawScratch)
                    guard !rawScratch.isEmpty else {
                        self.micRmsLevel *= 0.75
                        continue
                    }

                    let resampled = self.micPreprocessor.resampleTo16k(rawScratch, inputSampleRate: self.micCapture.sampleRate)
                    let levels = AudioPreprocessor.measureLevels(resampled)
                    self.micRmsLevel = levels.rms
                    self.accumulatedMicSamples16k.append(contentsOf: resampled)
                    streamBatch.append(contentsOf: resampled)

                    let batchTarget = self.settings.streamingLatency.batchSamples16k
                    if streamBatch.count >= batchTarget {
                        let chunk = streamBatch
                        streamBatch.removeAll(keepingCapacity: true)
                        if let partial = try? await self.speechEngine.feedMicLiveText(samples16k: chunk) {
                            let cleaned = partial.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleaned.isEmpty {
                                self.liveMicText = cleaned
                            }
                        }
                    }
                }
            }
        }
    }
}
