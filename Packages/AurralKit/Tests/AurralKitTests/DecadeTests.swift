import Testing
@testable import AurralKit

@Suite struct DecadeTests {
    private func album(_ title: String, _ date: String?) -> Album { Album(id: title, title: title, artist: "", releaseDate: date, coverPath: nil) }

    @Test func groupsAlbumsByYear() {
        let decades = Decade.all([album("a", "1999-12-31"), album("b", "1990"), album("c", "2000-01-01"), album("d", nil), album("e", "0000-00-00"), album("f", "soon"), album("g", "1990-03-01")])
        #expect(decades.map(\.name) == ["2000s", "1990s"])
        #expect(decades[1].albums.map(\.title) == ["b", "g", "a"])
        #expect(decades[1].years.map(\.year) == [1990, 1999] && decades[1].years[0].albums.count == 2)
    }
}
