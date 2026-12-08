import Testing
@testable import AndMacCore

private func files(_ names: [String]) -> [FileEntry] {
    names.map { var e = FileEntry(); e.id = $0; e.name = $0; return e }
}

@Suite struct ReviewTests {
    @Test func decidingMovesOnAndUndoGoesBackAsItWas() {
        var r = ReviewSession(files(["a", "b", "c"]))
        r.decide(.keep); r.decide(.reject); r.decide(.skip)
        #expect(r.atEnd && r.current == nil)
        #expect(r.chosen(.keep).map(\.id) == ["a"])
        #expect(r.chosen(.reject).map(\.id) == ["b"])
        r.undo(); r.undo()
        #expect(r.current?.id == "b" && r.decisions["b"] == nil)
        // Changing an earlier choice, then undoing the change, brings the earlier one back.
        r.move(-1); r.decide(.reject)
        #expect(r.decisions["a"] == .reject)
        r.undo()
        #expect(r.decisions["a"] == .keep && r.current?.id == "a")
    }

    @Test func startsAtTheChosenFileAndStaysInRange() {
        var r = ReviewSession(files(["a", "b"]), startingAt: "b")
        #expect(r.current?.id == "b")
        r.move(5)
        #expect(r.atEnd)
        r.decide(.keep)                                  // nothing to decide on
        #expect(r.decisions.isEmpty && !r.canUndo)
        r.move(-9)
        #expect(r.index == 0)
    }

    @Test func filesDealtWithLeaveTheReview() {
        var r = ReviewSession(files(["a", "b", "c", "d"]))
        r.decide(.reject); r.decide(.keep); r.decide(.reject)
        r.remove(["a", "c"])
        #expect(r.items.map(\.id) == ["b", "d"])
        #expect(r.current?.id == "d" && !r.canUndo)
        #expect(r.chosen(.keep).map(\.id) == ["b"] && r.chosen(.reject).isEmpty)
    }
}
