import Testing
import Foundation
import MacDropShared

@Suite struct DropBatchTests {
    @Test func roundTripsThroughTheURL() throws {
        let batch = DropBatch(id: "b1", items: [
            .init(kind: .file, value: "/Users/me/Movies/clip é.mov"),
            .init(kind: .link, value: "https://example.com/a?b=c&d=e"),
            .init(kind: .text, value: "/tmp/x/text-0.txt", name: nil, temporary: true),
        ])
        let url = try batch.url()
        #expect(url.scheme == "machand")
        #expect(DropBatch(url: url) == batch)
    }

    @Test func refusesOtherURLsAndHugeBatches() throws {
        #expect(DropBatch(url: URL(string: "https://drop?b=abc")!) == nil)
        #expect(DropBatch(url: URL(string: "machand://drop?b=%25%25")!) == nil)
        let many = DropBatch(items: (0..<5000).map { .init(kind: .file, value: "/Users/me/some/long/folder/name/file-\($0).jpg") })
        #expect(throws: DropBatch.Failure.self) { try many.url() }
    }
}
