import Foundation

/// A race as it is run, shot by shot: its timing points, and each athlete's passings and shootings.
///
/// The server sends it over a WebSocket (`ServerClient.liveRace(raceID:)`) as `server/src/liveRace.ts`
/// builds it, checked against the shared `live-race.json` fixture: times in milliseconds, optional
/// fields absent rather than null.
public struct LiveRace: Decodable, Hashable, Sendable {
    /// The points where the athletes are timed, in race order.
    public var points: [Point]
    /// In the order the server first knew them.
    public var athletes: [Athlete]
    /// When the race last changed, `nil` before it does: its messages give it.
    public var updatedAt: Date? = nil

    public init(points: [Point] = [], athletes: [Athlete] = [], updatedAt: Date? = nil) {
        self.points = points
        self.athletes = athletes
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case points, athletes
    }

    /// The server also tells a point's shooting: the app names shootings by their order in the
    /// whole race instead (`LiveRace.number(of:)`).
    public struct Point: Decodable, Hashable, Sendable, Identifiable {
        /// Its code in the source that times the race, unique in the race.
        public let id: String
        public let kind: Kind
        /// Its distance from the start, in kilometres: in a relay, from the start of its leg.
        public let km: Double?
        /// The relay leg it belongs to, from 1; `nil` outside a relay.
        public var leg: Int? = nil

        public enum Kind: String, Codable, Sendable {
            /// An intermediate on the course.
            case split
            /// The way out of a shooting.
            case shooting
            case finish
        }

        init(id: String, kind: Kind, km: Double? = nil, leg: Int? = nil) {
            self.id = id
            self.kind = kind
            self.km = km
            self.leg = leg
        }
    }

    public struct Athlete: Decodable, Hashable, Sendable, Identifiable {
        public var id: String { bib }

        /// Unique in the race: a relay team's, or a leg's ("3-2").
        public let bib: String
        public let athleteID: String?
        /// Family name first, as the IBU writes it ("MARTIN Lou"), or a relay team's nation.
        public let name: String
        public let shortName: String?
        public let nation: String?
        /// When the athlete starts, for an interval start.
        public let start: Date?
        /// Why the athlete is out of the race: DNF, DNS, DSQ, LAP…
        public let irm: String?
        /// When the server first knew the athlete out of the race, which no source dates: it never
        /// changes after, whether `irm` changes or a ruling clears it. Without `irm`, it means nothing;
        /// absent from a race the server kept before it dated them (server/src/liveRace.ts).
        public let outAt: Date?
        /// The points passed, in race order.
        public let passings: [Passing]
        /// The shootings begun, in order: the last one is still under way unless `done`.
        public let shootings: [Shooting]

        init(
            bib: String, athleteID: String?, name: String, shortName: String?, nation: String?, start: Date?,
            irm: String? = nil, outAt: Date? = nil, passings: [Passing], shootings: [Shooting]
        ) {
            self.bib = bib
            self.athleteID = athleteID
            self.name = name
            self.shortName = shortName
            self.nation = nation
            self.start = start
            self.irm = irm
            self.outAt = outAt
            self.passings = passings
            self.shootings = shootings
        }

        private enum CodingKeys: String, CodingKey {
            case bib
            case athleteID = "ibuId"
            case name, shortName, nation, start, irm, outAt, passings, shootings
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            bib = try c.decode(String.self, forKey: .bib)
            athleteID = try c.decodeIfPresent(String.self, forKey: .athleteID)
            name = try c.decode(String.self, forKey: .name)
            shortName = try c.decodeIfPresent(String.self, forKey: .shortName)
            nation = try c.decodeIfPresent(String.self, forKey: .nation)
            start = try c.decodeIfPresent(Int64.self, forKey: .start).map(Date.init(millisecondsSince1970:))
            irm = try c.decodeIfPresent(String.self, forKey: .irm)
            outAt = try c.decodeIfPresent(Int64.self, forKey: .outAt).map(Date.init(millisecondsSince1970:))
            passings = try c.decode([Passing].self, forKey: .passings)
            shootings = try c.decode([Shooting].self, forKey: .shootings)
        }
    }

    public struct Passing: Decodable, Hashable, Sendable {
        /// A `Point`'s `id`.
        public let point: String
        /// The race time at the point.
        public let time: Duration
        /// The rank at the point.
        public let rank: Int
        /// The gap to the first at the point.
        public let behind: Duration

        init(point: String, time: Duration, rank: Int, behind: Duration) {
            self.point = point
            self.time = time
            self.rank = rank
            self.behind = behind
        }

        private enum CodingKeys: String, CodingKey {
            case point, time, rank, behind
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            point = try c.decode(String.self, forKey: .point)
            time = .milliseconds(try c.decode(Int64.self, forKey: .time))
            rank = try c.decode(Int.self, forKey: .rank)
            behind = .milliseconds(try c.decode(Int64.self, forKey: .behind))
        }
    }

    /// Encodable too, for the Live Activity that shows one (`RaceLiveState.RangeExit`), whose
    /// `content-state` the server sends without the times on the range.
    public struct Shooting: Codable, Hashable, Sendable {
        public let lane: Int?
        /// Each shot, spare rounds included, in order: `true` for a hit. `nil` when only the totals are known.
        public let shots: [Bool]?
        /// The five targets from left to right, `true` once hit. `nil` when only the totals are known.
        public let targets: [Bool]?
        /// The targets left standing, each a penalty: final once `done`.
        public let penalties: Int
        /// The spare rounds used, in a relay.
        public let spares: Int?
        /// Whether the athlete has left the range.
        public let done: Bool
        /// When the athlete reached the range, if the IBU's live feed tells: the results don't.
        public let arrival: Date?
        /// When the athlete left the range, if the IBU's live feed tells: `nil` until then.
        public let departure: Date?

