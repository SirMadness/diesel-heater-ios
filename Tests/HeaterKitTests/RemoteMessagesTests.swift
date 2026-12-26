import Foundation
import HeaterProtocol
import Testing
@testable import HeaterKit

@Suite struct RemoteMessagesTests {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    @Test func commandsRoundTripThroughJSON() throws {
        for action in [RemoteCommand.Action.stop, .setTarget(22)] {
            let command = RemoteCommand(issuedAt: now, action: action)
            let data = try JSONEncoder().encode(command)
            #expect(try JSONDecoder().decode(RemoteCommand.self, from: data) == command)
        }
    }

    /// The wire format has no way to say "start", whatever a sender writes.
    @Test(arguments: ["start", "setPower", "on", "setMode", ""])
    func unknownActionsCannotBeDecoded(kind: String) {
        let json = """
        {"id":"\(UUID().uuidString)","issuedAt":0,"action":{"kind":"\(kind)","value":1}}
        """
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(RemoteCommand.self, from: Data(json.utf8))
        }
    }

    @Test func statusPayloadPreservesEveryField() {
        let status = HeaterStatus(isOn: true, step: .unknown(9), mode: .thermostat, level: 6,
                                  targetTemperature: 23, supplyVoltage: 13.1, caseTemperature: 170,
                                  cabinTemperature: 18.5, altitude: 1200, errorCode: 4)
        #expect(StatusPayload(status).status == status)
    }

    @Test func reportRoundTripsThroughJSON() throws {
        let report = RemoteReport(sentAt: now, heaterConnected: true,
                                  status: StatusPayload(HeaterStatus()), statusDate: now,
                                  lastResult: RemoteCommandResult(id: UUID(), accepted: false, message: "no"))
        let data = try JSONEncoder().encode(report)
        #expect(try JSONDecoder().decode(RemoteReport.self, from: data) == report)
    }

    @Test func gateAdmitsAFreshCommandOnce() {
        var gate = RemoteCommandGate()
        let command = RemoteCommand(issuedAt: now.addingTimeInterval(-5), action: .stop)
        #expect(gate.admit(command, now: now) == nil)
        #expect(gate.admit(command, now: now) == .alreadySeen)
    }

    @Test func gateRefusesOldAndFutureCommands() {
        var gate = RemoteCommandGate(maxAge: 60)
        #expect(gate.admit(RemoteCommand(issuedAt: now.addingTimeInterval(-61), action: .stop), now: now) == .tooOld)
        #expect(gate.admit(RemoteCommand(issuedAt: now.addingTimeInterval(61), action: .stop), now: now) == .tooOld)
        #expect(gate.admit(RemoteCommand(issuedAt: now.addingTimeInterval(-59), action: .stop), now: now) == nil)
    }

    @Test func gateRemembersARefusedCommand() {
        var gate = RemoteCommandGate(maxAge: 60)
        let stale = RemoteCommand(issuedAt: now.addingTimeInterval(-600), action: .setTarget(20))
        #expect(gate.admit(stale, now: now) == .tooOld)
        #expect(gate.admit(stale, now: now) == .alreadySeen)
    }
}

@Suite struct SilenceWatchTests {
    private let start = Date(timeIntervalSince1970: 3_000_000)

    @Test func noWarningWhileHeaterAnswersWithinThreshold() {
        let watch = SilenceWatch(threshold: 120, startedAt: start)
        let now = start.addingTimeInterval(1000)
        #expect(watch.warning(lastResponse: now.addingTimeInterval(-119), now: now) == nil)
    }

    @Test func warnsOnceSilenceReachesThreshold() {
        let watch = SilenceWatch(threshold: 120, startedAt: start)
        let now = start.addingTimeInterval(1000)
        let last = now.addingTimeInterval(-120)
        #expect(watch.warning(lastResponse: last, now: now)
                == RemoteWarning(kind: .heaterNotResponding, since: last, threshold: 120))
    }

    @Test func heaterThatNeverAnsweredIsTimedFromStart() {
        let watch = SilenceWatch(threshold: 60, startedAt: start)
        #expect(watch.warning(lastResponse: nil, now: start.addingTimeInterval(59)) == nil)
        #expect(watch.warning(lastResponse: nil, now: start.addingTimeInterval(60))?.since == start)
    }

    /// An answer from before checking began must not cause an instant warning.
    @Test func silenceBeforeStartDoesNotCount() {
        let watch = SilenceWatch(threshold: 60, startedAt: start)
        let longAgo = start.addingTimeInterval(-86_400)
        #expect(watch.warning(lastResponse: longAgo, now: start.addingTimeInterval(10)) == nil)
        #expect(watch.warning(lastResponse: longAgo, now: start.addingTimeInterval(60))?.since == start)
    }

    @Test(arguments: [TimeInterval?.none, 0])
    func offMeansNoWarning(threshold: TimeInterval?) {
        let watch = SilenceWatch(threshold: threshold, startedAt: start)
        #expect(watch.warning(lastResponse: nil, now: start.addingTimeInterval(1_000_000)) == nil)
    }

    @Test func reportWithoutWarningFieldStillDecodes() throws {
        // What a version of the app from before warnings existed would send.
        let json = #"{"sentAt":0,"heaterConnected":true}"#
        let report = try JSONDecoder().decode(RemoteReport.self, from: Data(json.utf8))
        #expect(report.warning == nil)
    }
}
