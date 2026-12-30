import Foundation
import Testing
@testable import SignatureCheck

/// A minimal thin 64-bit Mach-O: its header, __LINKEDIT's segment command, LC_CODE_SIGNATURE, `code`, then `signature`.
func machO(code: [UInt8], signature: [UInt8]) -> Data {
    func u32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * $0)) & 0xff) } }
    func u64(_ v: Int) -> [UInt8] { (0..<8).map { UInt8((v >> (8 * $0)) & 0xff) } }
    let commandsSize = 72 + 16
    let codeAt = 32 + commandsSize
    let signatureAt = codeAt + code.count
    var bytes: [UInt8] = u32(0xfeedfacf) + u32(0x0100000c) + u32(0) + u32(2) + u32(2) + u32(commandsSize) + u32(0) + u32(0)
    // LC_SEGMENT_64 __LINKEDIT: name, vmaddr, vmsize, fileoff, filesize, maxprot, initprot, nsects, flags
    bytes += u32(0x19) + u32(72) + Array("__LINKEDIT".utf8) + [UInt8](repeating: 0, count: 6)
    bytes += u64(0) + u64(code.count + signature.count) + u64(codeAt) + u64(code.count + signature.count) + u32(1) + u32(1) + u32(0) + u32(0)
    // LC_CODE_SIGNATURE: dataoff, datasize
    bytes += u32(0x1d) + u32(16) + u32(signatureAt) + u32(signature.count)
    return Data(bytes + code + signature)
}

func plist(_ files: [String: String], extra: String = "") -> Data {
    let entries = files.sorted { $0.key < $1.key }.map { "<key>\($0.key)</key><data>\(Data($0.value.utf8).base64EncodedString())</data>" }.joined()
    return Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>files</key><dict>\(entries)</dict><key>files2</key><dict>\(entries)</dict>\(extra)</dict></plist>
        """.utf8)
}

@Test func identicalFilesAreIdentical() {
    #expect(SignatureCheck.judge(path: "a", Data([1, 2]), Data([1, 2]), accepted: []) == .identical)
}

@Test func anAcceptedFileMayDiffer() {
    #expect(SignatureCheck.judge(path: "App.app/Assets.car", Data([1]), Data([2]), accepted: ["App.app/Assets.car"]) == .acceptedApproximately)
}

@Test func anyOtherFileMustBeTheSame() {
    #expect(!SignatureCheck.judge(path: "App.app/Info.plist", Data([1]), Data([2]), accepted: ["App.app/Assets.car"]).isAllowed)
}

@Test func aMachOMayDifferInItsSignatureAlone() {
    let a = machO(code: [1, 2, 3, 4], signature: [9, 9, 9, 9, 9, 9, 9, 9])
    let b = machO(code: [1, 2, 3, 4], signature: [7, 7, 7, 7, 7, 7, 7, 7])
    #expect(SignatureCheck.judge(path: "App.app/App", a, b, accepted: []) == .machOOnlyInSignature)
}

@Test func aMachOWhoseCodeDiffersIsDifferent() {
    let a = machO(code: [1, 2, 3, 4], signature: [9, 9, 9, 9])
    let b = machO(code: [1, 2, 3, 5], signature: [9, 9, 9, 9])
    #expect(!SignatureCheck.judge(path: "App.app/App", a, b, accepted: []).isAllowed)
}

@Test func aSignatureOfAnotherSizeAtTheSameOffsetIsOnlyTheSignature() {
    let a = machO(code: [1, 2, 3, 4], signature: [9, 9, 9, 9])
    let b = machO(code: [1, 2, 3, 4], signature: [7, 7, 7, 7, 7, 7, 7, 7])
    #expect(SignatureCheck.judge(path: "App.app/App", a, b, accepted: []) == .machOOnlyInSignature)
}

@Test func codeResourcesMayDifferInAcceptedEntriesAlone() {
    let a = plist(["Assets.car": "x", "Info.plist": "i"]), b = plist(["Assets.car": "y", "Info.plist": "i"])
    #expect(SignatureCheck.judge(path: "Payload/App.app/_CodeSignature/CodeResources", a, b, accepted: ["Payload/App.app/Assets.car"])
        == .codeResourcesOnlyOverAccepted(["Assets.car"]))
}

@Test func codeResourcesDifferingInAnotherEntryAreDifferent() {
    let a = plist(["Assets.car": "x", "Info.plist": "i"]), b = plist(["Assets.car": "x", "Info.plist": "j"])
    #expect(!SignatureCheck.judge(path: "Payload/App.app/_CodeSignature/CodeResources", a, b, accepted: ["Payload/App.app/Assets.car"]).isAllowed)
}

@Test func codeResourcesDifferingElsewhereAreDifferent() {
    let a = plist(["Assets.car": "x"], extra: "<key>rules</key><dict><key>a</key><true/></dict>")
    let b = plist(["Assets.car": "x"], extra: "<key>rules</key><dict><key>a</key><false/></dict>")
    #expect(!SignatureCheck.judge(path: "Payload/App.app/_CodeSignature/CodeResources", a, b, accepted: []).isAllowed)
}

@Test func filesOnOneSideOnlyAreDifferent() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("x"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("y"), withIntermediateDirectories: true)
    try Data([1]).write(to: root.appendingPathComponent("x/a"))
    try Data([1]).write(to: root.appendingPathComponent("y/a"))
    try Data([2]).write(to: root.appendingPathComponent("y/b"))
    let findings = try SignatureCheck.check(xcode: root.appendingPathComponent("x").path, ours: root.appendingPathComponent("y").path, accepted: [])
    #expect(findings.map(\.path) == ["a", "b"])
    #expect(findings[0].verdict == .identical)
    #expect(!findings[1].verdict.isAllowed)
}

@Test func aLinkIsJudgedByWhereItLeads() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("signature-check-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    func app(_ name: String, links: [String: String]) throws -> String {
        let folder = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Versions/A"), withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("Versions/A/Kit"))
        for (link, target) in links {
            try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent(link).path, withDestinationPath: target)
        }
        return folder.path
    }
    let xcode = try app("xcode", links: ["Versions/Current": "A", "gone": "nowhere"])
    let same = try app("same", links: ["Versions/Current": "A", "gone": "nowhere"])
    let moved = try app("moved", links: ["Versions/Current": "../Versions/A", "gone": "nowhere"])
    let without = try app("without", links: ["Versions/Current": "A"])
    #expect(try SignatureCheck.check(xcode: xcode, ours: same, accepted: []).allSatisfy { $0.verdict == .identical })
    #expect(try SignatureCheck.check(xcode: xcode, ours: moved, accepted: []).filter { !$0.verdict.isAllowed }.map(\.path) == ["Versions/Current"])
    #expect(try SignatureCheck.check(xcode: xcode, ours: without, accepted: []).filter { !$0.verdict.isAllowed }.map(\.path) == ["gone"])
}
