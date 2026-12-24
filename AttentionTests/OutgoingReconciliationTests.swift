import CloudKit
import XCTest

/// #82: a query that had not caught up with an alert just sent cleared the sender's pill.
/// `AppState` can't be stood up here, so the rule is pinned where it lives.
final class OutgoingReconciliationTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_000_000)

    private func alert(_ state: Constants.AlertState, at offset: TimeInterval = 0) -> AlertRecord {
        DemoSession.alert(
            senderDeviceID: "me",
            senderName: "Me",
            message: "needs attention",
            state: state,
            createdAt: base.addingTimeInterval(offset)
        )
    }

    private func changed(_ alert: AlertRecord, to state: Constants.AlertState) -> AlertRecord {
        var copy = alert
        copy.state = state
        return copy
    }

    // MARK: - Whether to check the query's answer

    func testAnEmptyQueryIsCheckedWhileAnAlertIsShowing() {
        XCTAssertTrue(OutgoingReconciliation.needsLookup(showing: alert(.sent), queried: nil))
    }

    /// The same lag, for anyone who has sent an alert before.
    func testAnOlderAlertFromTheQueryIsChecked() {
        XCTAssertTrue(OutgoingReconciliation.needsLookup(showing: alert(.sent, at: 600),
                                                         queried: alert(.acknowledged)))
    }

    /// State only moves forward, so a query that has it going back is behind.
    func testTheSameAlertInAnEarlierStateIsChecked() {
        let showing = alert(.seen)
        XCTAssertTrue(OutgoingReconciliation.needsLookup(showing: showing, queried: changed(showing, to: .sent)))
    }

    func testTheSameAlertOrANewerOneIsTakenAsIs() {
        let showing = alert(.sent)
        XCTAssertFalse(OutgoingReconciliation.needsLookup(showing: showing, queried: changed(showing, to: .seen)))
        XCTAssertFalse(OutgoingReconciliation.needsLookup(showing: showing, queried: alert(.sent, at: 600)))
    }

    func testNothingShowingMeansNothingToCheck() {
        XCTAssertFalse(OutgoingReconciliation.needsLookup(showing: nil, queried: nil))
        XCTAssertFalse(OutgoingReconciliation.needsLookup(showing: nil, queried: alert(.sent)))
    }

    // MARK: - What the lookup decides

    func testAnAlertThatStillExistsStaysWithItsFetchedState() {
        let showing = alert(.sent)
        let fetched = changed(showing, to: .seen)
        XCTAssertEqual(OutgoingReconciliation.resolve(lookedUp: showing, lookup: .found(fetched),
                                                      showing: showing, queried: nil), fetched)
    }

    func testAnAlertThatIsGoneGivesWayToTheQuery() {
        let showing = alert(.sent, at: 600)
        let older = alert(.acknowledged)
        XCTAssertNil(OutgoingReconciliation.resolve(lookedUp: showing, lookup: .gone,
                                                    showing: showing, queried: nil))
        XCTAssertEqual(OutgoingReconciliation.resolve(lookedUp: showing, lookup: .gone,
                                                      showing: showing, queried: older), older)
    }

    func testAFailedLookupLeavesTheAlertStanding() {
        let showing = alert(.sent, at: 600)
        XCTAssertEqual(OutgoingReconciliation.resolve(lookedUp: showing, lookup: .unreadable,
                                                      showing: showing, queried: alert(.acknowledged)), showing)
    }

    // MARK: - What changed while the lookup was in flight

    func testAStatusThatArrivedDuringTheLookupIsNotRolledBack() {
        let sent = alert(.sent)
        let answered = changed(sent, to: .acknowledged)
        XCTAssertEqual(OutgoingReconciliation.resolve(lookedUp: sent, lookup: .found(sent),
                                                      showing: answered, queried: nil), answered)
    }

    func testAnAlertSentDuringTheLookupWins() {
        let first = alert(.sent)
        let second = alert(.sent, at: 600)
        XCTAssertEqual(OutgoingReconciliation.resolve(lookedUp: first, lookup: .found(first),
                                                      showing: second, queried: nil), second)
    }

    func testAnAlertDismissedDuringTheLookupStaysDismissed() {
        let answered = alert(.acknowledged)
        XCTAssertNil(OutgoingReconciliation.resolve(lookedUp: answered, lookup: .found(answered),
                                                    showing: nil, queried: nil))
    }

    // MARK: - What the user has dismissed

    func testADismissedAlertAndAnythingBeforeItStayDismissed() {
        let dismissed = alert(.acknowledged, at: 600)
        for candidate in [dismissed, alert(.acknowledged), alert(.sent)] {
            XCTAssertTrue(OutgoingReconciliation.isDismissed(candidate,
                                                             recordName: dismissed.id.recordName,
                                                             createdAt: dismissed.createdAt))
        }
    }

    func testAnAlertSentAfterTheDismissedOneIsShown() {
        let dismissed = alert(.acknowledged)
        XCTAssertFalse(OutgoingReconciliation.isDismissed(alert(.sent, at: 600),
                                                          recordName: dismissed.id.recordName,
                                                          createdAt: dismissed.createdAt))
    }

    /// Recorded by a build that stored only the name.
    func testADismissalWithNoDateCoversOnlyItsOwnAlert() {
        let dismissed = alert(.acknowledged, at: 600)
        XCTAssertTrue(OutgoingReconciliation.isDismissed(dismissed, recordName: dismissed.id.recordName, createdAt: nil))
        XCTAssertFalse(OutgoingReconciliation.isDismissed(alert(.sent), recordName: dismissed.id.recordName, createdAt: nil))
        XCTAssertFalse(OutgoingReconciliation.isDismissed(alert(.sent), recordName: nil, createdAt: nil))
    }
}
