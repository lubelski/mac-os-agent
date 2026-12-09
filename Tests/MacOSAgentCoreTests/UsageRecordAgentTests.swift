import Foundation
import Testing
@testable import MacOSAgentCore

@Suite struct UsageRecordAgentTests {
    @Test func aLineFromBeforeAgentsIsTheFirstAgents() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(UsageRecord.self, from: Data(
            #"{"cached":900,"date":"2027-01-15T08:00:00Z","input":1000,"model":"gpt-6-luna","output":20,"provider":"openai"}"#.utf8))
        #expect(old.agent == nil)
        #expect(old.agentID == AgentDefinition.firstID)
        let new = try decoder.decode(UsageRecord.self, from: Data(
            #"{"agent":"helper","cached":0,"date":"2027-01-15T08:00:00Z","input":10,"model":"m","output":2,"provider":"openai"}"#.utf8))
        #expect(new.agentID == "helper")
    }
}
