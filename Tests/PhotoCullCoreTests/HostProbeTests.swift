import Foundation
import Testing
@testable import PhotoCullCore

struct HostProbeTests {
    @Test func exitZeroIsReachable() async {
        #expect(await HostProbe.run(URL(fileURLWithPath: "/usr/bin/true"), [], deadline: .seconds(2)))
        #expect(!(await HostProbe.run(URL(fileURLWithPath: "/usr/bin/false"), [], deadline: .seconds(2))))
    }
    @Test func missingExecutableIsUnreachable() async {
        #expect(!(await HostProbe.run(URL(fileURLWithPath: "/nonexistent/ssh"), [], deadline: .seconds(2))))
    }
    @Test func hangingProbeStopsAtDeadline() async {
        let start = ContinuousClock.now
        #expect(!(await HostProbe.run(URL(fileURLWithPath: "/bin/sleep"), ["10"], deadline: .milliseconds(300))))
        #expect(ContinuousClock.now - start < .seconds(2))
    }
}
