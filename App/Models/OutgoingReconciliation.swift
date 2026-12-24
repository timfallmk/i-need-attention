import CloudKit
import Foundation

/// Decides what the sender's pill shows after a foreground sync.
///
/// The sync finds the newest alert with a query, and a query reads an index that can lag
/// a record saved seconds ago. So an alert just sent can come back as nothing at all, or
/// as whichever alert was sent before it, and taking either at its word tells the sender
/// "All quiet" about a request their partner has not seen yet (#82). A fetch by record ID
/// does not go through that index, so it settles the question.
enum OutgoingReconciliation {
    /// What fetching the alert on screen by its record ID said about it.
    enum Lookup: Equatable {
        case found(AlertRecord)
        /// CloudKit answered, and the record does not exist.
        case gone
        /// No usable answer: offline, throttled, or a record that would not parse.
        case unreadable
    }

    /// Whether the query's answer has to be checked against the alert on screen. Only a
    /// newer alert, or the same one no further back than the screen has it, is evidence
    /// that the query has caught up.
    static func needsLookup(showing: AlertRecord?, queried: AlertRecord?) -> Bool {
        guard let showing else { return false }
        guard let queried else { return true }
        if queried.id == showing.id { return queried.state.precedes(showing.state) }
        return queried.createdAt <= showing.createdAt
    }

    /// `lookedUp` is the alert the lookup was about and `showing` is what is on screen now
    /// that it has returned. They differ when the user sent or dismissed something in the
    /// meantime, and what they just did wins.
    ///
    /// Only a definite `gone` lets the query's answer replace the alert. Leaving a pill up
    /// one sync too long is a smaller mistake than hiding a request still waiting.
    static func resolve(lookedUp: AlertRecord,
                        lookup: Lookup,
                        showing: AlertRecord?,
                        queried: AlertRecord?) -> AlertRecord? {
        guard let showing, showing.id == lookedUp.id else { return showing }
        switch lookup {
        case .found(let fetched):
            // A status push can land while the fetch is in flight, and state only moves
            // forward.
            return fetched.state.precedes(showing.state) ? showing : fetched
        case .gone:
            return queried
        case .unreadable:
            return showing
        }
    }

    /// Whether the user has already dismissed this alert, or a later one. The query can
    /// miss the dismissed alert and return the one before it, which was off the screen
    /// long before the dismissal and has no reason to come back.
    static func isDismissed(_ alert: AlertRecord, recordName: String?, createdAt: Date?) -> Bool {
        if alert.state == .acknowledged && alert.id.recordName == recordName { return true }
        guard let createdAt else { return false }
        return alert.createdAt < createdAt
    }
}