        init(
            lane: Int? = nil, shots: [Bool]? = nil, targets: [Bool]? = nil, penalties: Int, spares: Int? = nil,
            done: Bool, arrival: Date? = nil, departure: Date? = nil
        ) {
            self.lane = lane
            self.shots = shots
            self.targets = targets
            self.penalties = penalties
            self.spares = spares
            self.done = done
            self.arrival = arrival
            self.departure = departure
        }

        private enum CodingKeys: String, CodingKey {
            case lane, shots, targets, penalties, spares, done, arrival, departure
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lane = try c.decodeIfPresent(Int.self, forKey: .lane)
            shots = try c.decodeIfPresent([Bool].self, forKey: .shots)
            targets = try c.decodeIfPresent([Bool].self, forKey: .targets)
            penalties = try c.decode(Int.self, forKey: .penalties)
            spares = try c.decodeIfPresent(Int.self, forKey: .spares)
            done = try c.decode(Bool.self, forKey: .done)
            arrival = try c.decodeIfPresent(Int64.self, forKey: .arrival).map(Date.init(millisecondsSince1970:))
            departure = try c.decodeIfPresent(Int64.self, forKey: .departure).map(Date.init(millisecondsSince1970:))
        }

        /// As the server writes it, the times in milliseconds since 1970, for `init(from:)` to read
        /// back whatever the coder's date strategy, as ActivityKit's.
        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(lane, forKey: .lane)
            try c.encodeIfPresent(shots, forKey: .shots)
            try c.encodeIfPresent(targets, forKey: .targets)
            try c.encode(penalties, forKey: .penalties)
            try c.encodeIfPresent(spares, forKey: .spares)
            try c.encode(done, forKey: .done)
            try c.encodeIfPresent(arrival?.millisecondsSince1970, forKey: .arrival)
            try c.encodeIfPresent(departure?.millisecondsSince1970, forKey: .departure)
        }
    }
}

/// What the server sends about a race as it is run.
public enum LiveMessage: Decodable, Equatable, Sendable {
    /// The whole race: when the connection opens, and whenever its points change.
    case race(LiveRace)
    /// Only the athletes that changed, each whole, at `updatedAt`.
    case athletes([LiveRace.Athlete], updatedAt: Date)

    private enum CodingKeys: String, CodingKey {
        case type, race, athletes, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "race":
            var race = try c.decode(LiveRace.self, forKey: .race)
            race.updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt).map(
                Date.init(millisecondsSince1970:))
            self = .race(race)
        case "athletes":
            self = .athletes(
                try c.decode([LiveRace.Athlete].self, forKey: .athletes),
                updatedAt: Date(millisecondsSince1970: try c.decode(Int64.self, forKey: .updatedAt)))
        case let type:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown message \(type)")
        }
    }
}

extension LiveRace {
    /// The race once `message` is received: a whole race replaces it; athletes replace theirs, by
    /// bib, and the ones it didn't know follow the others.
    public mutating func apply(_ message: LiveMessage) {
        switch message {
        case .race(let race):
            self = race
        case .athletes(let changed, let updatedAt):
            for athlete in changed {
                if let index = athletes.firstIndex(where: { $0.bib == athlete.bib }) {
                    athletes[index] = athlete
                } else {
                    athletes.append(athlete)
                }
            }
            self.updatedAt = updatedAt
        }
    }
}

extension LiveRace.Athlete {
    /// The athlete with what the race tells of them replaced: who they are and their start kept.
    func replacing(
        irm: String?, outAt: Date?, passings: [LiveRace.Passing], shootings: [LiveRace.Shooting]
    ) -> Self {
        Self(
            bib: bib, athleteID: athleteID, name: name, shortName: shortName, nation: nation, start: start, irm: irm,
            outAt: outAt, passings: passings, shootings: shootings)
    }
}

extension Duration {
    /// A race time or a gap as the IBU writes it, "23:15.6", "1:07:49.9", "+1:20.1", to the
    /// millisecond; `nil` for anything else, as `parseRaceTime` in server/src/liveRace.ts reads it.
    init?(raceTime text: String) {
        guard let match = text.wholeMatch(of: /\+?(?:(?:(\d+):)?(\d+):)?(\d+(?:\.\d+)?)/),
            let seconds = Double(match.output.3)
        else { return nil }
        let hours = match.output.1.flatMap { Double($0) } ?? 0
        let minutes = match.output.2.flatMap { Double($0) } ?? 0
        self = .milliseconds(Int64((((hours * 60 + minutes) * 60 + seconds) * 1_000).rounded()))
    }

    /// To the millisecond, as the server gives race times.
    var milliseconds: Int64 {
        components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000
    }
}

extension Date {
    /// A time the server gives in milliseconds since 1970, like JavaScript's `Date.now()`.
    init(millisecondsSince1970 milliseconds: Int64) {
        self.init(timeIntervalSince1970: TimeInterval(milliseconds) / 1_000)
    }

    /// The time as the server gives it, to the nearest millisecond.
    var millisecondsSince1970: Int64 {
        Int64((timeIntervalSince1970 * 1_000).rounded())
    }
}
