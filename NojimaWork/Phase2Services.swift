import Foundation
import Combine
import AVFoundation
import Speech
import Security

enum KeychainVault {
    private static let account = "gemini-api-key"
    private static var service: String { Bundle.main.bundleIdentifier ?? "jp.personal.nojimawork" }

    static var hasKey: Bool { load() != nil }

    static func save(_ key: String) throws {
        guard let data = key.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8), !data.isEmpty else {
            throw KeychainError.emptyValue
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    enum KeychainError: LocalizedError {
        case emptyValue
        case status(OSStatus)
        var errorDescription: String? {
            switch self {
            case .emptyValue: return "APIキーを入力してください。"
            case .status(let status): return "Keychainへの保存に失敗しました（\(status)）。"
            }
        }
    }
}

struct AISuggestion: Identifiable, Equatable {
    let id = UUID()
    let tag: String
    let text: String
    let reason: String
}

enum SpeechCapturePurpose: Equatable {
    case customerConversation
    case learningMemo

    var title: String {
        switch self {
        case .customerConversation: return "接客"
        case .learningMemo: return "学びメモ"
        }
    }
}

@MainActor
final class SpeechCaptureService: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var transcript = ""
    @Published private(set) var recordingPurpose: SpeechCapturePurpose?
    @Published var errorMessage: String?

    private let audioEngine = AVAudioEngine()
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var committedTranscript = ""
    private var tapInstalled = false

    func start(purpose: SpeechCapturePurpose = .customerConversation) async {
        guard !isRecording else { return }
        errorMessage = nil
        transcript = ""
        committedTranscript = ""

        guard let speechRecognizer else {
            errorMessage = "日本語の音声認識を利用できません。"
            return
        }
        guard speechRecognizer.supportsOnDeviceRecognition else {
            errorMessage = "この端末では日本語のオンデバイス認識に対応していません。音声を外部送信しないため、録音は開始しません。"
            return
        }
        guard await requestSpeechPermission() else {
            errorMessage = "音声認識の許可が必要です。"
            return
        }
        guard await requestMicrophonePermission() else {
            errorMessage = "マイクの許可が必要です。"
            return
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = true
            recognitionRequest = request

            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0 else {
                errorMessage = "マイク入力を利用できません。"
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                return
            }
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
                request.append(buffer)
            }
            tapInstalled = true
            audioEngine.prepare()
            try audioEngine.start()
            isRecording = true
            recordingPurpose = purpose

            recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self, self.isRecording else { return }
                    if let result {
                        let recognized = result.bestTranscription.formattedString
                        if result.isFinal {
                            self.committedTranscript = [self.committedTranscript, recognized]
                                .filter { !$0.isEmpty }.joined(separator: "\n")
                            self.transcript = String(self.committedTranscript.suffix(12_000))
                        } else {
                            self.transcript = String(([self.committedTranscript, recognized]
                                .filter { !$0.isEmpty }.joined(separator: "\n")).suffix(12_000))
                        }
                    }
                    if let error, self.isRecording {
                        self.errorMessage = "音声認識を続けられません。もう一度開始してください。"
                        self.stop()
                    }
                }
            }
        } catch {
            stop()
            errorMessage = "録音を開始できませんでした。マイクと音声認識の設定をご確認ください。"
        }
    }

    func stop(keepTranscript: Bool? = nil) {
        let preserveTranscript = keepTranscript ?? (recordingPurpose == .learningMemo)
        if audioEngine.isRunning { audioEngine.stop() }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isRecording = false
        recordingPurpose = nil
        if !preserveTranscript {
            transcript = ""
            committedTranscript = ""
        }
    }

    private func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

enum GeminiClient {
    static func suggestions(apiKey: String, model: String, transcript: String,
                            customerMemo: String, calculatorSummary: String) async throws -> [AISuggestion] {
        let prompt = """
        あなたは家電量販店の接客アシスタントです。店員の次の発言を短く提案してください。
        ルール：最大3件。各提案は30文字以内。タグは「質問」「提案」「注意」のいずれか。
        在庫・価格・納期・値引き可否を断定しない。「確認します」の形を使う。
        お客様の個人情報を繰り返したり、出力に含めたりしない。丁寧な接客語を使う。
        次のJSON形式だけを返してください：{"suggestions":[{"tag":"質問","text":"...","reason":"..."}]}
        直近の会話：\(transcript.suffix(2_400))
        お客様メモ（名前なし）：\(customerMemo.prefix(500))
        検討中の金額：\(calculatorSummary.prefix(500))
        """
        let text = try await generate(apiKey: apiKey, model: model, prompt: prompt, jsonResponse: true)
        let json = extractJSON(from: text)
        let decoded = try JSONDecoder().decode(SuggestionEnvelope.self, from: Data(json.utf8))
        let safe = decoded.suggestions.prefix(3).compactMap { suggestion -> AISuggestion? in
            let value = suggestion.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !containsUnsupportedClaim(value) else { return nil }
            let tag = ["質問", "提案", "注意"].contains(suggestion.tag) ? suggestion.tag : "提案"
            return AISuggestion(tag: tag, text: String(value.prefix(30)), reason: String((suggestion.reason ?? "").prefix(120)))
        }
        guard !safe.isEmpty else { throw GeminiError.invalidResponse }
        return Array(safe)
    }

