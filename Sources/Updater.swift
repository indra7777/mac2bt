import Foundation
import AppKit

enum UpdateCheckResult {
    case upToDate(current: String)
    case updateAvailable(current: String, latest: String, notes: String)
    case error(String)
}

/// Lightweight GitHub / git updater for Mac2BT.
enum Updater {
    static let repoSlug = "indra7777/mac2bt"
    static let repoDir  = "/Users/jamamacbook/Projects/mac2bt"
    private static var latestZipURL: URL?

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.6.7"
    }

    static func checkForUpdates(completion: @escaping (UpdateCheckResult) -> Void) {
        // 1. Try GitHub Releases API first (for tagged public releases)
        guard let url = URL(string: "https://api.github.com/repos/\(repoSlug)/releases/latest") else {
            completion(.error("Invalid update URL"))
            return
        }

        var req = URLRequest(url: url, timeoutInterval: 6)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: req) { data, response, err in
            if let http = response as? HTTPURLResponse, http.statusCode == 200,
               let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = json["tag_name"] as? String {
                let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                let notes = (json["body"] as? String) ?? ""
                if let assets = json["assets"] as? [[String: Any]],
                   let zipAsset = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".zip") == true }),
                   let dl = zipAsset["browser_download_url"] as? String {
                    latestZipURL = URL(string: dl)
                }
                DispatchQueue.main.async {
                    if isVersion(latest, newerThan: currentVersion) {
                        completion(.updateAvailable(current: currentVersion, latest: latest, notes: notes))
                    } else {
                        completion(.upToDate(current: currentVersion))
                    }
                }
                return
            }

            // 2. Fallback for private repo: check local git remote commits ahead on origin/main
            DispatchQueue.global(qos: .utility).async {
                let ahead = checkLocalGitUpdates()
                DispatchQueue.main.async {
                    completion(ahead)
                }
            }
        }.resume()
    }

    private static func checkLocalGitUpdates() -> UpdateCheckResult {
        guard FileManager.default.fileExists(atPath: "\(repoDir)/.git") else {
            return .upToDate(current: currentVersion)
        }
        _ = runShell("/usr/bin/git", ["-C", repoDir, "fetch", "origin", "main", "--quiet"])
        let (code, out) = runShell("/usr/bin/git", ["-C", repoDir, "rev-list", "--count", "HEAD..origin/main"])
        if code == 0, let count = Int(out.trimmingCharacters(in: .whitespacesAndNewlines)), count > 0 {
            return .updateAvailable(current: currentVersion, latest: "\(currentVersion)+\(count)", notes: "\(count) new commit(s) on GitHub main")
        }
        return .upToDate(current: currentVersion)
    }

    /// Updates via GitHub Release zip (works for Homebrew/standalone installs) or local git + build.sh, then relaunches cleanly.
    static func pullRebuildAndRelaunch(onError: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let zipURL = latestZipURL, installFromReleaseZip(zipURL) {
                relaunchUpdatedApp()
                return
            }

            guard FileManager.default.fileExists(atPath: "\(repoDir)/.git") else {
                DispatchQueue.main.async { onError("No release zip or local repo found. Run: brew upgrade --cask mac2bt") }
                return
            }

            let (pullCode, pullOut) = runShell("/usr/bin/git", ["-C", repoDir, "pull", "--ff-only", "origin", "main"])
            guard pullCode == 0 else {
                DispatchQueue.main.async { onError("git pull failed: \(pullOut)") }
                return
            }

            let (buildCode, buildOut) = runShell("/bin/zsh", ["\(repoDir)/build.sh"])
            guard buildCode == 0 else {
                DispatchQueue.main.async { onError("build.sh failed: \(buildOut)") }
                return
            }

            relaunchUpdatedApp()
        }
    }

    private static func installFromReleaseZip(_ url: URL) -> Bool {
        let tmpZip = "/tmp/Mac2BT-update.zip"
        let tmpDir = "/tmp/Mac2BT-update"
        _ = runShell("/bin/rm", ["-rf", tmpZip, tmpDir])
        let (dlCode, _) = runShell("/usr/bin/curl", ["-fsSL", "-L", url.absoluteString, "-o", tmpZip])
        guard dlCode == 0 else { return false }

        let (unzipCode, _) = runShell("/usr/bin/ditto", ["-x", "-k", tmpZip, tmpDir])
        guard unzipCode == 0,
              FileManager.default.fileExists(atPath: "\(tmpDir)/Mac2BT.app/Contents/MacOS/Mac2BT") else {
            return false
        }

        let (rmCode, _) = runShell("/bin/rm", ["-rf", "/Applications/Mac2BT.app"])
        guard rmCode == 0 else { return false }
        let (cpCode, _) = runShell("/bin/cp", ["-R", "\(tmpDir)/Mac2BT.app", "/Applications/Mac2BT.app"])
        _ = runShell("/bin/rm", ["-rf", tmpZip, tmpDir])
        return cpCode == 0
    }

    private static func relaunchUpdatedApp() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; open -n -a /Applications/Mac2BT.app"
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/zsh")
        relaunch.arguments = ["-c", script]
        try? relaunch.run()

        DispatchQueue.main.async {
            NSApplication.shared.terminate(nil)
        }
    }

    private static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").compactMap { Int($0) }
        let pb = b.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(pa.count, pb.count) {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb }
        }
        return false
    }

    @discardableResult
    private static func runShell(_ exe: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (1, error.localizedDescription)
        }
    }
}
