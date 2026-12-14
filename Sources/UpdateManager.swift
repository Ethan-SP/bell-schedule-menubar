import AppKit
import CryptoKit
import Foundation
import SwiftUI

private enum UpdateConfiguration {
    static let owner = "Ethan-SP"
    static let repository = "bell-schedule-menubar"
    static let bundleIdentifier = "school.npa.BellScheduleMenuBar"
    static let assetName = "BellSchedule.app.zip"
    static let checkInterval: TimeInterval = 24 * 60 * 60
}

private struct GitHubRelease: Decodable {
    let tag_name: String
    let html_url: URL
    let prerelease: Bool
    let draft: Bool
    let assets: [GitHubReleaseAsset]
}

private struct GitHubReleaseAsset: Decodable {
    let name: String
    let browser_download_url: URL
    let digest: String?
    let size: Int
}

struct AppUpdate {
    let version: String
    let downloadURL: URL
    let releaseURL: URL
    let digest: String
}

struct UpdateNotice: Identifiable {
    enum Kind { case available, upToDate, failure }

    let id = UUID()
    let kind: Kind
    let version: String?
    let message: String?
}

@MainActor
final class UpdateManager: ObservableObject {
    @Published private(set) var availableUpdate: AppUpdate?
    @Published private(set) var isInstalling = false
    @Published var notice: UpdateNotice?

    private let defaults = UserDefaults.standard

    init() {
        Task { await checkForUpdates() }
    }

