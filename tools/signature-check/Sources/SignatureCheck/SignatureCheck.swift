import Foundation

/// Whether an app built with rules_applejuice differs from Xcode's only where it may: by the files
/// rules_applecross's xcode_equivalence.py accepted as approximately equal (Icon Composer rasters: `accepted`), and by
/// the signatures over them. A symbolic link must lead where Xcode's does. Every other file must be byte for byte Xcode's,
/// except:
/// - a bundle's `_CodeSignature/CodeResources`, which may differ only in the entries for accepted files (their hashes),
///   every other key and entry the same;
/// - a Mach-O file with a code signature, which may differ only in that signature: the same bytes before it, the
///   signature at the same offset (its size, and __LINKEDIT's, may differ).
public enum SignatureCheck {
    public struct Finding: Equatable, Sendable, CustomStringConvertible {
        public var path: String
        public var verdict: Verdict
        public var description: String { "\(verdict.isAllowed ? "ok" : "DIFFERENT"): \(path): \(verdict)" }
    }

    public enum Verdict: Equatable, Sendable, CustomStringConvertible {
        case identical
        case acceptedApproximately
        case codeResourcesOnlyOverAccepted([String])
        case machOOnlyInSignature
        case different(String)

        public var isAllowed: Bool { if case .different = self { false } else { true } }
        public var description: String {
            switch self {
            case .identical: "identical"
            case .acceptedApproximately: "an Icon Composer raster, accepted approximately (xcode_equivalence.py)"
            case .codeResourcesOnlyOverAccepted(let keys): "differs only in the entries of \(keys.joined(separator: ", "))"
            case .machOOnlyInSignature: "identical but for its code signature"
            case .different(let why): why
            }
        }
    }

    /// Every file of `xcode` and `ours` (two unpacked apps or IPAs), judged; `accepted` are paths relative to them.
    public static func check(xcode: String, ours: String, accepted: Set<String>) throws -> [Finding] {
        let left = try files(below: xcode), right = try files(below: ours)
        var findings: [Finding] = []
        for path in Set(left).union(right).sorted() {
            guard left.contains(path) else { findings.append(.init(path: path, verdict: .different("only in ours"))); continue }
            guard right.contains(path) else { findings.append(.init(path: path, verdict: .different("only in Xcode's"))); continue }
            let links = (link(xcode + "/" + path), link(ours + "/" + path))
            if links != (nil, nil) {
                let (theirs, own) = (links.0.map { "a link to \($0)" } ?? "a file", links.1.map { "a link to \($0)" } ?? "a file")
                findings.append(.init(path: path, verdict: links.0 == links.1 ? .identical : .different("\(theirs) in Xcode's, \(own) in ours")))
                continue
            }
            let a = try Data(contentsOf: URL(fileURLWithPath: xcode + "/" + path))
            let b = try Data(contentsOf: URL(fileURLWithPath: ours + "/" + path))
            findings.append(.init(path: path, verdict: judge(path: path, a, b, accepted: accepted)))
        }
        return findings
    }

    static func judge(path: String, _ a: Data, _ b: Data, accepted: Set<String>) -> Verdict {
        if a == b { return .identical }
        if accepted.contains(path) { return .acceptedApproximately }
        if path.hasSuffix("_CodeSignature/CodeResources") {
            // the bundle's own paths are relative to the folder holding _CodeSignature
            let bundle = String(path.dropLast("_CodeSignature/CodeResources".count))
            let inBundle = Set(accepted.filter { $0.hasPrefix(bundle) }.map { String($0.dropFirst(bundle.count)) })
            return codeResources(a, b, accepted: inBundle)
        }
        if let verdict = machO(a, b) { return verdict }
        return .different("its bytes differ")
    }

