import Foundation
import Testing
@testable import AurralKit

@Suite struct DecadeTests {
    private func album(_ title: String, _ date: String?) -> Album { Album(id: title, title: title, artist: "", releaseDate: date, coverPath: nil) }

    @Test func findsAnniversaries() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        func on(_ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 21))! }
        let decades = Decade.all([album("a", "2001-12-24"), album("b", "1976-12-24T00:00:00Z"), album("c", "2026-12-24"), album("d", "1999"), album("e", "1999-12-25"), album("f", "1999-01-01")])
        let found = decades.anniversaries(on: on(12, 24), calendar: calendar)
        #expect(found.map(\.album.title) == ["b", "a"] && found.map(\.years) == [50, 25])
        #expect(decades.anniversaries(on: on(1, 1), calendar: calendar).isEmpty)
    }

    @Test func groupsAlbumsByYear() {
        let decades = Decade.all([album("a", "1999-12-31"), album("b", "1990"), album("c", "2000-01-01"), album("d", nil), album("e", "0000-00-00"), album("f", "soon"), album("g", "1990-03-01")])
        #expect(decades.map(\.name) == ["2000s", "1990s"])
        #expect(decades[1].albums.map(\.title) == ["b", "g", "a"])
        #expect(decades[1].years.map(\.year) == [1990, 1999] && decades[1].years[0].albums.count == 2)
    }
}
