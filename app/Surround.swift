import CoreAudioTypes
import Foundation

/// The 7.1.4 loudspeakers and the subwoofer that carries everything below the crossover. The height speakers come
/// last, so speaker levels saved before they existed keep their order.
enum SurroundChannel: CaseIterable {
    case frontLeft, frontRight, center, backLeft, backRight, sideLeft, sideRight, subwoofer
    case topFrontLeft, topFrontRight, topBackLeft, topBackRight

    var title: String {
        switch self {
        case .frontLeft: String(localized: "speaker.frontLeft")
        case .frontRight: String(localized: "speaker.frontRight")
        case .center: String(localized: "speaker.center")
        case .backLeft: String(localized: "speaker.backLeft")
        case .backRight: String(localized: "speaker.backRight")
        case .sideLeft: String(localized: "speaker.sideLeft")
        case .sideRight: String(localized: "speaker.sideRight")
        case .subwoofer: String(localized: "speaker.subwoofer")
        case .topFrontLeft: String(localized: "speaker.topFrontLeft")
        case .topFrontRight: String(localized: "speaker.topFrontRight")
        case .topBackLeft: String(localized: "speaker.topBackLeft")
        case .topBackRight: String(localized: "speaker.topBackRight")
        }
    }

    /// Clockwise degrees from straight ahead; side, back and height angles sit inside the 7.1.4 recommended ranges.
    /// The subwoofer stands in front, as hearing can't place sound below the crossover.
    var azimuth: Double {
        switch self {
        case .frontLeft: -30
        case .frontRight: 30
        case .center, .subwoofer: 0
        case .backLeft: -145
        case .backRight: 145
        case .sideLeft: -100
        case .sideRight: 100
        case .topFrontLeft: -45
        case .topFrontRight: 45
        case .topBackLeft: -135
        case .topBackRight: 135
        }
    }

    /// Degrees above the ears of the height speakers, as room/export.py's height ring measures them.
    static let heightElevation = 45.0

    /// Whether the speaker stands above the listener, at `heightElevation`.
    var isHeight: Bool {
        switch self {
        case .topFrontLeft, .topFrontRight, .topBackLeft, .topBackRight: true
        default: false
        }
    }

    /// Gains into the left and right headphone when the speakers fold down to plain stereo.
    var stereoDownmix: (left: Float, right: Float) {
        switch self {
        case .frontLeft: (1, 0)
        case .frontRight: (0, 1)
        case .center, .subwoofer: (0.707, 0.707)
        case .backLeft, .sideLeft, .topFrontLeft, .topBackLeft: (0.707, 0)
        case .backRight, .sideRight, .topFrontRight, .topBackRight: (0, 0.707)
        }
    }
}

/// The speaker labels the driver reports, which decide where apps put the side and back pairs of 7.1.
/// Mac apps follow Core Audio's 7.1, where surround is the side pair and rear surround the back pair;
/// Wine knows only surround and surround direct, which it takes as the Windows back and side pairs.
enum ChannelLayout: String, CaseIterable, Codable {
    case mac, windows

    /// One label per driver channel: 7.1 followed by the four height speakers.
    var labels: [AudioChannelLabel] {
        let fronts = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen]
        let heights = [kAudioChannelLabel_LeftTopFront, kAudioChannelLabel_RightTopFront, kAudioChannelLabel_LeftTopRear, kAudioChannelLabel_RightTopRear]
        return switch self {
        case .mac: fronts + [kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround, kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight] + heights
        case .windows: fronts + [kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround, kAudioChannelLabel_LeftSurroundDirect, kAudioChannelLabel_RightSurroundDirect] + heights
        }
    }
}

/// What the capture device currently carries, as the speaker layout it fills.
enum InputLayout: Int {
    case silent, stereo, fivePointOne, sevenPointOne, sevenPointOnePointFour
}