    func checkForUpdates(force: Bool = false) async {
        if !force,
           let lastCheck = defaults.object(forKey: "lastGitHubUpdateCheck") as? Date,
           Date().timeIntervalSince(lastCheck) < UpdateConfiguration.checkInterval {
            return
        }

        defer { defaults.set(Date(), forKey: "lastGitHubUpdateCheck") }
        do {
            var request = URLRequest(
                url: URL(string: "https://api.github.com/repos/\(UpdateConfiguration.owner)/\(UpdateConfiguration.repository)/releases/latest")!,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 12
            )
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("BellScheduleMenuBar/1", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await fetch(request)
            guard let http = response as? HTTPURLResponse else { throw UpdateError.invalidResponse }
            guard http.statusCode == 200 else {
                if force { notice = UpdateNotice(kind: .failure, version: nil, message: "GitHub couldn’t be reached or no release has been published yet.") }
                return
            }
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            guard !release.draft, !release.prerelease,
                  let currentVersion = ReleaseVersion(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"),
                  let latestVersion = ReleaseVersion(release.tag_name), latestVersion > currentVersion else {
                if force { notice = UpdateNotice(kind: .upToDate, version: nil, message: "You’re running the latest version.") }
                return
            }
            guard let asset = release.assets.first(where: { $0.name == UpdateConfiguration.assetName }),
                  let digest = asset.digest, digest.lowercased().hasPrefix("sha256:") else {
                if force { notice = UpdateNotice(kind: .failure, version: nil, message: "The latest release is missing its verified app archive.") }
                return
            }
            availableUpdate = AppUpdate(
                version: latestVersion.description,
                downloadURL: asset.browser_download_url,
                releaseURL: release.html_url,
                digest: String(digest.dropFirst("sha256:".count)).lowercased()
            )
            notice = UpdateNotice(kind: .available, version: latestVersion.description, message: nil)
        } catch {
            if force { notice = UpdateNotice(kind: .failure, version: nil, message: "Couldn’t check GitHub for updates. Check your internet connection and try again.") }
        }
    }

    func installAvailableUpdate() async {
        guard let update = availableUpdate, !isInstalling else { return }
        isInstalling = true
        defer { isInstalling = false }
        do {
            try await install(update)
        } catch {
            notice = UpdateNotice(kind: .failure, version: nil, message: error.localizedDescription)
        }
    }

    private func install(_ update: AppUpdate) async throws {
        guard Self.isGitHubURL(update.downloadURL) else { throw UpdateError.invalidDownloadURL }
        let appURL = Bundle.main.bundleURL.standardizedFileURL
        let installDirectory = appURL.deletingLastPathComponent()
        guard Self.canWrite(in: installDirectory) else { throw UpdateError.unwritableInstallLocation }

        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BellScheduleUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        var helperOwnsWorkDirectory = false
        defer {
            if !helperOwnsWorkDirectory { try? FileManager.default.removeItem(at: workDirectory) }
        }

        var request = URLRequest(url: update.downloadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("BellScheduleMenuBar/1", forHTTPHeaderField: "User-Agent")
        let archiveURL = workDirectory.appendingPathComponent(UpdateConfiguration.assetName)
        let response: URLResponse = try await withCheckedThrowingContinuation { continuation in
            URLSession.shared.downloadTask(with: request) { temporary, response, error in
                do {
                    if let error { throw error }
                    guard let temporary, let response else { throw UpdateError.downloadFailed }
                    try FileManager.default.moveItem(at: temporary, to: archiveURL)
                    continuation.resume(returning: response)
                } catch { continuation.resume(throwing: error) }
            }.resume()
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let finalURL = http.url, Self.isGitHubURL(finalURL) else { throw UpdateError.downloadFailed }
        let archiveData = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        guard !archiveData.isEmpty, archiveData.count <= 200_000_000 else { throw UpdateError.invalidArchive }
        let actualDigest = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
        guard actualDigest == update.digest else { throw UpdateError.checksumMismatch }


        try Self.run("/usr/bin/ditto", arguments: ["-x", "-k", archiveURL.path, workDirectory.path])

        let stagedApp = workDirectory.appendingPathComponent("BellSchedule.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: stagedApp.appendingPathComponent("Contents/MacOS/BellSchedule").path),
              let bundle = Bundle(url: stagedApp),
              bundle.bundleIdentifier == UpdateConfiguration.bundleIdentifier,
              let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
              ReleaseVersion(version)?.description == update.version else { throw UpdateError.invalidArchive }

        let backupURL = installDirectory.appendingPathComponent(".BellSchedule-old-\(UUID().uuidString).app")
        let scriptURL = workDirectory.appendingPathComponent("replace-app.sh")
        let script = #"""
        #!/bin/sh
        set -u
        while /bin/kill -0 "$UPDATE_PROCESS_ID" 2>/dev/null; do /bin/sleep 0.25; done
        if /bin/mv "$UPDATE_DESTINATION" "$UPDATE_BACKUP" 2>/dev/null && /usr/bin/ditto "$UPDATE_STAGED_APP" "$UPDATE_DESTINATION"; then
            /bin/rm -rf "$UPDATE_BACKUP"
            /usr/bin/open "$UPDATE_DESTINATION"
        else
            /bin/rm -rf "$UPDATE_DESTINATION"
            if [ -d "$UPDATE_BACKUP" ]; then /bin/mv "$UPDATE_BACKUP" "$UPDATE_DESTINATION"; fi
            /usr/bin/open "$UPDATE_DESTINATION"
        fi
        /bin/rm -rf "$UPDATE_WORK_DIRECTORY"
        """#
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptURL.path]
        helper.environment = ProcessInfo.processInfo.environment.merging([
            "UPDATE_PROCESS_ID": String(ProcessInfo.processInfo.processIdentifier),
            "UPDATE_DESTINATION": appURL.path,
            "UPDATE_BACKUP": backupURL.path,
            "UPDATE_STAGED_APP": stagedApp.path,
            "UPDATE_WORK_DIRECTORY": workDirectory.path
        ]) { _, new in new }
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
        helperOwnsWorkDirectory = true
        NSApplication.shared.terminate(nil)
    }

    private static func canWrite(in directory: URL) -> Bool {
        let probe = directory.appendingPathComponent(".bell-schedule-write-test-\(UUID().uuidString)")
        do {
            try Data().write(to: probe, options: .atomic)
            try FileManager.default.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }

    private static func isGitHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    private static func run(_ executable: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.invalidArchive }
    }
}

private struct ReleaseVersion: Comparable, CustomStringConvertible {
    let components: [Int]

    init?(_ value: String) {
        let cleaned = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let pieces = cleaned.split(separator: ".")
        guard !pieces.isEmpty, pieces.allSatisfy({ Int($0) != nil }) else { return nil }
        components = pieces.compactMap { Int($0) }
    }

    var description: String { components.map(String.init).joined(separator: ".") }

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}

private enum UpdateError: LocalizedError {
    case invalidResponse, invalidDownloadURL, downloadFailed, invalidArchive, checksumMismatch, unwritableInstallLocation

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "GitHub returned an invalid update response."
        case .invalidDownloadURL: "The update link isn’t a trusted GitHub URL."
        case .downloadFailed: "The update download failed. Try again later."
        case .invalidArchive: "The downloaded update isn’t a valid Bell Schedule app."
        case .checksumMismatch: "The update failed its integrity check and wasn’t installed."
        case .unwritableInstallLocation: "Bell Schedule is installed in a protected folder. Move it to your Applications folder or another folder you own, then try again."
        }
    }
}

// URLSession's async overloads require Monterey.
func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
    try await withCheckedThrowingContinuation { continuation in
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let data, let response, error == nil { continuation.resume(returning: (data, response)) }
            else { continuation.resume(throwing: error ?? URLError(.badServerResponse)) }
        }.resume()
    }
}
