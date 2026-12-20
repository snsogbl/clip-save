//
//  UpdateChecker.swift
//  职责：GitHub Releases 版本检查与自动更新（方案与墨截一致，仅用于 GitHub 分发的 Developer ID 包）。
//  - 启动后最多每 24 小时自动检查一次；发现新版本自动下载、验证签名、替换安装并重启
//  - 设置面板「通用 → 版本与更新」的所有结果/进度/错误都内联显示，不弹窗
//  - 替换前校验新包签名必须是同一 Developer ID / Team ID，且安装到当前 App 所在路径
//  - 仅请求公开的 GitHub Releases API 与 Release 资源，不上传任何本机数据
//  - App Store 版本（存在实际 _MASReceipt 收据）不自动检查；开发版 .dev 只检查不替换
//

import AppKit
import Combine
import Foundation

struct UpdateReleaseInfo: Equatable, Sendable {
    /// 归一化后的版本号，如 1.0.5
    let version: String
    let tagName: String
    let htmlURL: URL
    let zipURL: URL?
    let dmgURL: URL?
    let notes: String
}

/// 更新状态（全部内联显示在设置页，不弹窗）
enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(latestTag: String)
    case available(version: String, tagName: String, canAutoInstall: Bool)
    case downloading(version: String, tagName: String, progress: Double?)
    case verifying(version: String, tagName: String)
    case waitingToInstall(version: String, tagName: String)
    case installing(version: String, tagName: String)
    case failed(String)
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    @Published private(set) var isChecking = false
    @Published private(set) var status: UpdateStatus = .idle

    /// 由 AppCoordinator 注入：当前是否正在截图/滚屏/录制，自动安装需要等待空闲
    var isBusyProvider: (() -> Bool)?

    private let releasesAPI = URL(string: "https://api.github.com/repos/snsogbl/clip-save/releases/latest")!
    private let defaults = UserDefaults.standard
    private let expectedTeamID = "XP7EW6684X"

    private enum Keys {
        static let lastAutoCheckAt = "update.lastAutoCheckAt"
        static let lastNotifiedVersion = "update.lastNotifiedVersion"
    }

    private enum CheckResult {
        case upToDate(latestTag: String)
        case updateAvailable(UpdateReleaseInfo)
        case failed(String)
    }

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        let tag_name: String
        let name: String?
        let html_url: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?
    }

    private struct GitHubError: Decodable {
        let message: String
    }

    private enum UpdateError: LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self {
            case .message(let text): return text
            }
        }
    }

    private init() {}

    // MARK: - 当前版本与运行环境

    nonisolated static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    nonisolated static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    nonisolated static var currentVersionDisplay: String {
        let build = currentBuild.trimmingCharacters(in: .whitespacesAndNewlines)
        return build.isEmpty ? currentVersion : "\(currentVersion) (\(build))"
    }

    /// 是否为 App Store 安装包（存在实际收据文件）；App Store 版本由系统更新，不查询 GitHub。
    /// 注意：macOS 上非 App Store 应用的 appStoreReceiptURL 也可能返回一个不存在的 URL，
    /// 必须检查收据文件是否真实存在。
    nonisolated static var isAppStoreBuild: Bool {
        let receipt = Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("_MASReceipt", isDirectory: true)
            .appendingPathComponent("receipt", isDirectory: false)
        return FileManager.default.fileExists(atPath: receipt.path)
    }

    /// 开发版（com.snso.screenshot.dev）不执行自动替换，避免把 Dev 覆盖成正式版
    nonisolated static var isDevelopmentBuild: Bool {
        (Bundle.main.bundleIdentifier ?? "").hasSuffix(".dev")
    }

    /// 是否支持自动下载并替换安装
    nonisolated static var supportsAutoInstall: Bool {
        !isAppStoreBuild && !isDevelopmentBuild && currentVersion != "0"
    }

    /// 是否有正在进行的检查/下载/安装流程
    var isBusy: Bool {
        switch status {
        case .checking, .downloading, .verifying, .waitingToInstall, .installing:
            return true
        default:
            return false
        }
    }

    /// 写入非敏感更新日志，便于排查网络/签名/安装问题（不记录凭据或用户内容）
    private func log(_ message: String) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("ClipSave", isDirectory: true)
        let url = dir.appendingPathComponent("update.log")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line = "\(formatter.string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - 自动检查

    /// 启动后调度一次自动检查；距离上次检查不足 24 小时则跳过
    func scheduleAutomaticCheckIfNeeded() {
        guard !Self.isAppStoreBuild else { return }
        let now = Date().timeIntervalSince1970
        let last = defaults.double(forKey: Keys.lastAutoCheckAt)
        if last > 0, now - last < 24 * 3600 { return }

        // 稍等片刻再请求，避免和启动瞬间的菜单栏/权限状态刷新抢资源
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            Task { @MainActor in
                await self?.performAutomaticCheck()
            }
        }
    }

    private func performAutomaticCheck() async {
        guard !isBusy, !Self.isAppStoreBuild else { return }
        isChecking = true
        status = .checking
        let result = await fetchLatestRelease()
        isChecking = false
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastAutoCheckAt)

        switch result {
        case .upToDate:
            // 后台自动检查已是最新时保持安静，不显示提示
            if status == .checking { status = .idle }
        case .updateAvailable(let release):
            await handleUpdateAvailable(release, userInitiated: false)
        case .failed:
            // 后台自动检查失败不打扰用户，设置页手动检查可查看错误
            if status == .checking { status = .idle }
        }
    }

    // MARK: - 手动检查

    /// 用户在设置中点击「检查更新」时调用：检查结果与后续进度内联显示，不弹窗
    func checkManually() async {
        guard !isBusy else { return }
        isChecking = true
        status = .checking
        let result = await fetchLatestRelease()
        isChecking = false
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastAutoCheckAt)

        switch result {
        case .upToDate(let latestTag):
            status = .upToDate(latestTag: latestTag)
        case .updateAvailable(let release):
            await handleUpdateAvailable(release, userInitiated: true)
        case .failed(let message):
            status = .failed(message)
        }
    }

    /// 发现新版本：正式 GitHub 包自动下载+安装；开发版只显示提示
    private func handleUpdateAvailable(_ release: UpdateReleaseInfo, userInitiated: Bool) async {
        if !Self.supportsAutoInstall {
            status = .available(version: release.version,
                                tagName: release.tagName,
                                canAutoInstall: false)
            if !userInitiated {
                notifyOnce(version: release.version,
                           message: "发现新版本 \(release.tagName)（开发版不自动安装）· 在设置 → 通用中查看")
            }
            return
        }

        if !userInitiated {
            notifyOnce(version: release.version,
                       message: "发现新版本 \(release.tagName)，正在自动更新…")
        }
        await downloadVerifyAndInstall(release, userInitiated: userInitiated)
    }

    private func notifyOnce(version: String, message: String) {
        let notified = defaults.string(forKey: Keys.lastNotifiedVersion)
        guard notified != version else { return }
        defaults.set(version, forKey: Keys.lastNotifiedVersion)
        ToastPresenter.shared.show(message, duration: 4.0)
    }

    // MARK: - 自动下载、验证、安装

    private func downloadVerifyAndInstall(_ release: UpdateReleaseInfo, userInitiated: Bool) async {
        guard Self.supportsAutoInstall else {
            status = .available(version: release.version, tagName: release.tagName, canAutoInstall: false)
            return
        }
        guard let zipURL = release.zipURL else {
            status = .failed("该版本没有 ZIP 自动更新包，无法自动安装。")
            return
        }
        log("start update \(release.tagName) download=\(zipURL.absoluteString) current=\(Self.currentVersionDisplay)")

        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("ClipSave-Update-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        do {
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            let zipFile = tempRoot.appendingPathComponent("update.zip")
            status = .downloading(version: release.version, tagName: release.tagName, progress: 0)

            // 下载源：优先国内可访问的 gh-proxy.com，连接失败/超时自动回退 GitHub 直连；
            // 每个源失败后立即切换，最多整体重试 3 轮。
            let sources = Self.downloadSources(for: zipURL)
            var downloadError: Error?
            var downloaded = false
            outer: for attempt in 1...3 {
                for (index, sourceURL) in sources.enumerated() {
                    do {
                        let timeout: TimeInterval = index == 0 ? 25 : 90
                        log("download attempt \(attempt)/3 source=\(sourceURL.absoluteString) timeout=\(Int(timeout))s")
                        status = .downloading(version: release.version, tagName: release.tagName, progress: 0)
                        let downloader = UpdateFileDownloader()
                        try await downloader.download(from: sourceURL, to: zipFile, timeout: timeout) { [weak self] progress in
                            Task { @MainActor [weak self] in
                                guard let self,
                                      case .downloading(let v, let t, _) = self.status,
                                      v == release.version else { return }
                                self.status = .downloading(version: v, tagName: t, progress: progress)
                            }
                        }
                        downloaded = true
                        downloadError = nil
                        break outer
                    } catch {
                        downloadError = error
                        log("download attempt \(attempt)/3 source failed (\(sourceURL.absoluteString)): \(error.localizedDescription)")
                        try? fm.removeItem(at: zipFile)
                    }
                }
                if attempt < 3 {
                    status = .downloading(version: release.version, tagName: release.tagName, progress: nil)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            if !downloaded { throw downloadError ?? UpdateError.message("下载更新失败。") }

            log("download finished \(release.tagName)")
            status = .verifying(version: release.version, tagName: release.tagName)
            let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            let unzip = try await Self.runProcess("/usr/bin/ditto", ["-x", "-k", zipFile.path, extractDir.path])
            guard unzip.status == 0 else {
                throw UpdateError.message("解压更新包失败：\(unzip.output.trimmingCharacters(in: .whitespacesAndNewlines))")
            }

            let entries = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
            let apps = entries.filter { $0.pathExtension.lowercased() == "app" }
            guard apps.count == 1, let newApp = apps.first else {
                throw UpdateError.message("更新包内未找到唯一的 App。")
            }

            // 1) Bundle ID / 版本必须匹配
            guard let newInfo = Bundle(url: newApp)?.infoDictionary,
                  let newBundleID = newInfo["CFBundleIdentifier"] as? String,
                  newBundleID == Bundle.main.bundleIdentifier,
                  let newVersion = newInfo["CFBundleShortVersionString"] as? String,
                  Self.compareVersions(Self.normalizedVersion(newVersion), release.version) == .orderedSame else {
                throw UpdateError.message("更新包的应用标识或版本号不匹配，已取消安装。")
            }

            // 2) 代码签名必须有效，且与当前应用同一 Developer ID Team
            let verify = try await Self.runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--verbose=2", newApp.path])
            guard verify.status == 0 else {
                throw UpdateError.message("更新包代码签名验证失败。")
            }
            let details = try await Self.runProcess("/usr/bin/codesign", ["-dv", "--verbose=4", newApp.path])
            guard details.status == 0,
                  details.output.contains("TeamIdentifier=\(expectedTeamID)"),
                  details.output.contains("Authority=Developer ID Application") else {
                throw UpdateError.message("更新包不是由 bin yu (\(expectedTeamID)) 签名的应用，已取消安装。")
            }

            log("signature verified: \(newBundleID) \(newVersion) team=\(expectedTeamID)")
            // 3) 校验当前 App 所在位置是否可写、是否可安全替换
            let destination = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
            guard destination.pathExtension.lowercased() == "app" else {
                throw UpdateError.message("无法定位当前 App 的安装位置。")
            }
            if destination.path.contains("/AppTranslocation/") {
                throw UpdateError.message("当前 App 位于系统临时翻译路径，请先将「剪存.app」拖到「应用程序」文件夹后再更新。")
            }
            let parent = destination.deletingLastPathComponent()
            guard fm.isWritableFile(atPath: parent.path) else {
                throw UpdateError.message("没有写入 App 安装目录的权限，请将「剪存.app」移到 /Applications 后重试。")
            }

            Self.cleanupStaleUpdateArtifacts(in: parent)
            let stagingDir = parent.appendingPathComponent(".ClipSave-update-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: false)
            do {
                let stagedApp = stagingDir.appendingPathComponent(destination.lastPathComponent)
                let copy = try await Self.runProcess("/usr/bin/ditto", [newApp.path, stagedApp.path])
                guard copy.status == 0 else {
                    throw UpdateError.message("准备更新文件失败。")
                }

                // 4) 自动更新等截图/录制结束后再替换重启，避免打断正在进行的操作
                status = .waitingToInstall(version: release.version, tagName: release.tagName)
                while isBusyProvider?() ?? false {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }

                status = .installing(version: release.version, tagName: release.tagName)
                let backup = parent.appendingPathComponent(".ClipSave-old-\(UUID().uuidString).app")
                try launchUpdaterHelper(destination: destination,
                                        newApp: stagedApp,
                                        backup: backup,
                                        stagingDir: stagingDir)
                log("updater helper launched; terminating old app pid=\(ProcessInfo.processInfo.processIdentifier)")
                // 等待子进程启动后退出当前版本，由 helper 替换旧 App 并重新打开
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    NSApp.terminate(nil)
                }
            } catch {
                try? fm.removeItem(at: stagingDir)
                throw error
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            log("update failed \(release.tagName): \(message)")
            status = .failed(message)
            if !userInitiated {
                ToastPresenter.shared.show("自动更新失败：\(message)", duration: 4.0)
            }
        }
    }

    // MARK: - 安装 helper

    /// 启动独立 shell helper：等当前进程退出后，原子替换 App 并重新打开。
    /// 失败时尽量恢复旧 App；日志写入 Application Support/ClipSave/update-helper.log。
    private func launchUpdaterHelper(destination: URL,
                                     newApp: URL,
                                     backup: URL,
                                     stagingDir: URL) throws {
        let script = """
        set -u
        OLD_PID="$1"
        DEST="$2"
        NEW="$3"
        BACKUP="$4"
        STAGING="$5"
        LOG="$HOME/Library/Application Support/ClipSave/update-helper.log"
        mkdir -p "$(dirname "$LOG")" >/dev/null 2>&1 || true
        log() { printf '%s %s\\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG" 2>/dev/null || true; }

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -ge 300 ]; then
            log "timeout waiting for old process $OLD_PID to exit"
            exit 1
          fi
          sleep 0.1
        done

        rm -rf "$BACKUP" >/dev/null 2>&1 || true
        if [ -e "$DEST" ]; then
          if ! mv "$DEST" "$BACKUP" >> "$LOG" 2>&1; then
            log "failed to move old app aside: $DEST"
            exit 1
          fi
        fi

        if mv "$NEW" "$DEST" >> "$LOG" 2>&1; then
          /usr/bin/xattr -dr com.apple.quarantine "$DEST" >/dev/null 2>&1 || true
          rm -rf "$STAGING" "$BACKUP" >/dev/null 2>&1 || true
          log "updated successfully: $DEST"
          /usr/bin/open "$DEST" >> "$LOG" 2>&1
          exit 0
        else
          log "failed to move new app into place: $DEST"
          if [ -e "$BACKUP" ] && [ ! -e "$DEST" ]; then
            mv "$BACKUP" "$DEST" >/dev/null 2>&1 || true
          fi
          /usr/bin/open "$DEST" >/dev/null 2>&1 || true
          exit 1
        fi
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "ClipSaveUpdater",
            String(ProcessInfo.processInfo.processIdentifier),
            destination.path,
            newApp.path,
            backup.path,
            stagingDir.path
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    /// 自动更新下载源：优先 gh-proxy.com 加速，无法访问时回退 GitHub 原始地址
    nonisolated static func downloadSources(for originalURL: URL) -> [URL] {
        var result: [URL] = []
        if let proxied = URL(string: "https://gh-proxy.com/" + originalURL.absoluteString) {
            result.append(proxied)
        }
        result.append(originalURL)
        return result
    }

    private static func cleanupStaleUpdateArtifacts(in parent: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: parent,
                                                      includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for item in items {
            let name = item.lastPathComponent
            guard name.hasPrefix(".ClipSave-update-") || name.hasPrefix(".ClipSave-old-") else { continue }
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey])
            if let date = values?.contentModificationDate, date < cutoff {
                try? fm.removeItem(at: item)
            }
        }
    }

    // MARK: - 网络请求与解析

    private func fetchLatestRelease() async -> CheckResult {
        // 检测与下载保持一致：优先 gh-proxy 加速，失败后回退 GitHub API 直连
        let sources = Self.requestSources(for: releasesAPI)
        var lastFailure: CheckResult?
        for (index, url) in sources.enumerated() {
            let result = await fetchLatestRelease(from: url, timeout: index == 0 ? 10 : 12)
            if case .failed(let message) = result {
                lastFailure = result
                log("version check source failed (\(url.absoluteString)): \(message)")
                continue
            }
            return result
        }
        return lastFailure ?? .failed("无法连接更新服务器。")
    }

    /// 更新检测请求源：优先 gh-proxy 加速，再回退 GitHub 原始地址
    nonisolated static func requestSources(for originalURL: URL) -> [URL] {
        var result: [URL] = []
        if let proxied = URL(string: "https://gh-proxy.com/" + originalURL.absoluteString) {
            result.append(proxied)
        }
        result.append(originalURL)
        return result
    }

    private func fetchLatestRelease(from url: URL, timeout: TimeInterval) async -> CheckResult {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("ClipSave/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed("未收到有效的服务器响应。")
            }
            if http.statusCode == 404 {
                return .failed("仓库还没有发布任何正式版本。")
            }
            guard (200..<300).contains(http.statusCode) else {
                if let apiError = try? JSONDecoder().decode(GitHubError.self, from: data),
                   !apiError.message.isEmpty {
                    if http.statusCode == 403, apiError.message.lowercased().contains("rate limit") {
                        return .failed("GitHub API 请求过于频繁，请稍后再试。")
                    }
                    return .failed("GitHub API 返回错误（\(http.statusCode)）：\(apiError.message)")
                }
                return .failed("GitHub 服务器返回状态码 \(http.statusCode)。")
            }

            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            guard release.draft != true, release.prerelease != true else {
                return .failed("最新发布为草稿或预发布版本。")
            }
            let htmlURL = URL(string: release.html_url)
                ?? URL(string: "https://github.com/snsogbl/clip-save/releases")!
            let assets = release.assets ?? []
            let zipAsset = assets.first { $0.name.lowercased().hasSuffix(".zip") }
            let dmgAsset = assets.first { $0.name.lowercased().hasSuffix(".dmg") }
            let zipURL = zipAsset.flatMap { URL(string: $0.browser_download_url) }
            let dmgURL = dmgAsset.flatMap { URL(string: $0.browser_download_url) }
            let normalized = Self.normalizedVersion(release.tag_name)
            let info = UpdateReleaseInfo(version: normalized,
                                         tagName: release.tag_name,
                                         htmlURL: htmlURL,
                                         zipURL: zipURL,
                                         dmgURL: dmgURL,
                                         notes: release.body ?? "")

            if Self.compareVersions(normalized, Self.currentVersion) == .orderedDescending {
                return .updateAvailable(info)
            }
            return .upToDate(latestTag: release.tag_name)
        } catch let error as URLError where error.code == .timedOut {
            return .failed("请求超时，请检查网络后重试。")
        } catch {
            return .failed("无法连接 GitHub：\(error.localizedDescription)")
        }
    }

    // MARK: - 进程工具

    private struct ProcessOutput: Sendable {
        let status: Int32
        let output: String
    }

    private nonisolated static func runProcess(_ executable: String, _ arguments: [String]) async throws -> ProcessOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let output = String(data: data, encoding: .utf8) ?? ""
                    continuation.resume(returning: ProcessOutput(status: process.terminationStatus, output: output))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - 版本比较

    /// 去掉前导 v/V，保留数字与点；例如 "v1.0.2" → "1.0.2"
    nonisolated static func normalizedVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        return s
    }

    /// 按数字段比较版本号；段数不同时缺失段按 0 处理
    nonisolated static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = versionComponents(lhs)
        let b = versionComponents(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    nonisolated private static func versionComponents(_ raw: String) -> [Int] {
        var s = normalizedVersion(raw)
        var numeric = ""
        for ch in s {
            if ch.isNumber || ch == "." {
                numeric.append(ch)
            } else {
                break
            }
        }
        s = numeric
        guard !s.isEmpty else { return [] }
        return s.split(separator: ".").map { Int($0) ?? 0 }
    }
}

// MARK: - 下载器（带进度回调）

private final class UpdateFileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var destinationURL: URL?
    private var onProgress: (@Sendable (Double?) -> Void)?
    private var finished = false

    func download(from url: URL,
                  to destination: URL,
                  timeout: TimeInterval,
                  onProgress: @escaping @Sendable (Double?) -> Void) async throws {
        self.destinationURL = destination
        self.onProgress = onProgress

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = 900
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("ClipSave/\(UpdateChecker.currentVersion)", forHTTPHeaderField: "User-Agent")

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let progress: Double? = totalBytesExpectedToWrite > 0
            ? min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
            : nil
        onProgress?(progress)
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            finish(result: .failure(UpdateFileDownloadError.httpStatus(http.statusCode)))
            return
        }
        var copyError: Error?
        if let destinationURL {
            do {
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try FileManager.default.removeItem(at: destinationURL)
                }
                try FileManager.default.copyItem(at: location, to: destinationURL)
            } catch {
                copyError = error
            }
        } else {
            copyError = UpdateFileDownloadError.missingDestination
        }
        finish(result: copyError.map { .failure($0) } ?? .success(()))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        finish(result: .failure(error))
    }

    private func finish(result: Result<Void, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        lock.unlock()

        session?.invalidateAndCancel()
        switch result {
        case .success:
            continuation?.resume()
        case .failure(let error):
            continuation?.resume(throwing: error)
        }
    }
}

private enum UpdateFileDownloadError: LocalizedError {
    case missingDestination
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .missingDestination: return "下载目标路径无效。"
        case .httpStatus(let code): return "下载更新包失败（HTTP \(code)）。"
        }
    }
}
