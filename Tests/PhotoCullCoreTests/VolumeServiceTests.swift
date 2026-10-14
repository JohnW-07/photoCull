import Testing
import Foundation
@testable import PhotoCullCore

@Test func cardRequiresDCIM() throws {
    let vol = try Fixtures.tempDir()
    #expect(VolumeService.card(at: vol) == nil)
    try FileManager.default.createDirectory(at: vol.appendingPathComponent("DCIM"), withIntermediateDirectories: true)
    let card = try #require(VolumeService.card(at: vol))
    #expect(card.dcim.lastPathComponent == "DCIM" && !card.isReadOnly && !card.id.isEmpty)
}

@Test func dcimAsFileIsNotACard() throws {
    let vol = try Fixtures.tempDir()
    try Data().write(to: vol.appendingPathComponent("DCIM"))
    #expect(VolumeService.card(at: vol) == nil)
}
