import Foundation
import Testing
@testable import FlickCore

private func descriptor(homeMember: Bool, disabled: Bool) -> ServerDescriptor {
    ServerDescriptor(
        id: ServerID(),
        kind: .plex,
        name: "Home",
        remoteID: "machine",
        baseURL: URL(string: "http://home.local:32400/")!,
        alternateURLs: [],
        version: nil,
        user: UserProfile(id: "1", name: "Admin", avatar: nil, isAdmin: true),
        disabled: disabled,
        homeMember: homeMember
    )
}

@Test func reSigningInKeepsTheStoredIdAndDisabledChoice() {
    let existing = descriptor(homeMember: false, disabled: true)
    let merged = descriptor(homeMember: false, disabled: false).merged(with: existing)
    #expect(merged.id == existing.id)
    #expect(merged.disabled)
}

@Test func reSigningInNeverTurnsAnOwnerConnectionIntoAHomeMember() {
    #expect(!descriptor(homeMember: true, disabled: false).merged(with: descriptor(homeMember: false, disabled: false)).homeMember, "owner stays owner")
    #expect(!descriptor(homeMember: false, disabled: false).merged(with: descriptor(homeMember: true, disabled: false)).homeMember, "member may become owner")
    #expect(descriptor(homeMember: true, disabled: false).merged(with: descriptor(homeMember: true, disabled: false)).homeMember, "member stays member")
}

@Test func serverStatusIsTaggedByState() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let online = ServerStatus.online(latencyMs: 12, url: URL(string: "http://home.local:32400/")!)
    let text = String(decoding: try encoder.encode(online), as: UTF8.self)
    #expect(text == #"{"latencyMs":12,"state":"online","url":"http:\/\/home.local:32400\/"}"#)
    #expect(try JSONDecoder().decode(ServerStatus.self, from: encoder.encode(online)) == online)
    let down = try JSONDecoder().decode(ServerStatus.self, from: Data(#"{"state":"unreachable","error":"refused"}"#.utf8))
    #expect(down == .unreachable(error: "refused"))
    #expect(try JSONDecoder().decode(ServerStatus.self, from: Data(#"{"state":"unauthorized"}"#.utf8)) == .unauthorized)
}

@Test func storedDescriptorsWithoutTheNewerFlagsStillLoad() throws {
    let json = #"""
    {"id":"6f9619ff-8b86-d011-b42d-00c04fc964ff","kind":"jellyfin","name":"Den","remoteId":"abc",
     "baseUrl":"https://den.example/jf/","alternateUrls":[],"version":"10.10.0",
     "user":{"id":"u","name":"Me","avatar":null,"isAdmin":false}}
    """#
    let d = try JSONDecoder().decode(ServerDescriptor.self, from: Data(json.utf8))
    #expect(d.kind.label == "Jellyfin")
    #expect(d.baseURL.absoluteString == "https://den.example/jf/")
    #expect(!d.disabled)
    #expect(!d.homeMember)
}
