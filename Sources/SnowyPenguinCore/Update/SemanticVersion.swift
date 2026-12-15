import Foundation

/// Small semantic-version value used to compare the running app with a GitHub release tag.
/// Accepts `1.2.3`, `v1.2.3`, `1.2`, `v2` and optional `-prerelease` suffixes.
public struct SemanticVersion: Equatable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        guard !text.isEmpty else { return nil }

        let parts = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numericPart = String(parts[0])
        let suffix = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil

        let components = numericPart.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard !components.isEmpty, components.count <= 3 else { return nil }

        var numbers: [Int] = []
        for component in components {
            guard let value = Int(component), value >= 0 else { return nil }
            numbers.append(value)
        }
        while numbers.count < 3 {
            numbers.append(0)
        }

        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = numbers[2]
        self.prerelease = suffix
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (nil, _):
            // A final release is newer than any pre-release of the same core version.
            return false
        case (_, nil):
            return true
        case let (left?, right?):
            return left.compare(right, options: [.numeric]) == .orderedAscending
        }
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        if let prerelease {
            return "\(core)-\(prerelease)"
        }
        return core
    }
}
