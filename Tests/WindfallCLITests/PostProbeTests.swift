import Foundation
import Testing
import WindfallVM
@testable import WindfallCLI

/// The post-run probe's readers: which files count by what they hold, and
/// the script that reads them.
@Suite struct PostProbeTests {
    @Test func diskImagesCountByWhatTheyHold() {
        #expect(PostProbe.reader(for: "build.dmg") == .diskImage)
        #expect(PostProbe.reader(for: "out/Build.DMG") == .diskImage)
        #expect(PostProbe.reader(for: "build.dmg.sparseimage") == .diskImage)
        #expect(PostProbe.reader(for: "build.zip") == .extract && PostProbe.reader(for: "a.tar.gz") == .extract)
        #expect(PostProbe.reader(for: "notes.txt") == nil && PostProbe.reader(for: "build.dmg.txt") == nil)
    }

    /// A file named like a disk image that is not one (a tarball named build.dmg) reads
    /// "not a disk image", which never equals a real image's listing. Nothing is attached.
    @Test func aFileThatIsNoDiskImageSaysSo() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wf-probe-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("tmp"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = folder.appendingPathComponent("build.dmg")
        try Data("not an image\n".utf8).write(to: fake)
        let script = PostProbe.script(archives: [(fake.path, .diskImage)], git: false)
        let checked = try HostProcess.runBlocking("/bin/zsh", ["-f", "-n", "-c", script], timeout: 10)
        #expect(checked.status == 0, "\(checked.stderrText)")
        let result = try HostProcess.runBlocking("/bin/zsh", ["-f", "-c", script],
                                                 environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TMPDIR": folder.path + "/tmp/"],
                                                 timeout: 60)
        #expect(PostProbe.sections(result.stdoutText)["archive 0"]?.trimmingCharacters(in: .newlines) == "not a disk image",
                "\(result.stdoutText) \(result.stderrText)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path + "/tmp").isEmpty)
    }
}