    /// Two CodeResources property lists: the same but for the entries of `accepted` paths (in `files` and `files2`).
    static func codeResources(_ a: Data, _ b: Data, accepted: Set<String>) -> Verdict {
        guard let x = try? PropertyListSerialization.propertyList(from: a, format: nil) as? [String: Any],
              let y = try? PropertyListSerialization.propertyList(from: b, format: nil) as? [String: Any] else {
            return .different("not a property list")
        }
        var differing: Set<String> = []
        for key in Set(x.keys).union(y.keys).sorted() {
            if key == "files" || key == "files2", let u = x[key] as? [String: Any], let v = y[key] as? [String: Any] {
                for entry in Set(u.keys).union(v.keys).sorted() where !same(u[entry], v[entry]) {
                    if !accepted.contains(entry) { return .different("its entry \(entry) differs, and that file wasn't accepted") }
                    differing.insert(entry)
                }
            } else if !same(x[key], y[key]) {
                return .different("its \(key) differs")
            }
        }
        return differing.isEmpty ? .identical : .codeResourcesOnlyOverAccepted(differing.sorted())
    }

    /// Two property list values the same (dictionaries, arrays, data, strings, numbers, booleans, dates).
    static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x as [String: Any], y as [String: Any]):
            return x.count == y.count && x.allSatisfy { same($0.value, y[$0.key]) }
        case let (x as [Any], y as [Any]):
            return x.count == y.count && zip(x, y).allSatisfy { same($0, $1) }
        case let (x as Data, y as Data): return x == y
        case let (x as String, y as String): return x == y
        case let (x as Bool, y as Bool): return x == y
        case let (x as Int, y as Int): return x == y
        case let (x as Double, y as Double): return x == y
        case let (x as Date, y as Date): return x == y
        default: return false
        }
    }

    /// Two thin 64-bit Mach-O files with code signatures, the same but for the signature: nil if they aren't such files.
    static func machO(_ a: Data, _ b: Data) -> Verdict? {
        guard let x = unsigned(a), let y = unsigned(b) else { return nil }
        guard x.offset == y.offset else { return .different("its code signature is at another offset (\(x.offset), \(y.offset))") }
        return x.bytes == y.bytes ? .machOOnlyInSignature : .different("its code (before the signature) differs")
    }

    /// A thin 64-bit Mach-O's bytes before its code signature, with the signature's size and __LINKEDIT's sizes zeroed
    /// (what a signature of another size changes), and the signature's offset; nil without one.
    static func unsigned(_ data: Data) -> (bytes: Data, offset: Int)? {
        var bytes = [UInt8](data)
        func u32(_ at: Int) -> UInt32 { bytes[at..<at + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) } }
        func zero(_ at: Int, _ count: Int) { for i in at..<at + count { bytes[i] = 0 } }
        guard bytes.count >= 32, u32(0) == 0xfeedfacf else { return nil }
        let commands = Int(u32(16))
        var at = 32, signature: Int?
        for _ in 0..<commands {
            guard at + 8 <= bytes.count else { return nil }
            let command = u32(at), size = Int(u32(at + 4))
            guard size >= 8, at + size <= bytes.count else { return nil }
            if command == 0x1d, size >= 16 {  // LC_CODE_SIGNATURE: dataoff, datasize
                signature = Int(u32(at + 8))
                zero(at + 12, 4)
            }
            if command == 0x19, size >= 72, Array(bytes[at + 8..<at + 18]) == Array("__LINKEDIT".utf8) {  // LC_SEGMENT_64
                zero(at + 32, 8)  // vmsize
                zero(at + 48, 8)  // filesize
            }
            at += size
        }
        guard let signature, signature <= bytes.count else { return nil }
        return (Data(bytes[0..<signature]), signature)
    }

    /// Every file and every symbolic link below `root`, relative to it: a link that leads to a folder or to nothing included.
    static func files(below root: String) throws -> Set<String> {
        guard let walker = FileManager.default.enumerator(atPath: root) else { throw CocoaError(.fileNoSuchFile) }
        var found: Set<String> = []
        while let relative = walker.nextObject() as? String {
            let path = root + "/" + relative
            var directory: ObjCBool = false
            if link(path) != nil || (FileManager.default.fileExists(atPath: path, isDirectory: &directory) && !directory.boolValue) {
                found.insert(relative)
            }
        }
        return found
    }

    /// Where the symbolic link at `path` leads, as written in it; nil for anything else.
    static func link(_ path: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: path) }
}
