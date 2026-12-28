import Foundation

enum APIError: LocalizedError {
    case invalidURL
    case http(Int, String)
    case decoding(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "本地接口地址无效。"
        case .http(_, let message): return message
        case .decoding(let msg): return "解析响应失败：\(msg)"
        case .network(let msg): return "无法连接本地服务：\(msg)"
        }
    }
}

final class APIClient {
    let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(baseURLString: String = BackendManager.defaultHost) {
        self.baseURL = URL(string: baseURLString) ?? URL(string: "http://127.0.0.1:8000")!
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
        self.decoder = JSONDecoder()
        self.encoder = JSONEncoder()
    }

    // MARK: - Core HTTP Helpers

    private func makeURL(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL
        }
        if !query.isEmpty {
            components.queryItems = query
        }
        guard let url = components.url else { throw APIError.invalidURL }
        return url
    }

    private func parseDetail(from data: Data, status: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let detail = json["detail"] as? String {
                return detail
            }
            if let list = json["detail"] as? [[String: Any]], let first = list.first,
               let msg = first["msg"] as? String {
                return msg
            }
        }
        if let raw = String(data: data, encoding: .utf8), !raw.isEmpty {
            return raw
        }
        return "请求失败（HTTP \(status)）"
    }

    private func perform<T: Decodable>(
        _ path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        headers: [String: String] = [:],
        bodyData: Data? = nil,
        contentType: String? = nil
    ) async throws -> T {
        let url = try makeURL(path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.httpBody = bodyData

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.network("无效的响应。")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, parseDetail(from: data, status: http.statusCode))
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func sendJSON<Body: Encodable, Result: Decodable>(
        _ path: String,
        method: String = "POST",
        query: [URLQueryItem] = [],
        headers: [String: String] = [:],
        body: Body
    ) async throws -> Result {
        let encoded = try encoder.encode(body)
        return try await perform(path, method: method, query: query, headers: headers, bodyData: encoded, contentType: "application/json")
    }

    private func multipartBody(fields: [(String, String)], fileField: String, filename: String, mimeType: String, fileData: Data) -> (Data, String) {
        let boundary = "Boundary-\(UUID().uuidString)"
        var data = Data()
        for (name, value) in fields {
            data.append("--\(boundary)\r\n".data(using: .utf8)!)
            data.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            data.append("\(value)\r\n".data(using: .utf8)!)
        }
        data.append("--\(boundary)\r\n".data(using: .utf8)!)
        data.append("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        data.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        data.append(fileData)
        data.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        return (data, "multipart/form-data; boundary=\(boundary)")
    }

    // MARK: - Health & Settings

    func fetchHealth() async throws -> HealthStatus {
        try await perform("api/health")
    }

    func fetchLLMSettings() async throws -> LLMSettings {
        try await perform("api/settings/llm")
    }

    func saveLLMSettings(_ payload: LLMSettingsPayload) async throws -> LLMSettings {
        try await sendJSON("api/settings/llm", method: "POST", body: payload)
    }

    func fetchStorageStats() async throws -> StorageStats {
        try await perform("api/settings/storage")
    }

    // MARK: - Voices

    func fetchVoices() async throws -> [Voice] {
        try await perform("api/voices")
    }

    func addVoice(name: String, transcript: String, wavData: Data, filename: String) async throws -> Voice {
        let (body, contentType) = multipartBody(
            fields: [("name", name), ("transcript", transcript)],
            fileField: "recording",
            filename: filename,
            mimeType: "audio/wav",
            fileData: wavData
        )
        return try await perform("api/voices", method: "POST", bodyData: body, contentType: contentType)
    }

    func importVoiceAdapter(name: String, referenceVoiceId: String?, zipData: Data, filename: String) async throws -> Voice {
        var fields: [(String, String)] = [("name", name)]
        if let ref = referenceVoiceId, !ref.isEmpty {
            fields.append(("reference_voice_id", ref))
        }
        let (body, contentType) = multipartBody(
            fields: fields,
            fileField: "artifact",
            filename: filename,
            mimeType: "application/zip",
            fileData: zipData
        )
        return try await perform("api/voice-adapters", method: "POST", bodyData: body, contentType: contentType)
    }

    func setVoiceTone(
        voiceId: String,
        tonePreset: String,
        toneInstruct: String? = nil,
        toneCfg: Double? = nil
    ) async throws -> Voice {
        struct Payload: Codable {
            let tone_preset: String
            let tone_instruct: String?
            let tone_cfg: Double?
        }
        return try await sendJSON(
            "api/voices/\(voiceId)/tone",
            method: "PATCH",
            body: Payload(tone_preset: tonePreset, tone_instruct: toneInstruct, tone_cfg: toneCfg)
        )
    }

    func previewTone(
        voiceId: String,
        text: String,
        tonePreset: String? = nil,
        toneInstruct: String? = nil,
        toneCfg: Double? = nil,
        useVoiceTone: Bool = true
    ) async throws -> Data {
        struct Payload: Codable {
            let voice_id: String
            let text: String
            let tone_preset: String?
            let tone_instruct: String?
            let tone_cfg: Double?
            let use_voice_tone: Bool
        }
        struct AudioEntry: Codable {
            let wav: String
            let duration: Double?
            let warning: String?
        }
        struct PreviewResponse: Codable {
            let audio: [String: AudioEntry]
        }
        let decoded: PreviewResponse = try await sendJSON(
            "api/tone/preview",
            method: "POST",
            body: Payload(
                voice_id: voiceId,
                text: text,
                tone_preset: tonePreset,
                tone_instruct: toneInstruct,
                tone_cfg: toneCfg,
                use_voice_tone: useVoiceTone
            )
        )
        guard let b64 = decoded.audio["styled"]?.wav ?? decoded.audio["default"]?.wav,
              let wavData = Data(base64Encoded: b64) else {
            throw APIError.decoding("试听音频解析失败")
        }
        return wavData
    }

    // MARK: - Characters & Memories & Growth

    func fetchCharacters() async throws -> [CharacterProfile] {
        try await perform("api/characters")
    }

    func createCharacter(_ payload: CharacterSavePayload) async throws -> CharacterProfile {
        try await sendJSON("api/characters", method: "POST", body: payload)
    }

    func updateCharacter(id: String, payload: CharacterSavePayload) async throws -> CharacterProfile {
        try await sendJSON("api/characters/\(id)", method: "PUT", body: payload)
    }

    func fetchMemories(characterId: String) async throws -> MemoriesResponse {
        try await perform("api/characters/\(characterId)/memories")
    }

    func addMemory(characterId: String, key: String, content: String) async throws -> MemoriesResponse {
        struct Payload: Codable { let key: String; let content: String }
        return try await sendJSON("api/characters/\(characterId)/memories", method: "POST", body: Payload(key: key, content: content))
    }

    func updateMemory(characterId: String, memoryId: String, key: String, content: String) async throws -> MemoriesResponse {
        struct Payload: Codable { let key: String; let content: String }
        return try await sendJSON("api/characters/\(characterId)/memories/\(memoryId)", method: "PUT", body: Payload(key: key, content: content))
    }

    func deleteMemory(characterId: String, memoryId: String) async throws -> MemoriesResponse {
        try await perform("api/characters/\(characterId)/memories/\(memoryId)", method: "DELETE")
    }

    func refreshMemories(characterId: String) async throws -> MemoriesResponse {
        try await perform("api/characters/\(characterId)/memories/refresh", method: "POST")
    }

    func fetchMemoryCandidates(characterId: String) async throws -> MemoryCandidatesResponse {
        try await perform("api/characters/\(characterId)/memory-candidates")
    }

    func reviewMemoryCandidate(characterId: String, candidateId: String, action: String, reviewToken: String? = nil, content: String? = nil) async throws -> MemoriesResponse {
        struct Payload: Codable {
            let action: String
            let review_token: String?
            let content: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(action, forKey: .action)
                if let review_token { try c.encode(review_token, forKey: .review_token) }
                if let content { try c.encode(content, forKey: .content) }
            }
            enum CodingKeys: String, CodingKey { case action, review_token, content }
        }
        return try await sendJSON(
            "api/characters/\(characterId)/memory-candidates/\(candidateId)",
            method: "POST",
            body: Payload(action: action, review_token: reviewToken, content: content)
        )
    }

    func fetchProfileCandidates(characterId: String) async throws -> ProfileCandidatesResponse {
        try await perform("api/characters/\(characterId)/profile-candidates")
    }

    func refreshProfileCandidates(characterId: String) async throws -> ProfileCandidatesResponse {
        try await perform("api/characters/\(characterId)/profile-candidates/refresh", method: "POST")
    }

    func reviewProfileCandidate(characterId: String, candidateId: String, action: String, reviewToken: String? = nil, baseRevisionId: String? = nil, newValue: String? = nil) async throws -> ProfileCandidatesResponse {
        struct Payload: Codable {
            let action: String
            let review_token: String?
            let base_revision_id: String?
            let new_value: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(action, forKey: .action)
                if let review_token { try c.encode(review_token, forKey: .review_token) }
                if let base_revision_id { try c.encode(base_revision_id, forKey: .base_revision_id) }
                if let new_value { try c.encode(new_value, forKey: .new_value) }
            }
            enum CodingKeys: String, CodingKey { case action, review_token, base_revision_id, new_value }
        }
        return try await sendJSON(
            "api/characters/\(characterId)/profile-candidates/\(candidateId)",
            method: "POST",
            body: Payload(action: action, review_token: reviewToken, base_revision_id: baseRevisionId, new_value: newValue)
        )
    }

    func fetchProfileRevisions(characterId: String, offset: Int = 0) async throws -> ProfileRevisionsResponse {
        try await perform("api/characters/\(characterId)/profile-revisions", query: [URLQueryItem(name: "offset", value: "\(offset)")])
    }

    func rollbackProfile(characterId: String, baseRevisionId: String, targetRevisionId: String) async throws -> CharacterProfile {
        struct Payload: Codable { let base_revision_id: String; let target_revision_id: String }
        return try await sendJSON(
            "api/characters/\(characterId)/profile-rollback",
            method: "POST",
            body: Payload(base_revision_id: baseRevisionId, target_revision_id: targetRevisionId)
        )
    }

    // MARK: - Conversations, Messages & Summary

    func fetchConversations() async throws -> [Conversation] {
        try await perform("api/conversations")
    }

    func createConversation(characterId: String? = nil, voiceId: String? = nil) async throws -> Conversation {
        struct Payload: Codable {
            let character_id: String?
            let voice_id: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                if let character_id { try c.encode(character_id, forKey: .character_id) }
                if let voice_id { try c.encode(voice_id, forKey: .voice_id) }
            }
            enum CodingKeys: String, CodingKey { case character_id, voice_id }
        }
        return try await sendJSON("api/conversations", method: "POST", body: Payload(character_id: characterId, voice_id: voiceId))
    }

    func fetchMessages(conversationId: String) async throws -> [ChatMessage] {
        try await perform("api/conversations/\(conversationId)/messages")
    }

    func sendMessage(conversationId: String, content: String, mode: String = "standard", idempotencyKey: String? = nil) async throws -> ChatMessage {
        struct Payload: Codable { let content: String; let mode: String }
        var headers: [String: String] = [:]
        if let idempotencyKey {
            headers["Idempotency-Key"] = idempotencyKey
        }
        return try await sendJSON(
            "api/conversations/\(conversationId)/messages",
            method: "POST",
            headers: headers,
            body: Payload(content: content, mode: mode)
        )
    }

    func fetchMessage(id: String) async throws -> ChatMessage {
        try await perform("api/messages/\(id)")
    }

    func retryMessage(id: String) async throws -> ChatMessage {
        try await perform("api/messages/\(id)/retry", method: "POST")
    }

    func cancelMessage(id: String, attempt: Int? = nil) async throws {
        var query: [URLQueryItem] = []
        if let attempt {
            query.append(URLQueryItem(name: "attempt", value: "\(attempt)"))
        }
        let url = try makeURL("api/messages/\(id)/cancel", query: query)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) || http.statusCode == 409 else {
            return
        }
    }

    func fetchSummary(conversationId: String) async throws -> ConversationSummary {
        try await perform("api/conversations/\(conversationId)/summary")
    }

    func refreshSummary(conversationId: String) async throws -> ConversationSummary {
        try await perform("api/conversations/\(conversationId)/summary/refresh", method: "POST")
    }

    func editSummary(conversationId: String, baseRevisionId: String?, items: [SummaryEntry]) async throws -> ConversationSummary {
        struct ItemPayload: Codable {
            let kind: String
            let text: String
            let source_message_ids: [String]
        }
        struct Payload: Codable {
            let base_revision_id: String?
            let items: [ItemPayload]
        }
        let mapped = items.map { ItemPayload(kind: $0.kind, text: $0.text, source_message_ids: $0.sourceMessageIds) }
        return try await sendJSON(
            "api/conversations/\(conversationId)/summary",
            method: "PUT",
            body: Payload(base_revision_id: baseRevisionId, items: mapped)
        )
    }

    func clearSummary(conversationId: String, baseRevisionId: String?) async throws -> ConversationSummary {
        struct Payload: Codable { let base_revision_id: String? }
        return try await sendJSON(
            "api/conversations/\(conversationId)/summary",
            method: "DELETE",
            body: Payload(base_revision_id: baseRevisionId)
        )
    }

    func fetchSummaryRevisions(conversationId: String, offset: Int = 0) async throws -> SummaryRevisionsResponse {
        try await perform("api/conversations/\(conversationId)/summary/revisions", query: [URLQueryItem(name: "offset", value: "\(offset)")])
    }

    func rollbackSummary(conversationId: String, baseRevisionId: String?, targetRevisionId: String) async throws -> ConversationSummary {
        struct Payload: Codable { let base_revision_id: String?; let target_revision_id: String }
        return try await sendJSON(
            "api/conversations/\(conversationId)/summary/rollback",
            method: "POST",
            body: Payload(base_revision_id: baseRevisionId, target_revision_id: targetRevisionId)
        )
    }

    // MARK: - Transcription (Whisper Fallback)

    func transcribe(wavData: Data) async throws -> TranscriptionResponse {
        let (body, contentType) = multipartBody(
            fields: [],
            fileField: "recording",
            filename: "utterance.wav",
            mimeType: "audio/wav",
            fileData: wavData
        )
        return try await perform("api/transcriptions", method: "POST", bodyData: body, contentType: contentType)
    }

    // MARK: - Audio Download & Streaming

    func audioFileURL(messageId: String) -> URL {
        baseURL.appendingPathComponent("api/audio/\(messageId)")
    }

    func downloadAudio(messageId: String) async throws -> Data {
        let url = audioFileURL(messageId: messageId)
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw APIError.http((response as? HTTPURLResponse)?.statusCode ?? 500, "无法读取音频文件。")
        }
        return data
    }

    // MARK: - SSE Message Events Stream

    func streamMessageEvents(messageId: String) -> AsyncThrowingStream<ChatMessage, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let url = try makeURL("api/messages/\(messageId)/events")
                    var request = URLRequest(url: url)
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.timeoutInterval = 300
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        throw APIError.http((response as? HTTPURLResponse)?.statusCode ?? 500, "无法订阅消息流。")
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data: ") else { continue }
                        let jsonStr = String(line.dropFirst(6))
                        if let data = jsonStr.data(using: .utf8),
                           let msg = try? decoder.decode(ChatMessage.self, from: data) {
                            continuation.yield(msg)
                            if msg.isTerminal {
                                break
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    if Task.isCancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Streaming PCM16 Audio Reader

    func streamAudioPCM(
        messageId: String,
        attempt: Int,
        onHeader: @escaping (Double) -> Void,
        onChunk: @escaping (Data) -> Void,
        onComplete: @escaping (Error?) -> Void
    ) -> URLSessionDataTask? {
        guard let url = try? makeURL("api/audio/\(messageId)/stream", query: [URLQueryItem(name: "attempt", value: "\(attempt)")]) else {
            onComplete(APIError.invalidURL)
            return nil
        }
        let delegate = PCMStreamDelegate(onHeader: onHeader, onChunk: onChunk, onComplete: onComplete)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        let streamSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        delegate.ownSession = streamSession
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let task = streamSession.dataTask(with: req)
        task.resume()
        return task
    }
}

private final class PCMStreamDelegate: NSObject, URLSessionDataDelegate {
    private let onHeader: (Double) -> Void
    private let onChunk: (Data) -> Void
    private let onComplete: (Error?) -> Void
    private var accepted = false
    private var finished = false
    var ownSession: URLSession?

    init(
        onHeader: @escaping (Double) -> Void,
        onChunk: @escaping (Data) -> Void,
        onComplete: @escaping (Error?) -> Void
    ) {
        self.onHeader = onHeader
        self.onChunk = onChunk
        self.onComplete = onComplete
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
            accepted = true
            let srString = http.value(forHTTPHeaderField: "X-Audio-Sample-Rate") ?? "24000"
            let sampleRate = Double(srString) ?? 24000.0
            onHeader(sampleRate)
            completionHandler(.allow)
        } else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 500
            completionHandler(.cancel)
            finish(error: APIError.http(status, "音频流暂不可用（HTTP \(status)）"))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard accepted, !data.isEmpty else { return }
        onChunk(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let nsErr = error as NSError?, nsErr.code == NSURLErrorCancelled {
            finish(error: nil)
        } else {
            finish(error: error)
        }
    }

    private func finish(error: Error?) {
        guard !finished else { return }
        finished = true
        onComplete(error)
        ownSession?.finishTasksAndInvalidate()
        ownSession = nil
    }
}
