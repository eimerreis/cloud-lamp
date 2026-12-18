import CryptoKit
import Foundation

/// A firmware release published on GitHub by the release workflow
/// (`.github/workflows/release.yml`): `cloud-lamp-<version>.bin` + `manifest.json`.
struct FirmwareRelease: Equatable {
    var version: String
    var notes: String?
    var manifestURL: URL
    var binaryURL: URL

    static let latestURL = URL(string: "https://api.github.com/repos/eimerreis/cloud-lamp/releases/latest")!

    /// Fetches the latest (non-prerelease) release. Returns nil if none is published.
    static func fetchLatest() async throws -> FirmwareRelease? {
        var request = URLRequest(url: latestURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else { throw FirmwareDownloadError.http(status) }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(GitHubRelease.self, from: data)
        guard let manifest = release.assets.first(where: { $0.name == "manifest.json" }),
              let binary = release.assets.first(where: { $0.name.hasSuffix(".bin") }) else {
            throw FirmwareDownloadError.missingAssets
        }
        return FirmwareRelease(
            version: FirmwareVersion.strip(release.tagName),
            notes: release.body,
            manifestURL: manifest.browserDownloadUrl,
            binaryURL: binary.browserDownloadUrl
        )
    }

    /// Downloads manifest and image and checks size and SHA-256 against the manifest.
    func download() async throws -> FirmwareImage {
        let (manifestData, manifestResponse) = try await URLSession.shared.data(from: manifestURL)
        try Self.checkOK(manifestResponse)
        let manifest = try JSONDecoder().decode(FirmwareManifest.self, from: manifestData)

        let (image, imageResponse) = try await URLSession.shared.data(from: binaryURL)
        try Self.checkOK(imageResponse)

        guard image.count == manifest.size else { throw FirmwareDownloadError.sizeMismatch }
        let digest = Data(SHA256.hash(data: image))
        guard digest.hexString == manifest.sha256.lowercased() else { throw FirmwareDownloadError.checksumMismatch }
        guard image.first == 0xE9 else { throw FirmwareDownloadError.notAnImage }  // ESP image magic
        return FirmwareImage(version: manifest.version, data: image, sha256: digest)
    }

    private static func checkOK(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw FirmwareDownloadError.http(status) }
    }
}

/// A downloaded, verified firmware image.
struct FirmwareImage {
    var version: String
    var data: Data
    var sha256: Data
}

/// `manifest.json` written by the release workflow.
struct FirmwareManifest: Decodable {
    var version: String
    var size: Int
    var sha256: String
}

private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        var name: String
        var browserDownloadUrl: URL
    }

    var tagName: String
    var body: String?
    var assets: [Asset]
}

enum FirmwareDownloadError: LocalizedError {
    case http(Int)
    case missingAssets
    case sizeMismatch
    case checksumMismatch
    case notAnImage

    var errorDescription: String? {
        switch self {
        case .http(let status): "GitHub answered with HTTP \(status)."
        case .missingAssets: "The latest release has no firmware file."
        case .sizeMismatch, .checksumMismatch: "The downloaded firmware is damaged. Try again."
        case .notAnImage: "The release file is not lamp firmware."
        }
    }
}

/// Semantic version comparison for tags like `v1.2.3` / `1.2.3`.
enum FirmwareVersion {
    static func strip(_ tag: String) -> String {
        tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    }

    /// Numeric components, ignoring pre-release/build suffixes. nil for e.g. "dev".
    static func components(_ version: String) -> [Int]? {
        let core = strip(version).split(whereSeparator: { $0 == "-" || $0 == "+" }).first ?? ""
        let parts = core.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }
    }

    /// True if `latest` should be offered over `installed`. Unknown or
    /// non-release installed versions (e.g. "dev") always get the offer.
    static func isNewer(_ latest: String, than installed: String?) -> Bool {
        guard let new = components(latest) else { return false }
        guard let installed, let old = components(installed) else { return true }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}

extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
