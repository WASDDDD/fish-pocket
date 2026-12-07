import Foundation

/// One native command's outcome, recorded beside the tool call that ran it
/// (`plugin:ios-native/device`, engine/plugins/ios-native/cli.mjs): a card for what it did
/// (`card`, engine/plugins/ios-native/cards.mjs) or a refusal the user can answer (`refused`).
/// A record of the app's own: the model never reads it.
struct DeviceOutcome: Hashable {
    static let record = "plugin:ios-native/device"

    /// The native capability (`calendar`, `transcribe`…), as `NativeCapability.id`.
    let capability: String
    let action: String?
    private(set) var card: JSON
    /// `off`, `denied`, `restricted`, `insufficient` or `read-only`.
    let refused: String?

    init?(_ data: JSON) {
        guard let capability = data["capability"].string, !data["card"].isNull || data["refused"].string != nil else { return nil }
        self.capability = capability
        action = data["action"].string
        card = data["card"]
        refused = data["refused"].string
    }

    /// A route card with its ends named after points earlier cards showed. A route takes only
    /// coordinates, so on its own it has nothing to call its ends but numbers. The model passes back
    /// coordinates it read, rounded, so the nearest point within a few tens of metres counts; on a tie
    /// the later one. An end that matches nothing stays unnamed.
    func namingRouteEnds(after known: [NamedPoint]) -> DeviceOutcome {
        guard card["kind"].string == "route", !known.isEmpty, case .object(var fields) = card else { return self }
        for end in ["from", "to"] {
            guard case .object(var point)? = fields[end],
                  let latitude = point["latitude"]?.double, let longitude = point["longitude"]?.double else { continue }
            var best: (point: NamedPoint, metres: Double)?
            for candidate in known {
                let metres = candidate.metres(to: latitude, longitude)
                if metres <= 30, metres <= best?.metres ?? .infinity { best = (candidate, metres) }
            }
            guard let match = best?.point else { continue }
            if let name = match.name { point["name"] = .string(name) } else { point["here"] = .bool(true) }
            fields[end] = .object(point)
        }
        var named = self
        named.card = .object(fields)
        return named
    }

    /// A card that shows a list (`events`, `reminders`, `alarms`, `places`), as against one thing.
    var isList: Bool { card["kind"].string.map { !card[$0].array.isEmpty } ?? false }
    /// A card for something it changed: an event added, a reminder done, an alarm set.
    var isWrite: Bool { refused == nil && card["action"].string != nil }
    /// A service the agent asked the user to connect (`connectors connect`), not a capability's card.
    var isConnectorOffer: Bool { refused == nil && card["kind"].string == "connector" }

    /// Which outcomes of a turn not to draw, as `key(callId, index)`, the turn's calls in order:
    /// - a refusal that a later outcome of the same capability made moot (the agent ran it again,
    ///   or ran it once the user had switched it on). Only the last one keeps its card.
    /// - a list from a capability that also changed something in the turn. It was the agent
    ///   looking before or checking after; the card for the change is what the user asked for,
    ///   and the list beside it only shows the same thing again.
    /// - a service the agent asked to connect again later in the turn: one card for it is enough.
    static func hidden(in turn: [(callId: String, outcomes: [DeviceOutcome])]) -> Set<String> {
        var lastRefusal: [String: String] = [:]
        var lastOffer: [String: String] = [:]
        var lists: [String: [String]] = [:]
        var wrote: Set<String> = []
        var hidden: Set<String> = []
        for (callId, outcomes) in turn {
            for (index, outcome) in outcomes.enumerated() {
                let key = key(callId, index)
                if outcome.isConnectorOffer {
                    if let earlier = lastOffer.updateValue(key, forKey: outcome.card["id"].string ?? "") { hidden.insert(earlier) }
                    continue
                }
                if let earlier = lastRefusal.removeValue(forKey: outcome.capability) { hidden.insert(earlier) }
                if outcome.refused != nil { lastRefusal[outcome.capability] = key }
                if outcome.isList { lists[outcome.capability, default: []].append(key) }
                if outcome.isWrite { wrote.insert(outcome.capability) }
            }
        }
        for capability in wrote { hidden.formUnion(lists[capability] ?? []) }
        return hidden
    }

    static func key(_ callId: String, _ index: Int) -> String { "\(callId)#\(index)" }

    /// The refusal cards a turn draws, in its order: the ones `hidden` leaves in.
    static func refusals(in turn: [(callId: String, outcomes: [DeviceOutcome])], hidden: Set<String>) -> [DeviceRefusal] {
        turn.flatMap { callId, outcomes in
            outcomes.enumerated().compactMap { index, outcome in
                let key = key(callId, index)
                guard let kind = outcome.refused, !hidden.contains(key) else { return nil }
                return DeviceRefusal(key: key, capability: outcome.capability, kind: kind)
            }
        }
    }
}

/// A refusal card in a turn: which outcome it is (`DeviceOutcome.key`) and what it is about.
struct DeviceRefusal: Hashable {
    let key: String
    let capability: String
    /// As `DeviceOutcome.refused`.
    let kind: String
    /// What fixes it is the capability's write setting, not switching it on.
    var writable: Bool { kind == "read-only" }
}

/// The 「继续」 of a turn whose agent was refused more than one capability. The user may fix
/// several before going on, so one 「继续」 speaks for all that are fixed and the agent tries each
/// again: the last fixed card offers it, the others fixed are a line saying so.
struct DeviceContinue: Equatable {
    /// The card that offers it.
    let host: String
    /// Capabilities switched on, in the turn's order.
    let switchedOn: [String]
    /// Capabilities that may change things now.
    let writable: [String]

    /// Nil while none of the turn's refusals is fixed.
    init?(_ refusals: [DeviceRefusal], fixed: (DeviceRefusal) -> Bool) {
        let ready = refusals.filter(fixed)
        guard let last = ready.last else { return nil }
        host = last.key
        switchedOn = ready.filter { !$0.writable }.map(\.capability)
        writable = ready.filter(\.writable).map(\.capability)
    }
}

/// A point a card showed with a name: a place a search found, or where the phone was (`name` nil).
struct NamedPoint: Hashable {
    let latitude: Double
    let longitude: Double
    let name: String?

    /// The points one card shows.
    static func points(in card: JSON) -> [NamedPoint] {
        switch card["kind"].string {
        case "places":
            // `others`: the results past the ones the card draws, kept for naming routes.
            return (card["places"].array + card["others"].array).compactMap { place in
                guard let latitude = place["latitude"].double, let longitude = place["longitude"].double,
                      let name = place["name"].string, !name.isEmpty else { return nil }
                return NamedPoint(latitude: latitude, longitude: longitude, name: name)
            }
        case "here":
            guard let latitude = card["latitude"].double, let longitude = card["longitude"].double else { return [] }
            return [NamedPoint(latitude: latitude, longitude: longitude, name: nil)]
        default:
            return []
        }
    }

    /// Close enough for a few tens of metres.
    func metres(to otherLatitude: Double, _ otherLongitude: Double) -> Double {
        let perDegree = 111_320.0
        let north = (otherLatitude - latitude) * perDegree
        let east = (otherLongitude - longitude) * perDegree * cos(latitude * .pi / 180)
        return (north * north + east * east).squareRoot()
    }
}
