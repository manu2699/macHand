import Testing
@testable import AndMacCore

@Suite struct NamesTests {
    @Test func renameSelectsTheStem() {
        #expect(Names.stemLength("photo.jpg", isFolder: false) == 5)
        #expect(Names.stemLength("a.tar.gz", isFolder: false) == 5)
        #expect(Names.stemLength("My.Album", isFolder: true) == 8)
        #expect(Names.stemLength(".nomedia", isFolder: false) == 8)
        #expect(Names.stemLength("readme", isFolder: false) == 6)
    }

    @Test func onlyARealExtensionChangeIsAskedAbout() {
        #expect(Names.extensionChange(from: "a.jpg", to: "b.JPG", isFolder: false) == nil)
        #expect(Names.extensionChange(from: "a", to: "a.txt", isFolder: false) == nil)
        #expect(Names.extensionChange(from: "d.v1", to: "d.v2", isFolder: true) == nil)
        #expect(Names.extensionChange(from: "a.jpg", to: "a.png", isFolder: false)! == (old: "jpg", new: "png"))
        #expect(Names.extensionChange(from: "a.jpg", to: "a", isFolder: false)! == (old: "jpg", new: ""))
    }

    @Test func freeNamesAndUsableNames() {
        #expect(Names.free("untitled folder", taken: ["Untitled Folder", "untitled folder 2"]) == "untitled folder 3")
        #expect(Names.isUsable("a b.txt"))
        #expect(!Names.isUsable(""))
        #expect(!Names.isUsable(".."))
        #expect(!Names.isUsable("a/b"))
    }
}
