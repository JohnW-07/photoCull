import Testing
import Foundation
import ImageIO
@testable import PhotoCullCore

@Test func identityPipelineReturnsSameImage() throws {
    let dir = try Fixtures.tempDir()
    let url = try Fixtures.writeImage(to: dir.appendingPathComponent("a.jpg"))
    let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
    let image = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    #expect(IdentityPipeline().render(image) === image)
}

@Test func fixturesWriteHEIF() throws {
    let url = try Fixtures.writeImage(to: try Fixtures.tempDir().appendingPathComponent("a.heic"), type: .heic)
    #expect(FileManager.default.fileExists(atPath: url.path))
}

@Test func shotMetadataEmptyHasNoFields() {
    #expect(ShotMetadata.empty == ShotMetadata())
}
