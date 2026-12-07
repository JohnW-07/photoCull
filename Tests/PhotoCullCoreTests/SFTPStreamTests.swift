import Testing
import Foundation
@testable import PhotoCullCore

struct SFTPStreamTests {
    @Test func parsesListing() {                                // real PC line shapes
        let output = """
        -rw-******    1 -        -         3000000 Dec  6 20:33 t.bin
        -rw-******    1 -        -        17640938 Oct  2 12:47 DSCF 4373.JPG
        drwx******    1 -        -               0 Jul  7 15:19 100OLYMP
        -rw-******    1 -        -            1000 Apr 26  2025 old.JPG
        """
        #expect(SFTPListing.parse(output) == ["t.bin": 3_000_000, "DSCF 4373.JPG": 17_640_938, "old.JPG": 1000])
    }

    @Test func classifiesErrors() {
        #expect(SFTPErrors.classify("user@100.64.0.1: Permission denied (publickey,password).") == .auth)
        #expect(SFTPErrors.classify("ssh: connect to host x port 22: Connection timed out") == .offline)
        #expect(SFTPErrors.classify("ssh: Could not resolve hostname pc: nodename nor servname provided") == .offline)
        #expect(SFTPErrors.classify("Connection closed") == .offline)
        #expect(SFTPErrors.classify("Can't ls: \"/L:/nope\" not found") == .missing)
        #expect(SFTPErrors.classify("dest open \"/L:/nodir/x.part\": No such file or directory") == .missing)
        #expect(SFTPErrors.classify("write remote \"/L:/x.part\": Failure", duringPut: true) == .diskFull)
        #expect(SFTPErrors.classify("No space left on device", duringPut: true) == .diskFull)
        #expect(SFTPErrors.classify("remote mkdir \"/D:/Photos\": Failure") == .other("remote mkdir \"/D:/Photos\": Failure"))
    }

    @Test func quotesPathsWithSpacesAndQuotes() {
        #expect(SFTPStream.quote("/L:/a b/c.JPG") == "\"/L:/a b/c.JPG\"")
        #expect(SFTPStream.quote(#"a"b\c"#) == #""a\"b\\c""#)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTOCULL_PC_TEST"] == "1"))
    func pcRoundTrip() async throws {
        let stream = SFTPStream(host: "pc")
        let dir = "photoCull-test/a b/c"
        let local = try Fixtures.tempDir().appendingPathComponent("t.bin")
        try Data(count: 3_000_000).write(to: local)
        try await stream.makeDirectories(dir)
        #expect(try await stream.upload(local, to: dir + "/t.bin") == 3_000_000)
        #expect(try await stream.list(dir) == ["t.bin": 3_000_000])
        await #expect(throws: RemoteError.exists) { try await stream.upload(local, to: dir + "/t.bin") }   // no overwrite
        #expect(try await stream.list(dir) == ["t.bin": 3_000_000])                                     // .part removed
        await #expect(throws: RemoteError.missing) { try await stream.makeDirectories("/Q:/photoCull-nope/a") }
        try await stream.remove([dir + "/t.bin", dir + "/missing.bin"])
        #expect(try await stream.list(dir).isEmpty)
        #expect(try await stream.list("photoCull-test/nope").isEmpty)
        try await stream.removeDirectories(["photoCull-test/a b/c", "photoCull-test/a b", "photoCull-test"])
        await stream.close()
    }
}
