import Foundation
import FlickCore

/// A server that failed or timed out during an aggregated read.
public struct ServerIssue: Hashable, Codable, Sendable {
    public var server: ServerID
    public var name: String
    public var error: String

    public init(server: ServerID, name: String, error: String) {
        self.server = server
        self.name = name
        self.error = error
    }
}

/// The merged answer of every server, plus those that could not answer: the
/// UI shows a discreet notice for the issues.
public struct Aggregated<T: Sendable>: Sendable {
    public var data: T
    public var issues: [ServerIssue]

    public init(data: T, issues: [ServerIssue]) {
        self.data = data
        self.issues = issues
    }
}

extension Aggregated: Equatable where T: Equatable {}
extension Aggregated: Hashable where T: Hashable {}

public struct ServerLibraries: Hashable, Codable, Sendable {
    public var server: ServerDescriptor
    public var libraries: [Library]

    public init(server: ServerDescriptor, libraries: [Library]) {
        self.server = server
        self.libraries = libraries
    }
}
