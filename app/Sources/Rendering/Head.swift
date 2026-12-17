import Foundation

/// Whose ears the speakers are heard with: the Neumann KU100 dummy head the rooms were measured with, or a listener
/// from the ARI HRTF database. room/heads.py picks the listeners who differ the most in head width and pinna notch,
/// and writes each one's responses.
enum Head: String, CaseIterable, Codable {
    case standard
    case nh115, nh168, nh822, nh163, nh228, nh791, nh60, nh230

    /// How wide a head is, from its largest interaural time difference: the listener whose own head is narrower or
    /// wider than average starts with a head of that size.
    enum Width {
        case narrow, average, wide
    }

    var title: String {
        switch self {
        case .standard: String(localized: "head.standard")
        default: String(localized: "head.numbered \(Self.allCases.firstIndex(of: self)!)")
        }
    }

    /// Nil for the standard head, which is the average one the rooms were measured with.
    var width: Width? {
        switch self {
        case .standard: nil
        case .nh115, .nh168, .nh822: .narrow
        case .nh163, .nh228: .average
        case .nh791, .nh60, .nh230: .wide
        }
    }

    /// SHA-256 of the published archive; nil for the standard head, which is inside the app.
    var digest: String? {
        switch self {
        case .standard: nil
        case .nh115: "62d0677d7444ed5465ebd4294c13992a5a5ac1d84ae3646879143f083b9f973e"
        case .nh168: "a8827b560abe6e1793a29a263f1396ca80cd5f2a1db31016c3addf3ab3ff9d3e"
        case .nh822: "e08026b066771d42ddc19c41889c973c1a417f66114fb140d1153e685c38b889"
        case .nh163: "a4307741754e5e704f3d0c64a7a1d2f95875e7d73a76bdb5f5e1ef5ec4bb2f74"
        case .nh228: "f4f1f0e9f3080610d9cea42b864620e6bebf7afce3a7e709d8e863d9e3d9ae73"
        case .nh791: "044d77406bab69f65d6e7cd9dfa5c2e5f94c837323051cfec273860623b4c3ac"
        case .nh60: "a0f2828153de857d70e8647e81fe010ec1dc674d622c48fb0339a4e1a753423d"
        case .nh230: "5b2354bcdb536314c0ab3997344bd8c867a3f5ae954678898f0047e27ae3796c"
        }
    }

    /// Where its responses are: inside the app, or among the downloads.
    var folder: URL? {
        digest == nil ? Bundle.main.resourceURL : Download.folder.appending(path: "Heads/\(rawValue)")
    }

    var isAvailable: Bool {
        guard digest != nil else { return true }
        guard let folder else { return false }
        return FileManager.default.fileExists(atPath: folder.appending(path: "\(rawValue)_height.json").path)
    }

    /// Downloads the head's responses into `folder`.
    func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let digest, let folder else { return }
        try await Download.replace(
            folder,
            with: AppLinks.heads.appending(path: "\(rawValue).zip"),
            digest: digest,
            damaged: String(localized: "error.head.damaged"),
            progress: progress
        )
    }

    /// Frees the space of a downloaded head; the standard head stays.
    func remove() throws {
        guard digest != nil, let folder else { return }
        try FileManager.default.removeItem(at: folder)
    }

    /// Reads and transforms the head's responses, leveled against the standard head alone; call it away from the
    /// main thread.
    func load() throws -> HeadFilters {
        guard let folder, let bundle = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let reference = FilterBank(table: try RoomResponses.load(Room.none.file, from: bundle).ring)
        guard digest != nil else {
            return HeadFilters(ear: nil, height: FilterBank(table: try RoomResponses.load("height", from: bundle).ring), reference: reference)
        }
        return HeadFilters(
            ear: FilterBank(table: try RoomResponses.load(rawValue, from: folder).ring),
            height: FilterBank(table: try RoomResponses.load("\(rawValue)_height", from: folder).ring),
            reference: reference
        )
    }
}
