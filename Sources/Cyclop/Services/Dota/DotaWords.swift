import Foundation

/// The service's states, endings and refusals in the owner's words.
enum DotaWords {
    static func progress(_ state: DotaState) -> String {
        switch state {
        case .ensureClient: localized("Opening Dota…")
        case .startSearch: localized("Starting the search…")
        case .queueing: localized("Searching for a match")
        case .matchFound: localized("Match found, accepting…")
        case .accepted: localized("Match accepted")
        case .idle, .cancelled, .unknown: localized("Finishing…")
        }
    }

    static func ending(_ session: DotaSession) -> String {
        let last = session.transitions.last
        // The step into idle only closes the session; the one before it says why it was cancelled.
        let cancelledBy = session.transitions.last { $0.toState == .cancelled }?.trigger ?? ""
        switch session.outcome {
        case .accepted:
            return localized("Match accepted")
        case .cancelled:
            switch cancelledBy {
            case "command:cancel": return localized("Search stopped")
            case "max_queue_time": return localized("No match for too long: the search was stopped")
            case "dota_closed": return localized("Dota was closed, the search is over")
            case "daemon_shutdown": return localized("The service was stopped and cancelled the search")
            case let trigger where trigger.hasPrefix("screen:"): return localized("The search was cancelled in Dota")
            default: return localized("The search was cancelled")
            }
        case .failed:
            return with(last?.detail, localized("The search failed"))
        case .missed:
            return localized("A match was found while the service could not see Dota. Check the game")
        case .interrupted:
            return with(last?.detail, localized("The service stopped and no longer watches the search. Check Dota"))
        case .rehearsed:
            return localized("The rehearsal is over")
        case .unknown, nil:
            return with(last?.detail, localized("The search is over"))
        }
    }

    /// The service's own reason, in English, after ours.
    private static func with(_ detail: String?, _ text: String) -> String {
        guard let detail, !detail.isEmpty else { return text }
        return "\(text): \(detail)"
    }

    static func problem(_ problem: DotaStore.Problem) -> String {
        switch problem {
        case .notAnswering:
            localized("The dota-autoq service is not answering. Run in Terminal:")
        case .unauthorized:
            localized("The service refused the token from its config. Restart it in Terminal:")
        case .broken(let status):
            localized("The dota-autoq service is broken (error %lld). Install it again in Terminal:", status)
        case .permissions(let names):
            localized(
                "The service has no permission: %@. Turn Python on in System Settings > Privacy & Security, then restart the service:",
                names.map { localized($0) }.joined(separator: ", "))
        case .failed(let detail):
            with(detail, localized("The search did not start"))
        }
    }

    /// Installs the service's agent again, which also restarts it.
    static let installCommand = "cd '\(serviceFolder(besides: Bundle.main.bundleURL))' && uv run autoq install-agent"

    /// `dota-autoq/` of the checkout this copy was built in (`build/Cyclop.app`), so that a moved
    /// checkout is found; for a copy elsewhere, the owner's checkout.
    static func serviceFolder(besides app: URL) -> String {
        let folder = app.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("dota-autoq")
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("pyproject.toml").path) { return folder.path }
        return NSHomeDirectory() + "/pets/cyclop/dota-autoq"
    }
}
