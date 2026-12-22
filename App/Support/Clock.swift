import Foundation
import PixelKit

extension Duration {
    /// The shortest way to write a length: 0:07, 12:30 or 1:02:03.
    var clock: String {
        let hours = Duration.TimeFormatStyle.Pattern.hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: 0, roundFractionalSeconds: .down)
        let minutes = Duration.TimeFormatStyle.Pattern.minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 0, roundFractionalSeconds: .down)
        return formatted(.time(pattern: self < .seconds(3600) ? minutes : hours))
    }
}

extension ShotRecord {
    /// The length of a recording as people read it. Nil for pictures.
    var length: String? { playedDuration.map { Duration.seconds(max(1, $0.rounded())).clock } }
}
