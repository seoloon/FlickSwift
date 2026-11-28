#if !os(tvOS)
import Foundation
import Testing
@testable import FlickServer

// Port of DESK `crates/flickdd/src/files.rs` tests.
@Suite struct DownloadFilesTests {
    /// A fresh folder, removed after `body`.
    static func inTemporaryFolder(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appending(component: "flickdd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    @Test func namesAreMadeSafe() {
        #expect(DownloadFiles.sanitize("The Long Night (2021).mkv") == "The Long Night (2021).mkv")
        #expect(DownloadFiles.sanitize("a/b\\c:d*e?.mkv") == "a_b_c_d_e_.mkv")
        #expect(DownloadFiles.sanitize("../../etc/passwd") == "_.._etc_passwd")
        #expect(DownloadFiles.sanitize("  ..  ") == "download")
        #expect(DownloadFiles.sanitize("con.mkv") == "_con.mkv")
        #expect(DownloadFiles.sanitize("LPT1") == "_LPT1")
        #expect(DownloadFiles.sanitize("com10.txt") == "com10.txt")
        #expect(DownloadFiles.sanitize(String(repeating: "x", count: 400)).utf8.count <= 150)
    }

    @Test func onlyVideoExtensionsSurvive() {
        #expect(DownloadFiles.mediaFilename("Movie.MKV") == "Movie.MKV")
        #expect(DownloadFiles.mediaFilename("Movie.mp4") == "Movie.mp4")
        #expect(DownloadFiles.mediaFilename("setup.exe") == "setup.exe.mkv")
        #expect(DownloadFiles.mediaFilename("run.bat") == "run.bat.mkv")
        #expect(DownloadFiles.mediaFilename("shortcut.lnk") == "shortcut.lnk.mkv")
        #expect(DownloadFiles.mediaFilename("noext") == "noext.mkv")
        #expect(DownloadFiles.isMediaExtension("a.webm") && !DownloadFiles.isMediaExtension("a.exe"))
    }

    @Test func namesNeverOverwrite() throws {
        try Self.inTemporaryFolder { dir in
            let first = DownloadFiles.uniqueURL(in: dir, name: "Movie.mkv")
            #expect(first == dir.appending(component: "Movie.mkv"))
            try Data("x".utf8).write(to: first)
            #expect(DownloadFiles.uniqueURL(in: dir, name: "Movie.mkv") == dir.appending(component: "Movie (2).mkv"))
            try Data("x".utf8).write(to: dir.appending(component: "Movie (2).mkv"))
            #expect(DownloadFiles.uniqueURL(in: dir, name: "Movie.mkv") == dir.appending(component: "Movie (3).mkv"))
        }
    }

    @Test func openAtDropsBytesPastTheOffset() throws {
        try Self.inTemporaryFolder { dir in
            let part = dir.appending(component: "a.part")
            try Data("0123456789".utf8).write(to: part)
            let handle = try DownloadFiles.open(part, at: 4)
            try handle.write(contentsOf: Data("XY".utf8))
            try handle.synchronize()
            try handle.close()
            #expect(try Data(contentsOf: part) == Data("0123XY".utf8))
            #expect(DownloadFiles.size(of: part) == 6)
            // A missing file (and folder) is created; its size reads 0 before.
            let fresh = dir.appending(path: "sub/b.part")
            #expect(DownloadFiles.size(of: fresh) == 0)
            try DownloadFiles.open(fresh, at: 0).close()
            #expect(FileManager.default.fileExists(atPath: fresh.path(percentEncoded: false)))
        }
    }
}
#endif
