import Testing
import Foundation
@testable import PhotoCullCore

struct TransferPlanTests {
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func sftpPathConvertsDriveRoot() {
        #expect(TransferPlan.sftpPath(#"D:\Photos\DCIM"#) == "/D:/Photos/DCIM")
        #expect(TransferPlan.sftpPath(#"D:\Photos\DCIM\"#) == "/D:/Photos/DCIM")
    }

    @Test func sftpPathCollapsesRepeatedSeparators() {
        #expect(TransferPlan.sftpPath(#"L:\\photoCull-test\\DCIM"#) == "/L:/photoCull-test/DCIM")
        #expect(TransferPlan.sftpPath(" L:/a//b/ ") == "/L:/a/b")
    }

    @Test func directoryUsesCardFolderAndWallDate() {
        let dir = TransferPlan.directory(root: "/D:/Photos/DCIM", itemID: "101_FUJI/DSCF6001",
                                         date: date(2026, 12, 6, 0, 30))
        #expect(dir == "/D:/Photos/DCIM/101_FUJI/2026/2026-12-06")
    }

    @Test func nestedIDKeepsOnlyFirstComponent() {
        let dir = TransferPlan.directory(root: "/D:/Photos/DCIM", itemID: "102_FUJI/sub/DSCF1",
                                         date: date(2026, 1, 2, 23, 59))
        #expect(dir == "/D:/Photos/DCIM/102_FUJI/2026/2026-01-02")
    }

    @Test func sameSizeIsAlreadyThere() {
        let names = TransferPlan.names(for: [("DSCF1.JPG", 10)], existing: ["DSCF1.JPG": 10])
        #expect(names == [RemoteName(name: "DSCF1.JPG", isAlreadyThere: true)])
    }

    @Test func otherSizeGetsSharedSuffix() {
        let files: [(name: String, size: Int64)] = [("DSCF1.JPG", 10), ("DSCF1.HIF", 20)]
        let first = TransferPlan.names(for: files, existing: ["DSCF1.JPG": 9])
        #expect(first == [RemoteName(name: "DSCF1_1.JPG", isAlreadyThere: false),
                          RemoteName(name: "DSCF1_1.HIF", isAlreadyThere: false)])
        let second = TransferPlan.names(for: files, existing: ["DSCF1.JPG": 9, "DSCF1_1.JPG": 7])
        #expect(second.map(\.name) == ["DSCF1_2.JPG", "DSCF1_2.HIF"])
    }

    @Test func suffixedCopyAlreadyThere() {                  // resume after state loss: no duplicate _2
        let files: [(name: String, size: Int64)] = [("DSCF1.JPG", 10)]
        let names = TransferPlan.names(for: files, existing: ["DSCF1.JPG": 9, "DSCF1_1.JPG": 10])
        #expect(names == [RemoteName(name: "DSCF1_1.JPG", isAlreadyThere: true)])
    }

    @Test func freeNameIsKept() {
        let names = TransferPlan.names(for: [("DSCF1.JPG", 10)], existing: ["OTHER.JPG": 3])
        #expect(names == [RemoteName(name: "DSCF1.JPG", isAlreadyThere: false)])
    }

    @Test func orderGroups() {
        let order = TransferPlan.order(cardOrder: ["a", "b", "c", "d", "e", "f"], index: 3,
                                       rejects: ["b", "e"], done: ["a"], videos: ["v1"])
        #expect(order == ["c", "d", "f", "v1", "b", "e"])
    }

    @Test func unrejectRequeues() {
        let order = TransferPlan.order(cardOrder: ["a", "b", "c", "d", "e", "f"], index: 3,
                                       rejects: ["e"], done: ["a"], videos: ["v1"])
        #expect(order == ["c", "b", "d", "f", "v1", "e"])
    }

    @Test func doneVideosSkipped() {
        let order = TransferPlan.order(cardOrder: ["a"], index: 0, rejects: [], done: ["v1"], videos: ["v1", "v2"])
        #expect(order == ["a", "v2"])
    }
}
