import CryptoKit
import Foundation

/// Whether a photo can be a Bot's or a group's picture, as the Fish Pocket service says
/// (`POST /v1/avatars/check` with `{kind, image, scene}`, answered `200 {ok}`; `scene` as for texts,
/// `ReviewScene`). Only the mainland edition
/// asks, once the user is signed in (`FishPocketGate`).
///
/// Only a plain `{ok: false}` stops a photo. Anything else lets it through: a service that does not
/// know the call, an error, no answer within a few seconds.
///
/// A photo being saved is asked about every time: the service keeps its verdicts, so asking again
/// costs it nothing, and a review switched on there holds at once. The answers are also kept on this
/// device, by a hash of the kind and the picture, for when the service cannot be asked.
actor AvatarCheck {
    enum Kind: String, Sendable { case bot, group }

    /// What asking the service came to.
    enum Answer: Sendable, Equatable {
        /// The service answered: whether the picture can be used.
        case usable(Bool)
        /// Nothing to ask: no account here, or not this edition.
        case unavailable
        /// The call failed or answered something else.
        case failed
    }

    typealias Ask = @Sendable (Kind, String, ReviewScene) async -> Answer

    private let ask: Ask
    private let file: URL?
    private var known: [String: Bool]

    init(file: URL?, ask: @escaping Ask) {
        self.ask = ask
        self.file = file
        let stored = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        known = stored?.known ?? [:]
    }

    /// Before saving a picture (`data:` URL, as the Bot keeps it): false only when the service says
    /// it cannot be used, or cannot be asked now and said so before.
    func usable(_ picture: String, kind: Kind, scene: ReviewScene) async -> Bool {
        guard !picture.isEmpty else { return true }
        let key = Self.key(picture, kind: kind)
        guard case .usable(let usable) = await ask(kind, picture, scene) else { return known[key] ?? true }
        remember(key, usable)
        return usable
    }

    // MARK: Kept on this device

    private struct Stored: Codable {
        var known: [String: Bool]
    }

    private func remember(_ key: String, _ usable: Bool) {
        known[key] = usable
        guard let file, let data = try? JSONEncoder().encode(Stored(known: known)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// The picture is not kept, only this.
    static func key(_ picture: String, kind: Kind) -> String {
        SHA256.hash(data: Data("\(kind.rawValue)\n\(picture)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
