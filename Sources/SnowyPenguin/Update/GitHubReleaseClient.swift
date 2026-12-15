import Foundation
import SnowyPenguinCore

struct UpdateRelease: Equatable {
    let version: SemanticVersion
    let tag: String
    let title: String
    let notes: String
    let zipURL: URL
    let checksumURL: URL?
}

enum UpdateError: LocalizedError {
    case invalidResponse
    case httpStatus(Int, String)
    case releaseHasNoComparableVersion(String)
    case missingAsset(String)
    case checksumMissing
    case checksumInvalid(expected: String, actual: String)
    case notAnAppBundle
    case invalidBundle(String)
    case installationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Некоректна відповідь сервера оновлень."
        case .httpStatus(_, let message):
            return message
        case .releaseHasNoComparableVersion(let tag):
            return "Тег релізу «\(tag)» не схожий на версію (очікується, наприклад, v1.2.3)."
        case .missingAsset(let name):
            return "У релізі немає файлу \(name)."
        case .checksumMissing:
            return "У релізі немає SHA-256; автоматичне оновлення скасовано."
        case .checksumInvalid(let expected, let actual):
            return "SHA-256 не збігається (очікували \(expected), отримали \(actual)). Оновлення скасовано."
        case .notAnAppBundle:
            return "Архів оновлення не містить SnowyPenguin.app."
        case .invalidBundle(let reason):
            return "Некоректний пакунок оновлення: \(reason)"
        case .installationFailed(let reason):
            return reason
        }
    }
}

/// Minimal GitHub Releases client. The repository is private by default, so requests carry an
/// optional bearer token. A token is not needed if the repository/releases are made public.
struct GitHubReleaseClient {
    let owner: String
    let repo: String
    var session: URLSession = .shared

    static let zipAssetName = "SnowyPenguin-macOS.zip"
    static let checksumAssetName = "SnowyPenguin-macOS.zip.sha256"

    private struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    private struct ReleasePayload: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case assets
        }
    }

    func latestRelease(token: String?) async throws -> UpdateRelease {
        let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
        let data = try await apiRequest(
            url: url,
            token: token,
            accept: "application/vnd.github+json",
            notFoundMessage: "Репозиторій приватний або релізів ще немає. Додайте токен GitHub у налаштуваннях або виконайте `gh auth login`."
        )
        let payload = try JSONDecoder().decode(ReleasePayload.self, from: data)

        guard let version = SemanticVersion(payload.tagName) else {
            throw UpdateError.releaseHasNoComparableVersion(payload.tagName)
        }
        guard let zipAsset = payload.assets.first(where: { $0.name == Self.zipAssetName }) else {
            throw UpdateError.missingAsset(Self.zipAssetName)
        }
        let checksumAsset = payload.assets.first(where: { $0.name == Self.checksumAssetName })

        return UpdateRelease(
            version: version,
            tag: payload.tagName,
            title: payload.name ?? payload.tagName,
            notes: payload.body ?? "",
            zipURL: zipAsset.browserDownloadURL,
            checksumURL: checksumAsset?.browserDownloadURL
        )
    }

    /// Downloads a release asset (zip or checksum text). Redirects to the signed asset URL are
    /// followed automatically by URLSession.
    func download(url: URL, token: String?) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.setValue("SnowyPenguin-Updater", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw UpdateError.httpStatus(http.statusCode, "Не вдалося завантажити файл оновлення (HTTP \(http.statusCode)).")
        }
        return data
    }

    private func apiRequest(url: URL, token: String?, accept: String, notFoundMessage: String) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("SnowyPenguin-Updater", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        if (200..<300).contains(http.statusCode) {
            return data
        }
        if http.statusCode == 404 {
            throw UpdateError.httpStatus(404, notFoundMessage)
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw UpdateError.httpStatus(
                http.statusCode,
                "GitHub відхилив доступ (HTTP \(http.statusCode)). Перевірте токен із доступом на читання репозиторію."
            )
        }
        throw UpdateError.httpStatus(http.statusCode, "GitHub API повернув помилку HTTP \(http.statusCode).")
    }

    /// Extracts the first 64-character hex SHA-256 digest from a `shasum -a 256` file.
    static func parseChecksum(_ text: String) -> String? {
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let token = String(line)
                .trimmingCharacters(in: .whitespaces)
                .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "*" })
                .first
                .map(String.init) ?? ""
            let lower = token.lowercased()
            if lower.count == 64, lower.allSatisfy({ $0.isHexDigit }) {
                return lower
            }
        }
        return nil
    }
}
