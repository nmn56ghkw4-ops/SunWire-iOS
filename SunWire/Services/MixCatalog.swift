import Foundation

/// One familiar recording per artist anchors the theme. Apple supplies the available
/// recordings, previews and artwork. Neither the mix title nor a genre word is a search term.
enum MixCatalog {
    struct Recipe {
        let title: String
        let artists: [String: String]

        init(_ title: String, _ artists: [String: String]) {
            self.title = title
            self.artists = artists
        }
    }

    static let prefix = "mix-vibe-ranked"

    static func isKeywordMix(_ mix: DiscoverPlaylist) -> Bool {
        mix.id.hasPrefix("mix-vibe-") && !mix.id.hasPrefix(prefix + "-")
    }

    /// Favor themes with multiple artists in the library. Cap any one artist's
    /// influence so a single large discography can't dominate the queue.
    static func prioritizedRecipes(artistCounts: [String: Int]) -> [Recipe] {
        var weights: [String: Int] = [:]
        for (artist, count) in artistCounts {
            weights[artistKey(artist), default: 0] += count
        }
        return recipes.shuffled().map { recipe in
            let score = recipe.artists.keys.reduce(0) { score, artist in
                score + min(5, weights[artistKey(artist), default: 0])
            }
            return (recipe, score)
        }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    // Treat featured credits and remasters as the same recording for library exclusion.
    static func recording(_ title: String) -> String {
        guard title.contains(where: { "([–—-".contains($0) }) else { return TrackMatcher.clean(title) }
        let base = title.replacingOccurrences(
            of: #"\s*[\[(–—-]\s*(?:feat\.?|ft\.?|featuring|(?:\d{4}\s+)?remaster(?:ed)?|single version|radio edit)\b.*$"#,
            with: "", options: [.regularExpression, .caseInsensitive])
        return TrackMatcher.clean(base)
    }

    static func artistKey(_ artist: String) -> String {
        let main = artist.localizedCaseInsensitiveContains("feat") || artist.localizedCaseInsensitiveContains(" ft")
            ? artist.replacingOccurrences(of: #"\s+(?:feat\.?|ft\.?|featuring)\s+.*$"#,
                                                with: "", options: [.regularExpression, .caseInsensitive]) : artist
        return TrackMatcher.clean(main.replacingOccurrences(of: "&", with: " and "))
    }

    static func key(title: String, artist: String) -> String {
        recording(title) + "|" + artistKey(artist)
    }

    /// Apple search position is a relevance hint, not a measured stream count.
    /// Put the signature track first when available, retaining catalog order for alternatives.
    static func ranked(_ candidates: [ITunesSearchTrack], artist: String, signature: String? = nil,
                       excluding owned: Set<String>) -> [ITunesSearchTrack] {
        let expected = artistKey(artist)
        guard !expected.isEmpty else { return [] }
        let preferred = signature.map(recording)
        var seen = Set<String>()
        var result: [ITunesSearchTrack] = []
        for track in candidates {
            guard artistKey(track.artistName) == expected,
                  track.previewUrl?.isEmpty == false, track.artworkUrl100?.isEmpty == false else { continue }
            let title = recording(track.trackName)
            guard !title.isEmpty, !owned.contains(title + "|" + expected), !seen.contains(title) else { continue }
            let description = track.trackName + " " + (track.collectionName ?? "")
            guard description.range(of: #"\b(karaoke|tribute to|made famous by|soundalike|sped up|slowed down|re-recorded)\b"#,
                                    options: [.regularExpression, .caseInsensitive]) == nil,
                  track.trackName.range(of: #"[\[(–—-]\s*(?:live\b|.*\bremix\b|demo\b|acoustic\b)"#,
                                        options: [.regularExpression, .caseInsensitive]) == nil else { continue }
            seen.insert(title)
            if title == preferred {
                result.insert(track, at: 0)
            } else {
                result.append(track)
            }
        }
        return result
    }

    /// Start with a familiar pick from each artist, then vary the second pass
    /// within the next few results. The caller takes from the end of each bucket.
    static func bucket(_ ranked: [ITunesSearchTrack]) -> [ITunesSearchTrack] {
        guard let first = ranked.first else { return [] }
        var rest = Array(ranked.dropFirst().prefix(4))
        rest.shuffle()
        return rest + [first]
    }

    static let recipes: [Recipe] = [
        Recipe("Funk, Groove & Soul", [
            "Earth, Wind & Fire": "September", "Kool & The Gang": "Get Down On It",
            "Chic": "Good Times", "Stevie Wonder": "Superstition",
            "The Gap Band": "You Dropped a Bomb on Me", "Parliament": "Flashlight",
            "The Isley Brothers": "It's Your Thing", "James Brown": "Get Up Offa That Thing",
            "Sly & The Family Stone": "Everyday People", "Rick James": "Super Freak",
            "The Brothers Johnson": "Stomp!", "Chaka Khan": "Ain't Nobody"
        ]),
        Recipe("Late Night Alt & Indie", [
            "Arctic Monkeys": "Do I Wanna Know?", "Beach House": "Space Song",
            "The xx": "Intro", "Glass Animals": "Gooey", "Tame Impala": "The Less I Know the Better",
            "Cigarettes After Sex": "Apocalypse", "The Neighbourhood": "Sweater Weather", "M83": "Midnight City"
        ]),
        Recipe("Highway Classic Rock", [
            "Tom Petty": "Free Fallin'", "Eagles": "Take It Easy", "Boston": "More Than a Feeling",
            "Fleetwood Mac": "Go Your Own Way", "Dire Straits": "Sultans of Swing", "Heart": "Barracuda",
            "Journey": "Separate Ways (Worlds Apart)", "The Doobie Brothers": "China Grove"
        ]),
        Recipe("Backroad Country Mix", [
            "Zac Brown Band": "Chicken Fried", "Miranda Lambert": "Kerosene", "Eric Church": "Springsteen",
            "Brooks & Dunn": "Neon Moon", "Alan Jackson": "Chattahoochee", "Luke Combs": "Hurricane",
            "George Strait": "Amarillo by Morning", "Chris Stapleton": "Tennessee Whiskey"
        ]),
        Recipe("2000s Alt & Pop Punk", [
            "Green Day": "American Idiot", "Paramore": "Misery Business", "blink-182": "First Date",
            "Fall Out Boy": "Sugar, We're Goin Down", "Sum 41": "In Too Deep", "Yellowcard": "Ocean Avenue",
            "Jimmy Eat World": "The Middle", "My Chemical Romance": "Helena"
        ]),
        Recipe("Neon Synth & Electro Pop", [
            "CHVRCHES": "The Mother We Share", "Robyn": "Dancing On My Own", "MGMT": "Electric Feel",
            "La Roux": "Bulletproof", "Capital Cities": "Safe and Sound", "Empire of the Sun": "Walking on a Dream",
            "M83": "Midnight City", "Passion Pit": "Take a Walk"
        ]),
        Recipe("90s Alternative Radio", [
            "Nirvana": "Come As You Are", "Pearl Jam": "Alive", "Soundgarden": "Black Hole Sun",
            "The Cranberries": "Zombie", "Stone Temple Pilots": "Plush", "Weezer": "Buddy Holly",
            "The Smashing Pumpkins": "1979", "Alice In Chains": "Would?"
        ]),
        Recipe("Feel-Good Pop Anthems", [
            "Carly Rae Jepsen": "Call Me Maybe", "Bruno Mars": "Treasure", "Dua Lipa": "Levitating",
            "Katy Perry": "Firework", "Kelly Clarkson": "Since U Been Gone", "Taylor Swift": "Shake It Off",
            "WALK THE MOON": "Shut Up and Dance", "Natasha Bedingfield": "Unwritten"
        ]),
        Recipe("Windows Down Drive", [
            "Tom Petty and the Heartbreakers": "American Girl", "Sheryl Crow": "Soak Up the Sun",
            "BLocalValue09X Adams": "Summer of '69", "The Cars": "Just What I Needed", "Third Eye Blind": "Semi-Charmed Life",
            "Bruce Springsteen": "Born to Run", "The Killers": "When You Were Young", "Train": "Drops of Jupiter"
        ]),
        Recipe("Acoustic & Coffeehouse", [
            "Jack Johnson": "Better Together", "Norah Jones": "Don't Know Why", "Jason Mraz": "I'm Yours",
            "Colbie Caillat": "Bubbly", "Tracy Chapman": "Fast Car", "John Mayer": "Daughters",
            "Amos Lee": "Sweet Pea", "James Taylor": "Fire and Rain"
        ]),
        Recipe("High-Energy Gym Mix", [
            "Eminem": "Lose Yourself", "Linkin Park": "Faint", "Rage Against the Machine": "Bulls on Parade",
            "DMX": "Party Up", "AC/DC": "Thunderstruck", "Fort Minor": "Remember the Name",
            "Foo Fighters": "All My Life", "Run The Jewels": "Legend Has It"
        ]),
        Recipe("80s New Wave & Pop", [
            "Tears for Fears": "Everybody Wants to Rule the World", "Duran Duran": "Hungry Like the Wolf",
            "a-ha": "Take On Me", "New Order": "Blue Monday", "Talking Heads": "Once in a Lifetime",
            "The Cure": "Just Like Heaven", "Blondie": "Call Me", "Depeche Mode": "Personal Jesus"
        ]),
        Recipe("Chill Sunset Blend", [
            "Khruangbin": "Friday Morning", "Petit Biscuit": "Sunset Lover", "ODESZA": "A Moment Apart",
            "Tycho": "Awake", "Washed Out": "Feel It All Around", "Air": "La femme d'argent",
            "Zero 7": "Destiny", "Bonobo": "Kerala"
        ]),
        Recipe("Guitar Riff Vault", [
            "Led Zeppelin": "Black Dog", "AC/DC": "Back In Black", "Black Sabbath": "Paranoid",
            "The White Stripes": "Seven Nation Army", "Van Halen": "Panama", "Guns N' Roses": "Welcome to the Jungle",
            "Deep Purple": "Smoke On the Water", "Queens of the Stone Age": "No One Knows"
        ]),
        Recipe("Golden Era Hip-Hop", [
            "A Tribe Called Quest": "Can I Kick It?", "Nas": "N.Y. State of Mind", "Wu-Tang Clan": "C.R.E.A.M.",
            "The Notorious B.I.G.": "Juicy", "2Pac": "Changes", "Outkast": "Rosa Parks",
            "Public Enemy": "Fight the Power", "Eric B. & Rakim": "Paid in Full"
        ]),
        Recipe("Yacht Rock & Smooth Cuts", [
            "Steely Dan": "Peg", "Toto": "Rosanna", "Christopher Cross": "Sailing", "Michael McDonald": "I Keep Forgettin'",
            "Boz Scaggs": "Lowdown", "Ambrosia": "Biggest Part of Me", "Player": "Baby Come Back", "Pablo Cruise": "Love Will Find a Way"
        ]),
        Recipe("Festival Indie Mix", [
            "The Strokes": "Last Nite", "Phoenix": "1901", "Vampire Weekend": "A-Punk", "The Killers": "Mr. Brightside",
            "Foster the People": "Pumped Up Kicks", "Franz Ferdinand": "Take Me Out", "Two Door Cinema Club": "What You Know",
            "Yeah Yeah Yeahs": "Heads Will Roll"
        ]),
        Recipe("After Hours R&B", [
            "Sade": "No Ordinary Love", "Frank Ocean": "Pink + White", "SZA": "Snooze", "D'Angelo": "Brown Sugar",
            "Erykah Badu": "On & On", "Maxwell": "Ascension (Don't Ever Wonder)", "Miguel": "Adorn", "Aaliyah": "Rock the Boat"
        ]),
        Recipe("Americana & Roots", [
            "Jason Isbell": "Cover Me Up", "Brandi Carlile": "The Story", "John Prine": "Angel from Montgomery",
            "Tyler Childers": "Feathered Indians", "Sturgill Simpson": "Turtles All the Way Down", "Wilco": "California Stars",
            "The Avett Brothers": "I and Love and You", "The Band": "The Weight"
        ]),
        Recipe("Midnight Synthwave", [
            "Kavinsky": "Nightcall", "The Midnight": "Sunset", "Gunship": "Tech Noir", "FM-84": "Running in the Night",
            "Timecop1983": "On the Run", "College": "A Real Hero", "Carpenter Brut": "Turbo Killer", "HOME": "Resonance"
        ]),
        Recipe("Throwback 2010s Mix", [
            "Lorde": "Royals", "Adele": "Rolling in the Deep", "Avicii": "Wake Me Up", "Gotye": "Somebody That I Used to Know",
            "Rihanna": "We Found Love", "fun.": "We Are Young", "OneRepublic": "Counting Stars", "Kesha": "Die Young"
        ]),
        Recipe("Prog & Psych Rock", [
            "Pink Floyd": "Time", "Rush": "Tom Sawyer", "Yes": "Roundabout", "Genesis": "Firth of Fifth",
            "King Crimson": "21st Century Schizoid Man", "Jethro Tull": "Aqualung", "The Moody Blues": "Nights in White Satin",
            "The Doors": "Riders on the Storm"
        ]),
        Recipe("Rainy Day Acoustic", [
            "Bon Iver": "Skinny Love", "Iron & Wine": "Naked As We Came", "Nick Drake": "Pink Moon",
            "The Paper Kites": "Bloom", "José González": "Heartbeats", "Fleet Foxes": "White Winter Hymnal",
            "Damien Rice": "The Blower's Daughter", "Sufjan Stevens": "Mystery of Love"
        ]),
        Recipe("Weekend Party Mix", [
            "Daft Punk": "One More Time", "Lady Gaga": "Just Dance", "Usher": "Yeah!", "Outkast": "Hey Ya!",
            "Whitney Houston": "I Wanna Dance with Somebody", "Beyoncé": "Crazy in Love", "ABBA": "Dancing Queen",
            "The Black Eyed Peas": "I Gotta Feeling"
        ]),
        Recipe("Southern Rock Classics", [
            "Lynyrd Skynyrd": "Sweet Home Alabama", "The Allman Brothers Band": "Ramblin' Man", "ZZ Top": "La Grange",
            "The Marshall Tucker Band": "Can't You See", "The Black Crowes": "Hard to Handle", "Molly Hatchet": "Flirtin' with Disaster",
            "The Outlaws": "Green Grass and High Tides", "38 Special": "Hold On Loosely"
        ]),
        Recipe("Britpop & UK Indie", [
            "Oasis": "Wonderwall", "Blur": "Song 2", "Pulp": "Common People", "The Verve": "Bitter Sweet Symphony",
            "Supergrass": "Alright", "The Stone Roses": "I Wanna Be Adored", "Suede": "Beautiful Ones", "The Kooks": "Naive"
        ]),
        Recipe("Power Ballads & Anthems", [
            "Journey": "Faithfully", "Heart": "Alone", "Bon Jovi": "Always", "Aerosmith": "Dream On",
            "Poison": "Every Rose Has Its Thorn", "Foreigner": "I Want to Know What Love Is",
            "REO Speedwagon": "Can't Fight This Feeling", "Scorpions": "Still Loving You"
        ]),
        Recipe("Coffee & Vinyl Morning", [
            "Bill Withers": "Lovely Day", "Al Green": "Let's Stay Together", "Marvin Gaye": "What's Going On",
            "Carole King": "It's Too Late", "Otis Redding": "(Sittin' On) The Dock of the Bay",
            "Nina Simone": "Feeling Good", "Van Morrison": "Into the Mystic", "Aretha Franklin": "I Say a Little Prayer"
        ]),
        Recipe("Pop Rock Essentials", [
            "The Goo Goo Dolls": "Iris", "Matchbox Twenty": "3AM", "Maroon 5": "This Love", "The Fray": "How to Save a Life",
            "Coldplay": "Clocks", "Lifehouse": "Hanging By a Moment", "The Script": "Breakeven", "Train": "Hey, Soul Sister"
        ]),
        Recipe("Deep Focus Instrumental", [
            "Explosions in the Sky": "Your Hand in Mine", "Max Richter": "On the Nature of Daylight", "Tycho": "A Walk",
            "Ludovico Einaudi": "Nuvole Bianche", "Ólafur Arnalds": "Near Light", "Nils Frahm": "Says",
            "Brian Eno": "An Ending (Ascent)", "Yiruma": "River Flows in You"
        ])
    ]
}
