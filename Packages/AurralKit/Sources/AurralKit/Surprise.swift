import Foundation

/// Songs that do something special to the player's screens.
public enum Surprise: String, CaseIterable, Sendable {
    case snow, rain, purpleRain, stars, bats, balloons, fireworks, disco, bubbles, fireflies, sun, embers

    /// Judged by what the song and its album are called, and by genre. Words
    /// have to match whole: Santana isn't Santa.
    public init?(title: String, artist: String = "", album: String = "", genres: [String] = []) {
        let title = Self.plain(title), album = Self.plain(album), genres = genres.map(Self.plain)
        func has(_ words: [String], in text: String) -> Bool { words.contains { text.contains(" \($0) ") } }

        if has(["purple rain"], in: title) { self = .purpleRain; return }
        if has(["99 luftballons", "99 red balloons", "happy birthday", "birthday"], in: title) { self = .balloons; return }
        if has(["auld lang syne", "new years eve", "new years day", "new year", "firework", "fireworks"], in: title) { self = .fireworks; return }
        if has(Self.christmas, in: title) || has(Self.christmasAlbums, in: album) || genres.contains(where: { has(["christmas", "xmas", "holiday"], in: $0) }) {
            self = .snow
            return
        }
        if has(["monster mash", "thriller", "ghostbusters", "halloween", "spooky", "werewolves of london", "bela lugosis dead", "haunted", "bat out of hell", "season of the witch", "i put a spell on you", "this is halloween", "somebodys watching me", "vampire", "vampires"], in: title)
            || has(["halloween"], in: album) || genres.contains(where: { has(["halloween"], in: $0) }) { self = .bats; return }
        if has(["space oddity", "rocket man", "starman", "life on mars", "major tom", "champagne supernova", "supermassive black hole", "across the universe", "walking on the moon", "man on the moon", "drops of jupiter", "interstellar", "interstellar overdrive", "astronomy domine", "spaceship", "galaxy", "cosmos", "cosmic", "stardust", "astronaut", "supernova"], in: title) {
            self = .stars
            return
        }
        if has(["here comes the sun", "good day sunshine", "aint no sunshine", "walking on sunshine", "sunshine of your love", "island in the sun", "sunrise", "house of the rising sun", "mr blue sky", "sunny"], in: title) { self = .sun; return }
        if has(["ring of fire", "burning down the house", "we didnt start the fire", "light my fire", "disco inferno", "great balls of fire", "burning love", "set fire to the rain", "this girl is on fire", "girl on fire", "firestarter", "smoke on the water", "sex on fire", "fire and rain", "i am the fire", "eternal flame", "campfire"], in: title) { self = .embers; return }
        if has(["stayin alive", "staying alive", "le freak", "i will survive", "september", "dancing queen", "disco", "night fever", "boogie wonderland", "get lucky", "you should be dancing", "funkytown", "dont stop til you get enough", "good times", "ymca", "y m c a", "last dance", "murder on the dancefloor", "one more time"], in: title)
            || genres.contains(where: { has(["disco"], in: $0) }) { self = .disco; return }
        if has(["yellow submarine", "octopuss garden", "octopus garden", "under the sea", "weird fishes", "weird fishes arpeggi", "aquarium", "baby shark", "beyond the sea", "how deep is the ocean", "barracuda", "echoes", "underwater", "into the ocean", "bubbles"], in: title) { self = .bubbles; return }
        if has(["fireflies", "firefly", "lightning bugs", "lightning bug", "harvest moon", "midsummer", "summer night", "summer nights", "clair de lune", "moonlight serenade"], in: title) { self = .fireflies; return }
        if has(["rain", "raining", "rainy", "raindrops", "thunderstorm", "umbrella", "riders on the storm", "stormy weather", "november rain"], in: title), !has(["rain man"], in: title) { self = .rain; return }
        return nil
    }

    private static let christmas = ["christmas", "xmas", "x mas", "santa claus", "santa baby", "santa tell me", "dear santa", "hey santa", "father christmas", "saint nick", "st nick", "st nicholas",
        "noel", "navidad", "natale", "natal", "weihnacht", "weihnachten", "stille nacht", "minuit chretiens", "petit papa noel", "tannenbaum",
        "jingle", "sleigh ride", "sleigh bells", "silent night", "o holy night", "oh holy night", "let it snow", "winter wonderland", "marshmallow world", "frosty the snowman", "rudolph", "mistletoe",
        "deck the hall", "deck the halls", "little drummer boy", "away in a manger", "hark the herald angels sing", "o come all ye faithful", "o come o come emmanuel", "o little town of bethlehem",
        "carol of the bells", "ding dong merrily on high", "god rest ye merry gentlemen", "god rest you merry gentlemen", "good king wenceslas", "we three kings", "what child is this", "angels we have heard on high",
        "the holly and the ivy", "holly jolly", "home for the holidays", "happy holidays", "happy holiday", "yule", "yuletide", "nutcracker", "sugar plum fairy", "baby its cold outside", "silver bells",
        "youre a mean one mr grinch", "fairytale of new york", "linus and lucy", "chestnuts roasting on an open fire", "ill be home for", "rockin around the", "white winter hymnal", "adeste fideles", "tidings"]
    private static let christmasAlbums = ["christmas", "xmas", "x mas", "noel", "navidad", "natale", "weihnachten", "weihnacht", "yule", "yuletide", "nutcracker", "holiday songs", "holiday album", "holiday collection", "home for the holidays", "winter wonderland", "songs for the season", "merry"]

    /// Lowercase words with single spaces, and one at each end.
    private static func plain(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US")).replacing(#/['’‘]/#, with: "")
        return " " + folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ").lowercased() + " "
    }
}

extension AurralClient {
    /// Every genre on an album or its songs, for spotting Christmas records.
    public func genres(albumID: String) async throws -> [String] {
        struct Row: Decodable {
            struct Metadata: Decodable { let genres: [JSONValue]? }
            let metadata: Metadata?
            var names: [String] {
                (metadata?.genres ?? []).compactMap {
                    switch $0 {
                    case .string(let name): name
                    case .object(let fields): if case .string(let name)? = fields["name"] { name } else { nil }
                    default: nil
                    }
                }
            }
        }
        struct Response: Decodable { let tracks: [Row]?; let albums: [Row]? }
        let response: Response = try await send("/library", query: ["kind": "tracks", "source": "all", "availableOnly": "false", "albumId": albumID, "page": "1", "pageSize": "100"])
        return Array(Set(((response.tracks ?? []) + (response.albums ?? [])).flatMap(\.names)))
    }
}
