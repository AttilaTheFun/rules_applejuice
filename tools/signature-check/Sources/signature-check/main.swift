import ArgumentParser
import Foundation
import SignatureCheck

struct Command: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "signature-check",
        abstract: "Whether an app differs from Xcode's only by accepted Icon Composer rasters and the signatures over them.",
        discussion: """
        XCODE and OURS are two unpacked apps (or IPAs). --accepted names the files rules_applecross's \
        xcode_equivalence.py --approximate-icon-rasters accepted (those its strict run reports and its approximate run \
        doesn't), relative to them. Every other file must be byte for byte the same, but for a CodeResources that \
        differs only in those files' entries and a Mach-O that differs only in its code signature. Exits 1 otherwise.
        """)

    @Option(name: .customLong("accepted"), help: "A file accepted approximately (repeatable), relative to the apps.")
    var accepted: [String] = []

    @Argument(help: "Xcode's app, unpacked.") var xcode: String
    @Argument(help: "Ours, unpacked.") var ours: String

    func run() throws {
        let findings = try SignatureCheck.check(xcode: xcode, ours: ours, accepted: Set(accepted))
        for finding in findings where finding.verdict != .identical { print(finding) }
        let identical = findings.filter { $0.verdict == .identical }.count
        let wrong = findings.filter { !$0.verdict.isAllowed }.count
        print("\(findings.count) files: \(identical) identical, \(findings.count - identical - wrong) differing only as allowed, \(wrong) not")
        if wrong > 0 { throw ExitCode(1) }
    }
}

Command.main()
