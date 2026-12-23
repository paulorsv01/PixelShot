import Foundation
import Testing
@testable import PixelKit

struct MovieEditTests {
    @Test func whatPlaysSkipsTheCutAndFollowsTheSpeed() {
        var edit = MovieEdit(duration: 10)
        edit.split(at: 2)
        edit.split(at: 6)
        edit.remove(1)
        edit.setSpeed(2, of: 1)
        #expect(edit.length == 4)
        #expect(edit.gaps == [2 ... 6])
        #expect(edit.moment(playing: 1) == 1)
        #expect(edit.moment(playing: 3) == 8)
        #expect(edit.moment(playing: 9) == 10)
        #expect(edit.playedTime(at: 8) == 3)
        #expect(edit.nearestMoment(to: 3) == 2)
        #expect(edit.nearestMoment(to: 5) == 6)
        #expect(edit.clip(at: 4) == nil)
    }

    @Test func theEndsOfAClipStayInsideTheRecordingAndNeverCross() {
        var edit = MovieEdit(duration: 10)
        edit.moveEnd(of: 0, to: 4, duration: 10)
        edit.moveStart(of: 0, to: 9)
        #expect(edit.start == 4 - MovieEdit.shortest && edit.end == 4)
        edit.moveStart(of: 0, to: -3)
        edit.moveEnd(of: 0, to: 20, duration: 10)
        #expect(edit == MovieEdit(duration: 10))

        edit.split(at: 3)
        edit.split(at: 7)
        edit.remove(1)
        edit.moveEnd(of: 0, to: 9, duration: 10)
        edit.moveStart(of: 1, to: 1)
        #expect(edit.gaps.isEmpty && edit.changesNothing(of: 10))
    }

    @Test func aRecordingShorterThanTheShortestClipStaysWhole() {
        var edit = MovieEdit(duration: 0.1)
        edit.moveStart(of: 0, to: 0.05)
        edit.moveEnd(of: 0, to: 0.05, duration: 0.1)
        edit.split(at: 0.05)
        edit.remove(0)
        #expect(edit == MovieEdit(duration: 0.1))
    }

    @Test func aCutThatTookNothingOutChangesNothing() {
        var edit = MovieEdit(duration: 10)
        edit.split(at: 5)
        #expect(edit.changesNothing(of: 10))
        edit.setSpeed(1.5, of: 1)
        #expect(!edit.changesNothing(of: 10))
    }
}
