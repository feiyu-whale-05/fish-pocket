import Foundation
import Observation

/// What Breeze Blue's API needs: its base addresses and the longest text one request may carry.
/// Outside the class so a synthesis on any thread can read them.
enum BreezeAPI {
    static let endpoint = "https://api.breeze.blue/v1/text-to-speech/"
    static let voicesURL = URL(string: "https://api.breeze.blue/v1/voices")!
    /// The service takes 1000 characters a request by default (2000 for accounts with an approved
    /// limit) and refuses more, so a long reply is cut below that. `ReadAloud.pieces` counts a CJK
    /// character as two, which keeps a piece inside the limit either way.
    static let pieceLimit = 900
}

/// Breeze Blue's text-to-speech (breezeblue.ai), for reading replies aloud and for voice messages.
/// A plain HTTPS API — `POST /v1/text-to-speech/{voice_id}?output_format=pcm_24000` with the key in
/// `xi-api-key` — answered with 24 kHz 16-bit mono PCM, the format the reader already plays.
/// Calls and recognition are not on it: a call needs a two-way streaming session, and this service
/// only makes audio.
@MainActor
@Observable
final class BreezeSpeech {
    static let shared = BreezeSpeech()

    /// The voices this build offers: the ids the account was given. `voc_…` ids are opaque, so the
    /// service's own names are read once from `GET /v1/voices`; 「声音 N」 stands in until then.
    enum Voice: String, CaseIterable, Identifiable {
        case first = "voc_rn489h83rcvs"
        case second = "voc_u3nxkd5578wc"
        case third = "voc_8yud7hz7c9q2"

        var id: String { rawValue }

        /// 1, 2, 3: what a voice the service has not named yet is called.
        var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
    }

    /// What a failed synthesis tells the user; the API's own `detail` carries the rest.
    enum Failure: LocalizedError {
        case notConfigured
        case unreachable
        case http(Int, String)
        case network(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured:
                String(localized: "先在「朗读和语音消息」里填写 Breeze Blue 的 API Key。")
            case .unreachable:
                String(localized: "连不上 Breeze Blue：") + String(localized: "地址无效")
            case .http(let status, let detail):
                detail.isEmpty
                    ? String(localized: "Breeze Blue 返回错误 \(status)")
                    : String(localized: "Breeze Blue 返回错误 \(status)") + "：" + detail
            case .network(let message):
                String(localized: "连不上 Breeze Blue：") + message
            }
        }
    }

    private static let voiceKey = "breezeVoice"

    private(set) var key: String?
    /// The names the service gave the voices, by id; empty until it answers.
    private(set) var names: [String: String] = [:]

    var chosen: Voice {
        didSet { UserDefaults.standard.set(chosen.rawValue, forKey: Self.voiceKey) }
    }

    var configured: Bool { key?.isEmpty == false }

    private init() {
        key = VoiceKeychain.load(VoiceKeychain.breeze)
        chosen = UserDefaults.standard.string(forKey: Self.voiceKey).flatMap(Voice.init(rawValue:)) ?? .first
        #if DEBUG
        // Testing in the simulator without typing the key:
        // `SIMCTL_CHILD_DSH_BREEZE_KEY=… xcrun simctl launch …` saves it.
        if let seeded = ProcessInfo.processInfo.environment["DSH_BREEZE_KEY"], !seeded.isEmpty { save(seeded) }
        #endif
    }

    func save(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        VoiceKeychain.save(trimmed.isEmpty ? nil : trimmed, account: VoiceKeychain.breeze)
        self.key = trimmed.isEmpty ? nil : trimmed
        VoiceMessageSync.shared.sync()
        Task { await loadNames() }
    }

    func removeKey() {
        VoiceKeychain.save(nil, account: VoiceKeychain.breeze)
        key = nil
        VoiceMessageSync.shared.sync()
    }

    /// What the service calls the voice; 「声音 N」 until it has said.
    func name(of voice: Voice) -> String {
        names[voice.rawValue] ?? String(localized: "声音 \(voice.number)")
    }

    /// `GET /v1/voices`, best effort: the ids alone are enough to synthesize.
    func loadNames() async {
        guard let key, !key.isEmpty else { return }
        var request = URLRequest(url: BreezeAPI.voicesURL)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let value = try? JSON.parse(data) else { return }
        var next: [String: String] = [:]
        for item in value["voices"].array {
            guard let id = item["voice_id"].string, let name = item["name"].string else { continue }
            next[id] = name
        }
        if !next.isEmpty { names = next }
    }

    /// `text` as 24 kHz 16-bit mono PCM, the whole of it in one answer.
    nonisolated static func synthesize(_ text: String, voice: String, key: String) async throws -> Data {
        guard var components = URLComponents(string: BreezeAPI.endpoint + voice) else { throw Failure.unreachable }
        components.queryItems = [URLQueryItem(name: "output_format", value: "pcm_24000")]
        guard let url = components.url else { throw Failure.unreachable }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.httpBody = try JSONEncoder().encode(["text": text])
        request.timeoutInterval = 120
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Failure.http(status, (try? JSON.parse(data))?["detail"].string ?? "")
        }
        return data
    }
}
