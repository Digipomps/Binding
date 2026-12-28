// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import CellBase
import Foundation

/// What the owner is in the middle of on «Stedene mine». Never saved.
nonisolated struct MyPlacesDraft: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case none, new, correct, permission
        case edit(id: String)
        case delete(id: String)
    }
    var mode = Mode.none
    var name = ""
    var radius: Double = 200
    /// When editing: keep the area, or move it to where the phone is.
    var moveHere = false
    var problem: String?
    var busy = false
}

/// The approved pictures of 2026-12-28 as state for the approved skeleton.
/// Holds names and sizes; there is no way to get a coordinate out of here.
nonisolated struct MyPlacesSurface {
    static let endpoint = "cell:///MyPlaces"
    static let actions: Set<String> = ["new", "edit", "where", "radius", "save", "cancel", "askDelete", "delete", "correct", "set",
                                       "pause", "resume", "askPermission", "later", "openSettings", "trialMark", "trialShare"]

    var places: HavenPlaces
    var permission: HavenPlacePermission
    var trial: HavenPlaceTrial?
    var draft: MyPlacesDraft
    var isLoaded = true
    var saveFailed = false
    var now: Date
    var timeZone = TimeZone.current

    /// The skeleton of the approved pictures. Only `subscribeFeed` is added, which the native decoder requires.
    static func configuration(bundle: Bundle = .main) -> CellConfiguration? {
        guard let url = bundle.url(forResource: "MyPlaces.cellconfiguration", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CellConfiguration.self, from: data)
    }

    // MARK: - State

    func state() -> Object {
        var state = Object()
        // True for the trial: there is no code yet that sends the place anywhere.
        state["intro"] = .string("Kartpunktene blir på denne telefonen. I prøveperioden sender HAVEN ikke stedene dine noe sted.")
        state["activeTab"] = .string("places")
        state["tabs"] = .list([.object(["id": .string("places"), "title": .string("Steder")])])
        state["status"] = .list([status])
        state["forms"] = .list(form.map { [$0] } ?? [])
        var groups: [ValueType] = []
        if let trialCard { groups.append(Self.group("Prøven, bare i prøveperioden", [trialCard])) }
        if !places.places.isEmpty {
            groups.append(Self.group("\(places.places.count) av \(HavenPlaces.maximumPlaces) steder", places.places.map(card)))
        }
        state["groups"] = .list(groups)
        let canAdd = isLoaded && form == nil && !places.places.isEmpty
        state["footers"] = .list(canAdd ? [Self.button("Nytt sted", "new", .main)] : [])
        state["draft"] = .object(["name": .string(draft.name)])
        return state
    }

    private var status: ValueType {
        if !isLoaded {
            return Self.status("Stedene er låst", "Lås opp telefonen og åpne HAVEN igjen.", [], .warning)
        }
        if saveFailed {
            return Self.status("Stedene ble ikke lagret", "Telefonen fikk ikke lagret siste endring. Sjekk om det er ledig plass, og prøv igjen.", [], .warning)
        }
        if draft.mode == .correct {
            var choices = places.places.map { Self.button($0.name, "set", extra: ["place": .string($0.id)]) }
            choices.append(Self.button("Et annet sted", "set", extra: ["value": .string("other")]))
            choices.append(Self.button("Vil ikke si", "set", extra: ["value": .string("unknown")]))
            choices.append(Self.button("Avbryt", "cancel"))
            return Self.status("Hvor er du?", "Svaret ditt gjelder til telefonen merker neste gang du kommer eller går.", choices, .info)
        }
        if places.places.isEmpty {
            return Self.status("Ingen steder ennå", "Gi et sted navn, så merker telefonen når du kommer og går. iPhone følger med for oss, så HAVEN bruker ikke løpende GPS.",
                               form == nil ? [Self.button("Lag det første stedet", "new", .main)] : [], .info)
        }
        if draft.mode == .permission || permission == .notAsked {
            return Self.status("La telefonen følge med for deg",
                "For å merke at du kommer og går mens HAVEN er lukket, må svaret til iPhone til slutt være «Alltid». iPhone kan spørre to ganger.\n\nSier du nei, virker stedene bare mens HAVEN er åpen. Du kan ombestemme deg i Innstillinger.",
                [Self.button("Fortsett", "askPermission", .main), Self.button("Ikke nå", "later")], .info)
        }
        if places.paused {
            return Self.status("Satt på pause", "Telefonen følger ikke med, og HAVEN vet ikke hvor du er. Stedene dine er beholdt.",
                               [Self.button("Fortsett å følge med", "resume", .main)], .paused)
        }
        return known
    }

    private var known: ValueType {
        let actions = [Self.button("Stemmer ikke", "correct"), Self.button("Sett på pause", "pause")]
        let current = places.effective(at: now)
        if current == .unknown || permission == .denied || permission == .imprecise {
            let settings = Self.button("Åpne Innstillinger", "openSettings", .main), say = Self.button("Si hvor jeg er", "correct")
            switch permission {
            case .denied:
                if current != .unknown { break }
                return Self.status("HAVEN vet ikke hvor du er", "Telefonen har ikke lenger lov til å følge med. Regler med sted gjør ingenting før det er rettet.", [settings, say], .warning)
            case .imprecise:
                if current != .unknown { break }
                return Self.status("HAVEN vet ikke hvor du er", "«Nøyaktig posisjon» er av for HAVEN. Da følger ikke iPhone med på steder.", [settings, say], .warning)
            case .whileOpen:
                return Self.status("HAVEN vet ikke hvor du er", "Telefonen har ikke lov til å følge med når HAVEN er lukket. Den svarer kanskje om litt mens HAVEN er åpen.", [settings, say], .warning)
            case .unsupported:
                return Self.status("HAVEN vet ikke hvor du er", "Denne enheten kan ikke følge med på steder. Det gjør iPhone.", [say], .warning)
            case .always, .notAsked:
                return Self.status("HAVEN vet ikke hvor du er", "Telefonen har ikke svart ennå, eller det er mer enn et døgn siden sist.", [say], .warning)
            }
        }
        let who = places.source == .owner ? "Du sa det selv." : "Telefonen merket det selv."
        let since = places.changedAt.map { "Siden \(clock($0)). " } ?? ""
        switch current {
        case let .at(id):
            let name = places.place(id)?.name ?? ""
            let title = name.lowercased() == "hjemme" ? "Du er hjemme" : "Du er her: \(name)"
            return Self.status(title, since + who, actions, .good)
        case .elsewhere:
            return Self.status("Du er et annet sted", "Ikke på noen av stedene dine. " + since + who, actions, .good)
        case .unknown:
            return Self.status("HAVEN vet ikke hvor du er", "Telefonen har ikke svart ennå.", actions, .warning)
        }
    }

    private var form: ValueType? {
        let isNew: Bool
        switch draft.mode {
        case .new: isNew = true
        case .edit: isNew = false
        default: return nil
        }
        let here = "Her jeg er nå", same = "Samme sted som før"
        // «Velg på kart» waits for its own approved picture.
        let whereChoices = isNew ? Self.choices("where", [here], selected: here) : Self.choices("where", [same, here], selected: draft.moveHere ? here : same)
        var form = Object()
        form["title"] = .string(isNew ? "Nytt sted" : "Endre stedet")
        form["fields"] = .list([.object(["title": .string("Hva kaller du stedet?")])])
        form["questions"] = .list([
            .object(["title": .string("Hvor er det?"), "choices": .list(whereChoices), "note": .string("Vær på stedet når du lagrer. Telefonen måler én gang, og bare da.")]),
            .object(["title": .string("Hvor stort er området?"), "choices": .list(Self.choices("radius", HavenPlaces.radii.map(Self.size), selected: Self.size(draft.radius))),
                     "note": .string(draft.problem ?? "Et større område merkes sikrere. 200 meter passer for de fleste steder.")])
        ])
        form["actions"] = .list(draft.busy ? [Self.button("Finner stedet …", "cancel")]
            : [Self.button("Lagre stedet", "save", .main), Self.button("Avbryt", "cancel")])
        return .object(form)
    }

    private func card(_ place: HavenPlace) -> ValueType {
        if draft.mode == .delete(id: place.id) {
            return Self.card("Slette \(place.name)?", "Stedet og kartpunktet blir borte for godt.",
                             [Self.button("Ja, slett", "delete", .kill), Self.button("Behold", "cancel")], background: "#fdeeec")
        }
        let id: Object = ["place": .string(place.id)]
        return Self.card(place.name, "Område på \(Int(place.radius)) meter", [Self.button("Endre", "edit", extra: id), Self.button("Slett", "askDelete", .delete, extra: id)])
    }

    private var trialCard: ValueType? {
        guard let trial, isLoaded, !places.places.isEmpty else { return nil }
        let crossings = trial.crossings
        var body = "Trykk når du går inn eller ut, så ser vi hvor lang tid telefonen bruker på å merke det. Loggen ligger bare på telefonen og har klokkeslett og stedsnavn, ikke kartpunkter."
        if let last = crossings.last {
            let what = last.arrived ? "Kom" : "Dro"
            let place = last.place.map { (last.arrived ? " til " : " fra ") + $0 } ?? ""
            let noticed = last.noticedAt.map { "telefonen merket det \(clock($0))" } ?? "telefonen har ikke merket det ennå"
            body += "\n\nSist: \(what)\(place). Du trykket \(clock(last.markedAt)), \(noticed)."
        }
        let score = trial.score(at: now)
        if score.judged > 0 { body += "\n\nMerket innen 10 minutter: \(score.inTime) av \(score.judged)." }
        return Self.card("\(crossings.count) av \(HavenPlaceTrial.goal) passeringer", body, [
            Self.button("Jeg kom nå", "trialMark", .main, extra: ["value": .string("arrived")]),
            Self.button("Jeg dro nå", "trialMark", extra: ["value": .string("left")]),
            Self.button("Del loggen", "trialShare")
        ])
    }

    private func clock(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let format = DateFormatter()
        format.locale = Locale(identifier: "nb_NO")
        format.timeZone = timeZone
        format.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "'kl.' HH.mm" : "d. MMMM 'kl.' HH.mm"
        return format.string(from: date)
    }

    // MARK: - Pieces

    private enum Tone { case good, info, warning, paused }
    private enum Look { case plain, main, delete, kill }

    static func size(_ radius: Double) -> String { "\(Int(radius)) m" }

    private static func status(_ title: String, _ body: String, _ actions: [ValueType], _ tone: Tone) -> ValueType {
        let colors: (String, String)
        switch tone {
        case .good: colors = ("#0f6b4c", "#e8f5ee")
        case .info: colors = ("#17212b", "#eaf1f8")
        case .warning: colors = ("#7a4b00", "#fff4dc")
        case .paused: colors = ("#17212b", "#e9edf2")
        }
        return .object(["title": .string(title), "body": .string(body), "actions": .list(actions), "tone": .string(colors.0), "bg": .string(colors.1)])
    }

    private static func group(_ title: String, _ items: [ValueType]) -> ValueType { .object(["title": .string(title), "items": .list(items)]) }

    private static func card(_ title: String, _ body: String, _ actions: [ValueType], background: String = "#FFFFFF") -> ValueType {
        .object(["title": .string(title), "body": .string(body), "actions": .list(actions), "bg": .string(background)])
    }

    private static func button(_ label: String, _ action: String, _ look: Look = .plain, extra: Object = [:]) -> ValueType {
        let colors: (String, String)
        switch look {
        case .plain: colors = ("#FFFFFF", "#0f4c81")
        case .main: colors = ("#0f4c81", "#FFFFFF")
        case .delete: colors = ("#FFFFFF", "#a3261b")
        case .kill: colors = ("#a3261b", "#FFFFFF")
        }
        var payload = extra
        payload["do"] = .string(action)
        return .object(["label": .string(label), "payload": .object(payload), "bg": .string(colors.0), "fg": .string(colors.1)])
    }

    private static func choices(_ action: String, _ options: [String], selected: String) -> [ValueType] {
        options.map { button($0, action, $0 == selected ? .main : .plain, extra: ["value": .string($0)]) }
    }
}
