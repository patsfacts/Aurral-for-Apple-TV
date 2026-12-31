import Foundation
import Testing
@testable import PlaybackKit

@Suite struct OutputRouteTests {
    private let tv = OutputRoute.Port(name: "Living Room", connection: "HDMI")

    private func words(_ rate: Double, _ channels: Int, _ ports: [OutputRoute.Port], _ rates: RateMatch = .same, matchesRate: Bool = true) -> [String]? {
        OutputRoute(rate: rate, channels: channels, ports: ports).text(rates: rates, matchesRate: matchesRate).map { [$0.title] + $0.details }
    }

    @Test func saysTheRateChannelsAndPlace() {
        #expect(words(44100, 2, [tv]) == ["44.1 kHz, stereo", "Same rate as the source.", "Living Room, over HDMI"])
        #expect(words(48000, 1, [tv])?.first == "48 kHz, mono")
        #expect(words(48000, 6, [tv])?.first == "48 kHz, 6 channels")
        #expect(words(48000, 2, [tv], .converted(from: 44100)) == ["48 kHz, stereo", "Converted from 44.1 kHz.", "Living Room, over HDMI"])
        #expect(words(48000, 2, [tv], .converted(from: 44100), matchesRate: false)?[1] == "Converted from 44.1 kHz. Match rate is off.")
    }

    @Test func leavesOutWhatIsntKnown() {
        #expect(words(48000, 0, [tv], .unknown) == ["48 kHz", "Living Room, over HDMI"])
        #expect(words(48000, 2, [.init(name: "Living Room", connection: nil)], .unknown) == ["48 kHz, stereo", "Living Room"])
        #expect(words(48000, 2, [.init(name: "", connection: "HDMI")], .unknown) == ["48 kHz, stereo", "Over HDMI"])
        #expect(words(48000, 2, [], .unknown) == ["48 kHz, stereo"])
        #expect(words(0, 2, [tv], .unknown) == ["Living Room", "Over HDMI"])
        #expect(words(0, 0, [.init(name: "Living Room", connection: nil)], .unknown) == ["Living Room"])
        #expect(words(0, 0, [.init(name: "", connection: "HDMI")], .unknown) == ["Over HDMI"])
        #expect(words(0, 2, [], .unknown) == nil && words(0, 0, [.init(name: "", connection: nil)], .unknown) == nil)
    }

    @Test func namesSeveralOutputs() {
        let rooms = ["Kitchen", "Living Room", "Office"].map { OutputRoute.Port(name: $0, connection: "AirPlay") }
        #expect(words(44100, 2, Array(rooms.prefix(2)))?.last == "Kitchen and Living Room, over AirPlay")
        #expect(words(44100, 2, rooms)?.last == "3 speakers, over AirPlay")
        // Two kinds of connection can't share one word.
        #expect(words(44100, 2, [rooms[0], tv])?.last == "Kitchen and Living Room")
        #expect(words(44100, 2, [.init(name: "HDMI Output", connection: "HDMI")])?.last == "HDMI Output")
    }

    @Test func aDifferenceHasToLastASecond() {
        var watch = RateWatch()
        let start = Date.now
        func check(_ source: Double?, _ output: Double, _ seconds: Double) -> RateMatch { watch.check(source: source, output: output, at: start + seconds) }
        #expect(check(44100, 44100, 0) == .same)
        // Changing over between songs.
        #expect(check(96000, 44100, 0.25) == .settling && check(96000, 44100, 0.75) == .settling)
        #expect(check(96000, 96000, 1) == .same)
        // Starts again from nothing.
        #expect(check(44100, 96000, 1.5) == .settling && check(44100, 96000, 2.25) == .settling)
        #expect(check(44100, 96000, 2.5) == .converted(from: 44100))
        // Already converting, so the next song is too.
        #expect(check(88200, 96000, 2.75) == .converted(from: 88200))
        #expect(check(nil, 96000, 3) == .unknown && check(44100, 0, 3.25) == .unknown)
        #expect(check(44100, 96000, 3.5) == .settling)
    }
}
