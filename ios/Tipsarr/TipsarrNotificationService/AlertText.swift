import Foundation

/// The parts of `GET /requests/{id}` an alert shows.
struct RequestDetails: Decodable {
    struct Person: Decodable { var name: String }

    var title: String
    var posterPath: String?
    var seasons: [Int]?
    var requestedBy: Person?
    var declineReason: String?
}

/// The parts of `GET /issues/{id}` an alert shows.
struct IssueDetails: Decodable {
    struct Person: Decodable { var name: String }
    struct Comment: Decodable {
        var user: Person
        var createdAt: Int64
    }

    var title: String
    var posterPath: String?
    var season: Int?
    var episode: Int?
    var createdBy: Person?
    var resolvedBy: Person?
    var comments: [Comment]?
}

/// Words an alert, in the language the app registered with. Android's `AlertText` says the same.
struct AlertText {
    private let bundle: Bundle

    init(language: String?) {
        let path = language.flatMap { Bundle.main.path(forResource: $0, ofType: "lproj") }
        bundle = path.flatMap { Bundle(path: $0) } ?? .main
    }

    /// nil for an event this version does not know: the push's own title stays.
    func title(_ event: String) -> String? {
        let key = "push.\(event)"
        let text = bundle.localizedString(forKey: key, value: nil, table: nil)
        return text == key ? nil : text
    }

    func body(_ event: String, _ request: RequestDetails) -> String {
        let subject = with(detail: seasons(request.seasons ?? []), request.title)
        if event == "request.created", let name = request.requestedBy?.name, !name.isEmpty {
            return string("m.push.requested", name, subject)
        }
        if event == "request.declined", let reason = request.declineReason, !reason.isEmpty {
            return string("m.push.declined_reason", subject, reason)
        }
        return subject
    }

    func body(_ event: String, _ issue: IssueDetails) -> String {
        let subject = with(detail: place(season: issue.season, episode: issue.episode), issue.title)
        let (key, person): (String, String?) = switch event {
        case "issue.created": ("m.push.issue_reported", issue.createdBy?.name)
        case "issue.comment": ("m.push.issue_commented", issue.comments?.max { $0.createdAt < $1.createdAt }?.user.name)
        case "issue.resolved": ("m.push.issue_resolved", issue.resolvedBy?.name)
        default: ("", nil)
        }
        guard let person, !person.isEmpty else { return subject }
        return string(key, person, subject)
    }

    // MARK: Parts

    private func with(detail: String?, _ title: String) -> String {
        detail.map { string("m.push.with_detail", title, $0) } ?? title
    }

    private func place(season: Int?, episode: Int?) -> String? {
        guard let season, season > 0 else { return nil }
        guard let episode, episode > 0 else { return seasons([season]) }
        return string("issue.s_e", String(season), String(episode))
    }

    /// "Season 2" / "Seasons 1, 2": the catalog holds both forms, separated by " | ".
    private func seasons(_ numbers: [Int]) -> String? {
        guard !numbers.isEmpty else { return nil }
        let forms = bundle.localizedString(forKey: "req.seasons", value: nil, table: nil).components(separatedBy: " | ")
        let form = numbers.count > 1 ? forms[forms.count - 1] : forms[0]
        return String(format: form, numbers.sorted().map(String.init).joined(separator: ", ") as NSString)
    }

    private func string(_ key: String, _ args: String...) -> String {
        String(format: bundle.localizedString(forKey: key, value: nil, table: nil), arguments: args.map { $0 as NSString })
    }
}
