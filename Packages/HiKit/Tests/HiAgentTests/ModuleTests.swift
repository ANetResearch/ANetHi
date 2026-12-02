import Testing
@testable import HiAgent

@Suite struct ModuleTests { @Test func exists() { #expect(HiAgentModule.name == "HiAgent") } }
