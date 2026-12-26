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