    static func customerRoleplayReply(apiKey: String, model: String, scenario: String,
                                      clerkLine: String) async throws -> String {
        let prompt = """
        家電量販店の接客練習で、お客様役として自然な短い返答を1つだけ作ってください。
        在庫・価格・納期などの事実は作らず、個人情報も出さないでください。
        練習状況：\(scenario.prefix(500))
        店員の発言：\(clerkLine.suffix(500))
        お客様の返答：
        """
        return String(try await generate(apiKey: apiKey, model: model, prompt: prompt, jsonResponse: false).trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
    }

    static func summarizeStaffLearning(apiKey: String, model: String, transcript: String) async throws -> StaffLearningSummary {
        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTranscript.isEmpty else { throw GeminiError.invalidResponse }
        let prompt = """
        あなたは家電量販店の社内ナレッジ整理アシスタントです。同僚から教わった内容を、後で実務に使える短い日本語メモにまとめてください。
        文字起こしにない事実は補わないでください。不確かな点は「要確認」としてください。
        人名・お客様の氏名・電話番号・住所などの個人情報は要約に含めず、「担当者」「お客様」などに置き換えてください。
        手順、注意点、覚えておくポイントを読みやすく整理してください。該当する項目がなければ無理に作らないでください。
        次のJSONだけを返してください：{"title":"30文字以内の題名","summary":"要点を改行で整理した本文"}
        文字起こし：
        \(cleanTranscript.prefix(12_000))
        """
        let text = try await generate(apiKey: apiKey, model: model, prompt: prompt, jsonResponse: true)
        let json = extractJSON(from: text)
        let decoded = try JSONDecoder().decode(StaffLearningSummary.self, from: Data(json.utf8))
        let title = String(decoded.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        let summary = String(decoded.summary.trimmingCharacters(in: .whitespacesAndNewlines).prefix(6_000))
        guard !summary.isEmpty else { throw GeminiError.invalidResponse }
        return StaffLearningSummary(title: title.isEmpty ? "教わったこと" : title, summary: summary)
    }

    private static func generate(apiKey: String, model: String, prompt: String, jsonResponse: Bool) async throws -> String {
        let safeModel = model.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." || $0 == "_" }
        guard !safeModel.isEmpty, let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(safeModel):generateContent") else {
            throw GeminiError.invalidModel
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONEncoder().encode(GenerateRequest(
            contents: [RequestContent(parts: [RequestPart(text: prompt)])],
            generationConfig: jsonResponse ? GenerationConfig(responseMimeType: "application/json") : nil
        ))
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw GeminiError.requestFailed
        }
        let envelope = try JSONDecoder().decode(GenerateResponse.self, from: data)
        let output = envelope.candidates?.first?.content.parts.compactMap(\.text).joined(separator: "\n") ?? ""
        guard !output.isEmpty else { throw GeminiError.invalidResponse }
        return output
    }

    private static func extractJSON(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start <= end else { return trimmed }
        return String(trimmed[start...end])
    }

    private static func containsUnsupportedClaim(_ text: String) -> Bool {
        ["在庫があります", "在庫ありです", "必ず届き", "届きます", "値引きできます", "値下げできます", "納期は", "確実に"]
            .contains { token in text.contains(token) }
    }

    private struct GenerateRequest: Encodable {
        let contents: [RequestContent]
        let generationConfig: GenerationConfig?
    }
    private struct RequestContent: Encodable { let parts: [RequestPart] }
    private struct RequestPart: Encodable { let text: String }
    private struct GenerationConfig: Encodable { let responseMimeType: String }
    private struct GenerateResponse: Decodable {
        let candidates: [Candidate]?
        struct Candidate: Decodable { let content: Content }
        struct Content: Decodable { let parts: [Part] }
        struct Part: Decodable { let text: String? }
    }
    private struct SuggestionEnvelope: Decodable { let suggestions: [Suggestion] }
    private struct Suggestion: Decodable { let tag: String; let text: String; let reason: String? }

    enum GeminiError: LocalizedError {
        case invalidModel, invalidURL, requestFailed, invalidResponse
        var errorDescription: String? {
            switch self {
            case .invalidModel: return "Geminiモデル名を確認してください。"
            case .invalidURL: return "Gemini APIのURLを作成できません。"
            case .requestFailed: return "Gemini APIに接続できませんでした。ネットワークと設定を確認してください。"
            case .invalidResponse: return "提案を読み取れませんでした。"
            }
        }
    }
}

struct StaffLearningSummary: Decodable {
    let title: String
    let summary: String
}
