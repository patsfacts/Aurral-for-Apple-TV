import Testing
@testable import AurralKit

@Suite struct SurpriseTests {
    @Test(arguments: ["All I Want for Christmas Is You", "Noël blanc", "Feliz Navidad", "Santa Claus Is Comin’ to Town", "Let It Snow! Let It Snow! Let It Snow!", "Baby, It's Cold Outside", "Rudolph the Red-Nosed Reindeer", "O Holy Night (Live)", "Carol of the Bells", "Merry Xmas Everybody"])
    func snowsForChristmas(title: String) { #expect(Surprise(title: title) == .snow) }

    @Test func snowsForWholeAlbumsAndGenres() {
        #expect(Surprise(title: "Skating", album: "A Charlie Brown Christmas") == .snow)
        #expect(Surprise(title: "Hallelujah", genres: ["Pop", "Christmas Music"]) == .snow)
    }

    /// Close, but not Christmas.
    @Test(arguments: ["Smooth (feat. Santana)", "Santa Monica", "Snowblind", "Julia", "Joy to the World", "Holiday", "Bells", "Noelle", "Spacer", "Train in Vain", "Brain Damage", "Rainbow", "Starlight", "Batman Theme"])
    func leavesOrdinarySongsAlone(title: String) { #expect(Surprise(title: title, artist: "Santana", album: "Greatest Hits", genres: ["Rock"]) == nil) }

    @Test func knowsTheOthers() {
        #expect(Surprise(title: "Stayin' Alive") == .disco && Surprise(title: "Weird Fishes/Arpeggi") == .bubbles && Surprise(title: "Fireflies") == .fireflies)
        #expect(Surprise(title: "Here Comes the Sun - Remastered 2009") == .sun && Surprise(title: "Ring of Fire") == .embers && Surprise(title: "Set Fire to the Rain") == .embers)
        #expect(Surprise(title: "Purple Rain") == .purpleRain && Surprise(title: "Here Comes the Rain Again") == .rain)
        #expect(Surprise(title: "99 Luftballons") == .balloons && Surprise(title: "Auld Lang Syne", album: "Christmas Songs") == .fireworks)
        #expect(Surprise(title: "Space Oddity - 2015 Remaster") == .stars && Surprise(title: "Monster Mash") == .bats)
    }
}
