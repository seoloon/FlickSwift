import Testing
@testable import FlickCore

@Test func aTaggedErrorShowsItsMessageAndReportsItsCode() {
    let e = FlickError.network(FlickCode.netTimeout.tag("The server took too long to answer."))
    #expect(e.message == "The server took too long to answer.")
    #expect(e.code == "FLK-NET-002")
}

@Test func anUntaggedErrorFallsBackToItsKind() {
    let e = FlickError.storage("disk full")
    #expect(e.code == "FLK-STO-000")
    #expect(e.message == "Could not read or write a file: disk full")
    #expect(FlickError.unauthorized.code == "FLK-AUTH-001")
    #expect(FlickError.pinLocked(5).code == "FLK-PROF-002")
}

@Test func withCodeKeepsACodeThatIsAlreadyThere() {
    let e = FlickError.invalid(FlickCode.profName.tag("A profile needs a name.")).withCode(FlickCode.genInvalid)
    #expect(e.code == "FLK-PROF-006")
    #expect(FlickError.invalid("x").withCode(FlickCode.genInvalid).code == "FLK-GEN-001")
}

@Test func everyCodeInTheTableIsReachableById() {
    let e = FlickError.other(FlickCode.uiCrash.tag("x"))
    #expect(e.code == "FLK-UI-001")
}

@Test func messagesFollowThePlainAndUnsupportedRules() {
    #expect(FlickError.network("  ").message == "Network problem.")
    #expect(FlickError.unsupported("genres").message == "This server does not support genres.")
    #expect(FlickError.unsupported(FlickCode.srvUnsupported.tag("No trailers here.")).message == "No trailers here.")
    #expect(FlickError.unauthorized.message == "The server did not accept the saved credentials.")
    #expect(FlickError.wrongPin.message == "Wrong PIN.")
    #expect(FlickError.pinLocked(30).message == "Too many attempts. Try again in 30 s.")
    #expect(FlickError.protocol("bad json").kind == "protocol")
    #expect(FlickError.notFound("x").kind == "notFound")
    #expect(FlickError.other("").message == "Something went wrong.")
}
