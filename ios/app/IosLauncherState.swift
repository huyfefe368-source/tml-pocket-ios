import Foundation
import UIKit
import CryptoKit

/// Shared state, storage, mod/patch/release management, and CoreCLR launch coordination
/// backing both the Milestone 2 React WKWebView launcher and the native Diagnostics sheet.
final class IosLauncherState {
    static let shared = IosLauncherState()

    struct CachedRelease {
        let id: String
        let tag: String
        let name: String
        let preview: Bool
        let size: Int64
        let downloadURL: String
    }

    let docsDir: URL
    let cacheDir: URL
    let gamesDir: URL
    let tmlDir: URL
    let terrariaDir: URL
    let userdataDir: URL
    let saveDir: URL
    let modsDir: URL
    let modPacksDir: URL
    let settingsFile: URL

    private let stateQueue = DispatchQueue(label: "app.com.tmlpocket.ios.launcher.state")
    private var logLines: [String] = []
    private var preferences: [String: Any] = [:]
    private var releaseCache: [String: CachedRelease] = [:]
    private var activeDownloadTask: URLSessionDownloadTask?
    private var downloadProgressObservation: NSKeyValueObservation?
    private var cancelFlag = false

    // Live operation state mirrored into NativeSnapshot.
    var busy = false
    var operation = "state"
    var statusMessage = "Ready"
    var progressPercent = -1
    var lastError: String?
    var launchStage: String?
    var onSnapshotChanged: (() -> Void)?
    var onLogAppended: ((String) -> Void)?

    private init() {
        let fm = FileManager.default
        self.docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.cacheDir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.gamesDir = docsDir.appendingPathComponent("games", isDirectory: true)
        self.tmlDir = gamesDir.appendingPathComponent("tmodloader", isDirectory: true)
        self.terrariaDir = gamesDir.appendingPathComponent("terraria", isDirectory: true)
        self.userdataDir = docsDir.appendingPathComponent("userdata", isDirectory: true)
        let legacy = userdataDir.appendingPathComponent("tModLoader", isDirectory: true)
        self.saveDir = fm.fileExists(atPath: legacy.path) ? legacy : userdataDir
        self.modsDir = saveDir.appendingPathComponent("Mods", isDirectory: true)
        self.modPacksDir = saveDir.appendingPathComponent("ModPacks", isDirectory: true)
        self.settingsFile = docsDir.appendingPathComponent("launcher-settings.json")

        try? fm.createDirectory(at: tmlDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: terrariaDir.appendingPathComponent("Content", isDirectory: true), withIntermediateDirectories: true)
        try? fm.createDirectory(at: modsDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: modPacksDir, withIntermediateDirectories: true)

        // An interrupted replacement may leave the only good installation in .backup-.
        if let stale = try? fm.contentsOfDirectory(at: gamesDir, includingPropertiesForKeys: nil) {
            for item in stale where item.lastPathComponent.hasPrefix(".import-") {
                try? fm.removeItem(at: item)
            }
        }

        loadPreferences()
    }

    // MARK: - Logging

    private var launchLog: FileHandle?
    private var launchLogURL: URL { docsDir.appendingPathComponent("launch.log") }
    private var previousLogURL: URL { docsDir.appendingPathComponent("launch-previous.log") }

    // Decide once before rotation. Self-test and game must share the same CoreCLR mode.
    private lazy var recoverAutoStartup: Bool = {
        guard let file = try? FileHandle(forReadingFrom: self.launchLogURL) else { return false }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 512 * 1024) else { return false }
        let last = String(decoding: data, as: UTF8.self)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        // Keep a successful fallback across restarts of this IPA. A new build can retry JIT.
        if last.hasPrefix("Build #\(build),") && last.contains("[Launcher] Auto recovery:") {
            return true
        }
        guard last.contains("[Launcher] Env: mode=auto, interp=0,"),
              let start = last.range(of: "[iOS CoreCLR] Initializing CoreCLR (interp_mode=0, jit=1,")
        else { return false }
        let startup = last[start.upperBound...]
        return startup.contains("[CoreCLR thunk] JIT heap RX result=0 query=0")
            && startup.contains("executable=1")
            && !startup.contains("coreclr_initialize ")
            && !startup.contains("exited ")
    }()

    // Rotate only on a new runtime attempt. Reopening Diagnostics preserves the crash log.
    private func beginLaunchLog() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let header = "Build #\(build), iOS \(UIDevice.current.systemVersion), \(Date())\n"
        stateQueue.sync {
            try? launchLog?.close()
            launchLog = nil
            do {
                if let last = try? Data(contentsOf: launchLogURL, options: .mappedIfSafe) {
                    try last.suffix(512 * 1024).write(to: previousLogURL, options: .atomic)
                }
                try Data(header.utf8).write(to: launchLogURL, options: .atomic)
                let file = try FileHandle(forWritingTo: launchLogURL)
                try file.seekToEnd()
                launchLog = file
            } catch {
                logLines.append("[ERR] Cannot open launch.log: \(error.localizedDescription)")
            }
        }
    }

    func appendLog(_ line: String) {
        stateQueue.sync {
            if let file = launchLog {
                do {
                    // Write directly before returning to CoreCLR, even on the main thread.
                    let entry = "\(Date().timeIntervalSince1970) \(line.prefix(8192))\n"
                    try file.write(contentsOf: Data(entry.utf8))
                    if try file.offset() >= 512 * 1024 {
                        try file.close()
                        launchLog = nil
                    }
                } catch {
                    launchLog = nil
                    logLines.append("[ERR] Cannot write launch.log: \(error.localizedDescription)")
                }
            }
            logLines.append(line)
            if logLines.count > 500 {
                logLines.removeFirst(logLines.count - 500)
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.onLogAppended?(line)
        }
    }

    func currentLogLines() -> [String] {
        return stateQueue.sync { logLines }
    }

    func fullDiagnosticReport() -> String {
        let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "?"
        let jit = tml_ios_is_jit_enabled() != 0 ? "ACTIVE (CS_DEBUGGED)" : "INACTIVE"
        let availGB = Double(tml_ios_available_memory_bytes()) / (1024.0 * 1024.0 * 1024.0)
        let physGB = Double(tml_ios_physical_memory_bytes()) / (1024.0 * 1024.0 * 1024.0)
        let usedMB = Double(tml_pocket_bridge_recent_process_pss_kib()) / 1024.0
        var out = String(
            format: "Device: %@ (iOS %@)\nBuild: #%@\nJIT: %@\nRAM: %.2f GB avail / %.2f GB phys (App: %.0f MB)\n\n--- LAUNCHER LOG ---\n",
            UIDevice.current.model,
            UIDevice.current.systemVersion,
            build,
            jit,
            availGB,
            physGB,
            usedMB
        )
        out += currentLogLines().joined(separator: "\n")
        for url in [previousLogURL, launchLogURL] {
            if let file = try? FileHandle(forReadingFrom: url) {
                defer { try? file.close() }
                if let size = try? file.seekToEnd() {
                    try? file.seek(toOffset: size > 65536 ? size - 65536 : 0)
                    if let data = try? file.read(upToCount: 65536) {
                        out += "\n\n--- \(url.lastPathComponent) ---\n" + String(decoding: data, as: UTF8.self)
                    }
                }
            }
        }
        let runtimeLog = userdataDir.appendingPathComponent("dotnet-runtime.log")
        if let fileText = try? String(contentsOf: runtimeLog, encoding: .utf8), !fileText.isEmpty {
            out += "\n\n--- dotnet-runtime.log (tail) ---\n" + String(fileText.suffix(12000))
        }
        return out
    }

    // MARK: - Preferences

    private func defaultPreferences() -> [String: Any] {
        let availBytes = tml_ios_available_memory_bytes()
        let constrained = availBytes > 0 && availBytes < UInt64(2500) * 1024 * 1024
        return [
            "theme": "system",
            "renderResolutionPercent": constrained ? 80 : 100,
            "fixed1080p": false,
            "managedMemoryMode": constrained ? "aggressive" : "balanced",
            "managedHeapLimitMiB": 0,
            "controlTextureSource": "drawn",
            "iosRuntimeMode": "auto",
            "iosPerfPreset": constrained ? "low-end" : "recommended",
            "noticeAccepted": true,
            "enabledPatches": ["mobile-perf"]
        ]
    }

    private func loadPreferences() {
        var merged = defaultPreferences()
        if let data = try? Data(contentsOf: settingsFile),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in obj {
                merged[k] = v
            }
        }
        preferences = merged
    }

    private func persistPreferences() {
        if let data = try? JSONSerialization.data(withJSONObject: preferences, options: [.prettyPrinted]) {
            try? data.write(to: settingsFile, options: .atomic)
        }
    }

    func readPreferences() -> [String: Any] {
        return stateQueue.sync { preferences }
    }

    func updatePreferences(_ patch: [String: Any]) {
        stateQueue.sync {
            for (k, v) in patch {
                if v is NSNull {
                    preferences.removeValue(forKey: k)
                } else {
                    preferences[k] = v
                }
            }
            persistPreferences()
        }
        notifySnapshotChanged()
    }

    var noticeAccepted: Bool {
        get { (readPreferences()["noticeAccepted"] as? Bool) ?? true }
        set { updatePreferences(["noticeAccepted": newValue]) }
    }

    var iosRuntimeMode: String {
        get { (readPreferences()["iosRuntimeMode"] as? String) ?? "auto" }
        set { updatePreferences(["iosRuntimeMode": newValue]) }
    }

    var iosPerfPreset: String {
        get { (readPreferences()["iosPerfPreset"] as? String) ?? "recommended" }
        set { updatePreferences(["iosPerfPreset": newValue]) }
    }

    // MARK: - Game Package Discovery

    func findTmlAssembly() -> URL? {
        let fm = FileManager.default
        let direct = tmlDir.appendingPathComponent("tModLoader.dll")
        if fm.fileExists(atPath: direct.path) { return direct }
        if let items = try? fm.contentsOfDirectory(at: tmlDir, includingPropertiesForKeys: nil) {
            for item in items {
                let nested = item.appendingPathComponent("tModLoader.dll")
                if fm.fileExists(atPath: nested.path) { return nested }
            }
        }
        return nil
    }

    func installedTmlVersion() -> String? {
        guard findTmlAssembly() != nil else { return nil }
        let versionFile = tmlDir.appendingPathComponent(".version")
        if let raw = try? String(contentsOf: versionFile, encoding: .utf8) {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                return text
            }
        }
        return "v2024+ (Local)"
    }

    private func hasImagesContent(at candidate: URL) -> Bool {
        let fm = FileManager.default
        let images = candidate.appendingPathComponent("Images", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: images.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        if let sub = try? fm.contentsOfDirectory(atPath: images.path), !sub.isEmpty {
            return true
        }
        return false
    }

    func findTerrariaContent() -> URL? {
        let fm = FileManager.default
        let fastCandidates = [
            terrariaDir.appendingPathComponent("Content", isDirectory: true),
            terrariaDir
        ]
        for candidate in fastCandidates {
            if hasImagesContent(at: candidate) {
                return candidate
            }
        }
        let baseComponents = terrariaDir.standardizedFileURL.pathComponents.count
        if let enumerator = fm.enumerator(
            at: terrariaDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                let depth = url.standardizedFileURL.pathComponents.count - baseComponents
                if depth > 4 {
                    enumerator.skipDescendants()
                    continue
                }
                if url.lastPathComponent.lowercased() == "images" {
                    let vals = try? url.resourceValues(forKeys: [.isDirectoryKey])
                    if vals?.isDirectory == true,
                       let sub = try? fm.contentsOfDirectory(atPath: url.path),
                       !sub.isEmpty {
                        return url.deletingLastPathComponent()
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Mods & ModPacks

    private var enabledModsFile: URL { modsDir.appendingPathComponent("enabled.json") }

    func readEnabledModIds() -> Set<String> {
        guard let data = try? Data(contentsOf: enabledModsFile),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return []
        }
        return Set(arr)
    }

    private func writeEnabledModIds(_ ids: Set<String>) throws {
        let sorted = ids.sorted()
        let data = try JSONSerialization.data(withJSONObject: sorted, options: [.prettyPrinted])
        try FileManager.default.createDirectory(at: modsDir, withIntermediateDirectories: true)
        try data.write(to: enabledModsFile, options: .atomic)
    }

    private func modHeader(_ url: URL) -> (name: String, version: String, loader: String)? {
        var buffer = [CChar](repeating: 0, count: 384)
        let count = buffer.count
        guard tml_read_mod_header(url.path, &buffer, count) != 0 else { return nil }
        let fields = String(cString: buffer).components(separatedBy: "\n")
        guard fields.count == 3 else { return nil }
        return (fields[0], fields[1], fields[2])
    }

    func listMods() -> [[String: Any]] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: modsDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else {
            return []
        }
        let enabled = readEnabledModIds()
        var result: [[String: Any]] = []
        for url in items where url.pathExtension.lowercased() == "tmod" {
            let header = modHeader(url)
            let id = header?.name ?? url.deletingPathExtension().lastPathComponent
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = vals?.fileSize ?? 0
            let modified = Int64((vals?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000.0)
            result.append([
                "id": id,
                "title": id,
                "version": header?.version ?? "",
                "loaderVersion": header?.loader ?? "",
                "author": "",
                "description": "",
                "deps": [String](),
                "side": 0,
                "size": size,
                "enabled": enabled.contains(id),
                "changed": modified
            ])
        }
        result.sort { (($0["id"] as? String) ?? "") < (($1["id"] as? String) ?? "") }
        return result
    }

    func countInstalledMods() -> Int {
        guard let items = try? FileManager.default.contentsOfDirectory(at: modsDir, includingPropertiesForKeys: nil) else {
            return 0
        }
        return items.filter { $0.pathExtension.lowercased() == "tmod" }.count
    }

    func confirmMods(on presenter: UIViewController, cancel: @escaping () -> Void, launch: @escaping () -> Void) {
        guard presenter.presentedViewController == nil else { cancel(); return }
        let start: (Bool) -> Void = { clean in
            setenv("TML_IOS_CLEAN_PROFILE", clean ? "1" : "0", 1)
            launch()
        }
        guard countInstalledMods() > 0 || !readEnabledModIds().isEmpty else { start(false); return }
        let alert = UIAlertController(title: "Run installed mods?",
            message: "Mods execute code with access to your saves. Only run trusted mods. Back up worlds before changing mods. A clean profile starts without your mods or worlds.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in cancel() })
        alert.addAction(UIAlertAction(title: "New clean profile", style: .default) { _ in start(true) })
        alert.addAction(UIAlertAction(title: "Trust and play", style: .default) { _ in start(false) })
        presenter.present(alert, animated: true)
    }

    func setModsEnabled(ids: [String], enabled: Bool) throws {
        var current = readEnabledModIds()
        for id in ids {
            if enabled {
                current.insert(id)
            } else {
                current.remove(id)
            }
        }
        try writeEnabledModIds(current)
        notifySnapshotChanged()
    }

    func deleteMod(id: String) throws {
        let safeId = (id as NSString).lastPathComponent
        let file = modsDir.appendingPathComponent("\(safeId).tmod")
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
        var current = readEnabledModIds()
        current.remove(safeId)
        try writeEnabledModIds(current)
        notifySnapshotChanged()
    }

    func listModPacks() -> [[String: Any]] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: modPacksDir, includingPropertiesForKeys: nil) else {
            return []
        }
        var packs: [[String: Any]] = []
        for url in items where url.pathExtension.lowercased() == "json" {
            let name = url.deletingPathExtension().lastPathComponent
            if let data = try? Data(contentsOf: url),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [String] {
                packs.append(["name": name, "mods": arr])
            }
        }
        packs.sort { (($0["name"] as? String) ?? "") < (($1["name"] as? String) ?? "") }
        return packs
    }

    func saveModPack(name: String) throws -> [String: Any] {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        guard !clean.isEmpty else {
            throw NSError(domain: "tMLPocket", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid pack name"])
        }
        let mods = readEnabledModIds().sorted()
        let data = try JSONSerialization.data(withJSONObject: mods, options: [.prettyPrinted])
        try FileManager.default.createDirectory(at: modPacksDir, withIntermediateDirectories: true)
        try data.write(to: modPacksDir.appendingPathComponent("\(clean).json"), options: .atomic)
        notifySnapshotChanged()
        return ["name": clean, "mods": mods]
    }

    func applyModPack(name: String) throws {
        let clean = (name as NSString).lastPathComponent
        let file = modPacksDir.appendingPathComponent("\(clean).json")
        let data = try Data(contentsOf: file)
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [String] else {
            throw NSError(domain: "tMLPocket", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid modpack JSON"])
        }
        try writeEnabledModIds(Set(arr))
        notifySnapshotChanged()
    }

    func deleteModPack(name: String) throws {
        let clean = (name as NSString).lastPathComponent
        let file = modPacksDir.appendingPathComponent("\(clean).json")
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
        notifySnapshotChanged()
    }

    // MARK: - Built-in Patches

    func enabledPatchIds() -> Set<String> {
        let arr = (readPreferences()["enabledPatches"] as? [String]) ?? ["mobile-perf"]
        return Set(arr)
    }

    func listPatches() -> [[String: Any]] {
        let enabled = enabledPatchIds()
        let tmlVer = installedTmlVersion() ?? ""
        return [
            [
                "id": "mobile-perf",
                "name": "Mobile Performance Suite",
                "description": "Enables verified mobile optimizations (dust/gore/visual culling, tile batching, SIMD lighting, hot-loop pooling, thermal step-down) configurable in userdata/PerfConfig.json.",
                "version": "0.2.0",
                "targetVersion": tmlVer,
                "launchArguments": [String](),
                "builtin": true,
                "required": false,
                "enabled": enabled.contains("mobile-perf")
            ],
            [
                "id": "mobile-framerate",
                "name": "High Frame Rate Uncap",
                "description": "Allows tModLoader frame pacing above 60 FPS on ProMotion (120 Hz) iOS displays.",
                "version": "0.1.0",
                "targetVersion": tmlVer,
                "launchArguments": [String](),
                "builtin": true,
                "required": false,
                "enabled": enabled.contains("mobile-framerate")
            ]
        ]
    }

    func togglePatch(id: String, enabled: Bool) {
        var current = enabledPatchIds()
        if enabled {
            current.insert(id)
        } else {
            current.remove(id)
        }
        updatePreferences(["enabledPatches": Array(current).sorted()])
    }

    // MARK: - Snapshot for React ui/launcher

    func systemMemoryInfo() -> [String: Any] {
        let mib: UInt64 = 1024 * 1024
        let totalBytes = tml_ios_physical_memory_bytes()
        let availBytes = tml_ios_available_memory_bytes()
        let totalMiB = max(1024, Int(totalBytes / mib))
        let availableMiB = availBytes > 0 ? min(totalMiB, Int(availBytes / mib)) : totalMiB / 2
        let usedMiB = max(0, totalMiB - availableMiB)
        let maxLimitMiB = max(1024, min(totalMiB - 512, 8192))
        let defaultLimitMiB = min(maxLimitMiB, max(512, (availableMiB * 55) / 100))
        return [
            "totalMiB": totalMiB,
            "availableMiB": availableMiB,
            "usedMiB": usedMiB,
            "defaultLimitMiB": defaultLimitMiB,
            "maxLimitMiB": maxLimitMiB
        ]
    }

    func buildSnapshot() -> [String: Any] {
        let tmlVer = installedTmlVersion()
        let hasContent = findTerrariaContent() != nil
        let ready = (tmlVer != nil) && hasContent
        let savedSource = (readPreferences()["terrariaSource"] as? String) ?? "gog"

        var installedVersions: [[String: Any]] = []
        if let ver = tmlVer {
            installedVersions.append([
                "id": "default",
                "version": ver,
                "active": true,
                "available": true
            ])
        }

        var installedTerraria: [[String: Any]] = []
        if hasContent {
            installedTerraria.append([
                "source": savedSource,
                "version": "Content Ready",
                "active": true,
                "hasPeTextures": false
            ])
        }

        let instances: [[String: Any]] = [[
            "id": "default",
            "name": "Default",
            "active": true,
            "versionId": tmlVer != nil ? "default" : ""
        ]]

        let errorVal: Any = jsonNullable(lastError)
        let stageVal: Any = jsonNullable(launchStage)
        let terrariaVal: Any = jsonNullable(hasContent ? "Content Ready" : nil)
        let terrariaSourceVal: Any = jsonNullable(hasContent ? savedSource : nil)
        let tmlVal: Any = jsonNullable(tmlVer)

        let localeId = Locale.preferredLanguages.first ?? "en"
        return [
            "protocol": 1,
            "systemLocale": localeId,
            "releaseSource": "GitHub",
            "busy": busy,
            "launchBlocked": busy,
            "launchMessage": statusMessage,
            "message": statusMessage,
            "progress": progressPercent,
            "error": errorVal,
            "retry": false,
            "operation": operation,
            "downloadCanPause": false,
            "launchStage": stageVal,
            "ready": ready,
            "storageGranted": true,
            "runtime": true,
            "terraria": terrariaVal,
            "terrariaSource": terrariaSourceVal,
            "installedTerraria": installedTerraria,
            "tml": tmlVal,
            "installedVersions": installedVersions,
            "instances": instances,
            "activeInstance": "default",
            "mods": listMods(),
            "packs": listModPacks(),
            "patches": listPatches(),
            "renderers": [[
                "identity": "metal-native",
                "packageName": "app.com.tmlpocket.ios",
                "packageVersion": "1.0",
                "rendererId": "native",
                "displayName": "Metal (SDL_GPU)",
                "description": "Native iOS Metal renderer via FNA3D SDL_GPU + MojoShader MSL.",
                "backend": "metal"
            ]],
            "preferences": readPreferences(),
            "systemMemory": systemMemoryInfo(),
            "appVersion": "0.1.0-ios",
            "discordPresenceAvailable": false
        ]
    }

    private func jsonNullable(_ value: String?) -> Any {
        if let value = value {
            return value
        }
        return NSNull()
    }

    func notifySnapshotChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.onSnapshotChanged?()
        }
    }

    // MARK: - Local File Browser (files.roots / files.list / import)

    func fileRoots() -> [String: Any] {
        return [
            "granted": true,
            "restricted": "",
            "roots": [
                ["id": "storage", "label": "tML Pocket (Files)", "path": docsDir.path],
                ["id": "games", "label": "games/", "path": gamesDir.path],
                ["id": "mods", "label": "userdata/Mods", "path": modsDir.path]
            ]
        ]
    }

    private func resolveRootURL(_ rootId: String) -> URL {
        switch rootId {
        case "games": return gamesDir
        case "mods": return modsDir
        default: return docsDir
        }
    }

    func resolveFileURL(rootId: String, relativePath: String) -> URL? {
        let base = resolveRootURL(rootId).standardizedFileURL
        let clean = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if clean.contains("..") { return nil }
        let target = clean.isEmpty ? base : base.appendingPathComponent(clean).standardizedFileURL
        if target.path == base.path || target.path.hasPrefix(base.path + "/") {
            return target
        }
        return nil
    }

    func listFiles(rootId: String, relativePath: String, query: String, sort: String, offset: Int, limit: Int) -> [String: Any] {
        guard let dirURL = resolveFileURL(rootId: rootId, relativePath: relativePath) else {
            return ["entries": [[String: Any]](), "total": 0, "hasMore": false]
        }
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ["entries": [[String: Any]](), "total": 0, "hasMore": false]
        }

        let base = resolveRootURL(rootId).standardizedFileURL.path
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var entries: [[String: Any]] = []
        for url in urls {
            let name = url.lastPathComponent
            if !q.isEmpty && !name.lowercased().contains(q) {
                continue
            }
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let isDir = vals?.isDirectory ?? false
            let size = vals?.fileSize ?? 0
            let modified = Int64((vals?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000.0)
            var rel = url.standardizedFileURL.path
            if rel.hasPrefix(base + "/") {
                rel = String(rel.dropFirst(base.count + 1))
            }
            entries.append([
                "name": name,
                "path": rel,
                "directory": isDir,
                "size": size,
                "modified": modified
            ])
        }

        entries.sort { a, b in
            let ad = (a["directory"] as? Bool) ?? false
            let bd = (b["directory"] as? Bool) ?? false
            if ad != bd { return ad }
            if sort == "modified" {
                return ((a["modified"] as? Int64) ?? 0) > ((b["modified"] as? Int64) ?? 0)
            }
            if sort == "size" {
                return ((a["size"] as? Int) ?? 0) > ((b["size"] as? Int) ?? 0)
            }
            return ((a["name"] as? String) ?? "").localizedStandardCompare((b["name"] as? String) ?? "") == .orderedAscending
        }

        let total = entries.count
        let start = min(max(0, offset), total)
        let end = min(total, start + max(1, limit))
        let page = Array(entries[start..<end])
        return ["entries": page, "total": total, "hasMore": end < total]
    }

    func withReadableFile(_ url: URL, body: (URL) throws -> Void) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        var coordError: NSError?
        var bodyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readableURL in
            do {
                try body(readableURL)
            } catch {
                bodyError = error
            }
        }
        if let bodyError = bodyError { throw bodyError }
        if let coordError = coordError { throw coordError }
    }

    func cleanupTempFiles(_ urls: [URL]) {
        let fm = FileManager.default
        let tmpPath = fm.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        for url in urls {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            if path.hasPrefix(tmpPath + "/") {
                try? fm.removeItem(at: url)
            }
        }
    }

    func importLocalFiles(kind: String, urls: [URL], progress: @escaping (String, Int) -> Void) throws {
        guard !urls.isEmpty else { return }
        let fm = FileManager.default
        cancelFlag = false

        switch kind {
        case "tml":
            let url = urls[0]
            try extractArchive(url, to: tmlDir, mode: .tmodloader, label: "tModLoader", progress: progress)
            try? "v2026.09.3.1".write(to: tmlDir.appendingPathComponent(".version"), atomically: true, encoding: .utf8)
        case "terraria-steam", "terraria-gog", "terraria":
            let url = urls[0]
            let sourceTag = "local"
            let label = "Terraria PC"
            try extractArchive(url, to: terrariaDir, mode: .terrariaContent, label: label, progress: progress)
            updatePreferences(["terrariaSource": sourceTag])
        case "texture":
            let packsDir = userdataDir.appendingPathComponent("ResourcePacks", isDirectory: true)
            try fm.createDirectory(at: packsDir, withIntermediateDirectories: true)
            var importedCount = 0
            for url in urls where url.pathExtension.lowercased() == "zip" {
                try withReadableFile(url) { readableURL in
                    let dest = packsDir.appendingPathComponent(readableURL.lastPathComponent)
                    if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                    try fm.copyItem(at: readableURL, to: dest)
                }
                importedCount += 1
            }
            if importedCount == 0 {
                throw NSError(domain: "tMLPocket", code: 4, userInfo: [NSLocalizedDescriptionKey: "Select a .zip resource pack file."])
            }
        case "mod":
            try fm.createDirectory(at: modsDir, withIntermediateDirectories: true)
            var importedCount = 0
            for url in urls {
                let ext = url.pathExtension.lowercased()
                guard ext == "tmod" || ext == "json" else { continue }
                try withReadableFile(url) { readableURL in
                    let temp = modsDir.appendingPathComponent(".incoming-" + UUID().uuidString)
                    defer { try? fm.removeItem(at: temp) }
                    try fm.copyItem(at: readableURL, to: temp)
                    let filename: String
                    if ext == "tmod" {
                        guard let header = modHeader(temp) else {
                            throw ZipExtractor.ZipError.invalidArchive("Invalid or unsupported .tmod header or length.")
                        }
                        filename = header.name + ".tmod"
                    } else {
                        guard readableURL.lastPathComponent == "enabled.json",
                              (try JSONSerialization.jsonObject(with: Data(contentsOf: temp))) is [String] else {
                            throw ZipExtractor.ZipError.invalidArchive("Select a .tmod or enabled.json containing mod IDs.")
                        }
                        filename = "enabled.json"
                    }
                    let dest = modsDir.appendingPathComponent(filename)
                    if fm.fileExists(atPath: dest.path) {
                        _ = try fm.replaceItemAt(dest, withItemAt: temp)
                    } else {
                        try fm.moveItem(at: temp, to: dest)
                    }
                }
                importedCount += 1
            }
            if importedCount == 0 {
                throw NSError(domain: "tMLPocket", code: 4, userInfo: [NSLocalizedDescriptionKey: "Select .tmod files or enabled.json."])
            }
        case "pack":
            try fm.createDirectory(at: modPacksDir, withIntermediateDirectories: true)
            var importedCount = 0
            for url in urls where url.pathExtension.lowercased() == "json" {
                try withReadableFile(url) { readableURL in
                    let dest = modPacksDir.appendingPathComponent(readableURL.lastPathComponent)
                    if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                    try fm.copyItem(at: readableURL, to: dest)
                }
                importedCount += 1
            }
            if importedCount == 0 {
                throw NSError(domain: "tMLPocket", code: 4, userInfo: [NSLocalizedDescriptionKey: "Select a .json modpack file."])
            }
        default:
            throw NSError(domain: "tMLPocket", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unsupported import kind on iOS: \(kind)"])
        }
        notifySnapshotChanged()
    }

    private func extractArchive(
        _ archiveURL: URL,
        to dest: URL,
        mode: ZipExtractor.ExtractMode,
        label: String,
        progress: @escaping (String, Int) -> Void
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: gamesDir, withIntermediateDirectories: true)
        let staging = gamesDir.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        defer {
            if fm.fileExists(atPath: staging.path) {
                try? fm.removeItem(at: staging)
            }
        }

        progress("Reading \(label)...", 0)
        try withReadableFile(archiveURL) { readableURL in
            if mode == .tmodloader {
                let zip = try Data(contentsOf: readableURL, options: .mappedIfSafe)
                guard SHA256.hash(data: zip).map({ String(format: "%02x", $0) }).joined() == "5aaed81b245044286c3ade200f8bac9162ef932ee8ff11a31e05da49a186c07b" else {
                    throw ZipExtractor.ZipError.invalidArchive("Import the unmodified official v2026.09.3.1 tModLoader.zip.")
                }
            }
            try ZipExtractor.extract(
                zipURL: readableURL,
                to: staging,
                mode: mode,
                cancelled: { [weak self] in self?.cancelFlag ?? false }
            ) { done, total in
                let pct = total > 0 ? (done * 100) / total : 0
                progress("Extracting \(label): \(done) / \(total)", pct)
            }
        }

        // Validate before moving the current installation out of the way.
        if mode == .terrariaContent {
            let exe = staging.appendingPathComponent("Terraria.exe")
            guard fm.fileExists(atPath: exe.path) else {
                throw ZipExtractor.ZipError.invalidArchive("Include the PC Terraria.exe next to Content/ in the ZIP.")
            }
            for name in ["Item_1", "Tiles_0", "SplashScreens/Splash_1"] {
                let image = staging.appendingPathComponent("Content/Images/" + name + ".xnb")
                let handle = try FileHandle(forReadingFrom: image)
                defer { try? handle.close() }
                guard let header = try handle.read(upToCount: 10), header.count == 10,
                      header.starts(with: [88, 78, 66]), [4, 5].contains(header[4]),
                      try handle.seekToEnd() == header.suffix(4).reversed().reduce(UInt64(0), { ($0 << 8) | UInt64($1) }) else {
                    throw ZipExtractor.ZipError.invalidArchive("Invalid PC content: " + name)
                }
            }
            let digest = Insecure.MD5.hash(data: try Data(contentsOf: exe, options: .mappedIfSafe))
            // Official tML v2026.09.3.1 InstallVerifier.CheckGoG accepts Steam and GOG hashes offline.
            let fingerprints = [
                "890f5654041f09607d74596d46249000", "265a011c6b866292c444f12d20e2039a", "c3a110a86c5948a7beeb84e3f1a34149",
                "efccd835e6b54697e05e8a4b72d935cd", "da2b740b4c6031df3a8b1f68b40cb82b",
                "9db40ef7cd4b37794cfe29e8866bb6b4", "56d1bee030a5cc5a365574eaa0a79030",
                "a2182f5036c7925ea68b3f04e0bb77a3", "ed920c5c5bcb4631afeb2061c0529d9b"
            ]
            let fingerprint = digest.map { String(format: "%02x", $0) }.joined()
            guard fingerprints.contains(fingerprint) else {
                throw ZipExtractor.ZipError.invalidArchive("Unknown Terraria.exe (MD5: \(fingerprint)). Use Steam or GOG 1.4.5.8, or GOG 1.4.4.9.")
            }
        } else if mode == .tmodloader {
            let dll = staging.appendingPathComponent("tModLoader.dll")
            let hash = SHA256.hash(data: try Data(contentsOf: dll, options: .mappedIfSafe))
            guard hash.map({ String(format: "%02x", $0) }).joined() == "bf2ca4d53512d064fae664170a0d21ecc5e2ed51b5e917d871ec78cc449263e9" else {
                throw ZipExtractor.ZipError.invalidArchive("This build requires official tModLoader v2026.09.3.1.")
            }
        }

        let backup = gamesDir.appendingPathComponent(".backup-\(UUID().uuidString)", isDirectory: true)
        var movedExisting = false
        if fm.fileExists(atPath: dest.path) {
            try fm.moveItem(at: dest, to: backup)
            movedExisting = true
        }
        do {
            try fm.moveItem(at: staging, to: dest)
            if movedExisting {
                try? fm.removeItem(at: backup)
            }
        } catch {
            if movedExisting && !fm.fileExists(atPath: dest.path) {
                try? fm.moveItem(at: backup, to: dest)
            }
            throw error
        }
    }

    // MARK: - Official tModLoader GitHub Releases

    func fetchGitHubReleases(page: Int, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        guard let url = URL(string: "https://api.github.com/repos/tModLoader/tModLoader/releases/tags/v2026.09.3.1") else {
            completion(.failure(NSError(domain: "tMLPocket", code: 10, userInfo: [NSLocalizedDescriptionKey: "Invalid GitHub URL"])))
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("tML-Pocket-iOS/0.1", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            if let err = err {
                completion(.failure(err))
                return
            }
            guard let data = data,
                  let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(.failure(NSError(domain: "tMLPocket", code: 11, userInfo: [NSLocalizedDescriptionKey: "Invalid GitHub release payload"])))
                return
            }

            var items: [[String: Any]] = []
            for rel in [release] {
                guard let numId = rel["id"] as? Int64 ?? (rel["id"] as? Int).map({ Int64($0) }),
                      let tag = rel["tag_name"] as? String,
                      let assets = rel["assets"] as? [[String: Any]] else {
                    continue
                }
                guard let zipAsset = assets.first(where: { ($0["name"] as? String) == "tModLoader.zip" }),
                      let dlUrl = zipAsset["browser_download_url"] as? String else {
                    continue
                }
                let size = (zipAsset["size"] as? Int64) ?? Int64((zipAsset["size"] as? Int) ?? 0)
                let name = (rel["name"] as? String) ?? tag
                let preview = (rel["prerelease"] as? Bool) ?? false
                let key = String(numId)
                let cached = CachedRelease(id: key, tag: tag, name: name, preview: preview, size: size, downloadURL: dlUrl)
                self?.stateQueue.sync {
                    self?.releaseCache[key] = cached
                }
                items.append([
                    "id": key,
                    "tag": tag,
                    "name": name,
                    "preview": preview,
                    "size": size
                ])
            }

            completion(.success([
                "source": "github",
                "pinnedOnly": true,
                "releases": items,
                "hasMore": false
            ]))
        }.resume()
    }

    func downloadRelease(id: String, completion: @escaping (Result<Bool, Error>) -> Void) {
        let cached: CachedRelease? = stateQueue.sync { releaseCache[id] }
        guard let rel = cached, let url = URL(string: rel.downloadURL) else {
            completion(.failure(NSError(domain: "tMLPocket", code: 12, userInfo: [NSLocalizedDescriptionKey: "Release metadata missing; refresh releases list first."])))
            return
        }

        cancelFlag = false
        busy = true
        operation = "download"
        statusMessage = "Downloading tModLoader \(rel.tag)..."
        progressPercent = 0
        lastError = nil
        notifySnapshotChanged()
        appendLog("[Download] Starting tModLoader \(rel.tag) from GitHub...")

        let session = URLSession(configuration: .default)
        var lastObservedPct = -1
        let task = session.downloadTask(with: url) { [weak self] tempURL, _, err in
            guard let self = self else { return }
            self.downloadProgressObservation?.invalidate()
            self.downloadProgressObservation = nil
            self.activeDownloadTask = nil

            if self.cancelFlag {
                self.finishOperation(error: "Cancelled")
                completion(.failure(NSError(domain: "tMLPocket", code: 13, userInfo: [NSLocalizedDescriptionKey: "Download cancelled"])))
                return
            }
            if let err = err {
                self.finishOperation(error: err.localizedDescription)
                completion(.failure(err))
                return
            }
            guard let tempURL = tempURL else {
                let missing = NSError(domain: "tMLPocket", code: 14, userInfo: [NSLocalizedDescriptionKey: "Downloaded archive missing"])
                self.finishOperation(error: missing.localizedDescription)
                completion(.failure(missing))
                return
            }

            do {
                self.statusMessage = "Installing tModLoader \(rel.tag)..."
                self.progressPercent = 85
                self.notifySnapshotChanged()
                try self.extractArchive(tempURL, to: self.tmlDir, mode: .tmodloader, label: "tModLoader \(rel.tag)") { msg, pct in
                    self.statusMessage = msg
                    self.progressPercent = 85 + (pct * 15) / 100
                    self.notifySnapshotChanged()
                }
                try? rel.tag.write(to: self.tmlDir.appendingPathComponent(".version"), atomically: true, encoding: .utf8)
                self.appendLog("[Download] Installed tModLoader \(rel.tag).")
                self.finishOperation(error: nil)
                completion(.success(true))
            } catch {
                self.finishOperation(error: error.localizedDescription)
                completion(.failure(error))
            }
        }
        downloadProgressObservation?.invalidate()
        downloadProgressObservation = task.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] prog, _ in
            guard let self = self else { return }
            let pct = max(0, min(85, Int(prog.fractionCompleted * 85.0)))
            if pct != lastObservedPct {
                lastObservedPct = pct
                self.progressPercent = pct
                self.statusMessage = "Downloading tModLoader \(rel.tag)... \(pct)%"
                self.notifySnapshotChanged()
            }
        }
        activeDownloadTask = task
        task.resume()
    }

    func cancelActiveOperation() {
        cancelFlag = true
        downloadProgressObservation?.invalidate()
        downloadProgressObservation = nil
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        finishOperation(error: nil)
    }

    private func finishOperation(error: String?) {
        busy = false
        operation = "state"
        progressPercent = -1
        launchStage = nil
        lastError = error
        statusMessage = error ?? "Ready"
        notifySnapshotChanged()
    }

    // MARK: - Mobile Controls Layout (MobileControls.json)

    func readMobileControls() -> [String: Any] {
        let primary = userdataDir.appendingPathComponent("MobileControls.json")
        let legacy = userdataDir.appendingPathComponent("ModConfigs/MobileJoystick_MobileJoystickConfig.json")
        let source = FileManager.default.fileExists(atPath: primary.path) ? primary : legacy
        guard let data = try? Data(contentsOf: source),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    func saveMobileControls(params: [String: Any]) throws -> [String: Any] {
        var current = readMobileControls()
        if let settings = params["settings"] as? [String: Any] {
            for (key, value) in settings {
                current[key] = value
            }
        }
        let target = userdataDir.appendingPathComponent("MobileControls.json")
        try FileManager.default.createDirectory(at: userdataDir, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: current, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: target, options: .atomic)
        return current
    }

    // MARK: - CoreCLR Runtime Env & Launch

    @discardableResult
    func applyRuntimeEnvironment() -> Int32 {
        let prefs = readPreferences()
        let runtimeMode = (prefs["iosRuntimeMode"] as? String) ?? "auto"
        let jitActive = tml_ios_is_jit_enabled() != 0
        let recovering = runtimeMode == "auto" && jitActive && recoverAutoStartup
        let interpMode: Int32 = !jitActive || runtimeMode == "interpreter" || recovering ? 3 : 0
        beginLaunchLog()
        if recovering {
            appendLog("[Launcher] Auto recovery: previous JIT initialization interrupted. Using interpreter with limited mod hooks. Select RyuJIT to retry.")
        }
        setenv("TML_IOS_LEGACY_PROFILE", saveDir == userdataDir ? "0" : "1", 1)
        setenv("TML_IOS_REQUIRE_JIT", runtimeMode == "jit" ? "1" : "0", 1)
        let scalePct = (prefs["renderResolutionPercent"] as? Int) ?? 100
        let fixed1080p = (prefs["fixed1080p"] as? Bool) ?? false
        let memMode = (prefs["managedMemoryMode"] as? String) ?? "balanced"
        let perfPreset = (prefs["iosPerfPreset"] as? String) ?? "recommended"
        let patches = enabledPatchIds()

        setenv("DOTNET_EnableWriteXorExecute", "1", 1)
        setenv("TML_RENDER_RESOLUTION_PERCENT", String(scalePct), 1)
        setenv("TML_FIXED_2400_1080", fixed1080p ? "1" : "0", 1)

        let gcConserve: String
        switch memMode {
        case "aggressive": gcConserve = "7"
        case "default": gcConserve = "0"
        default: gcConserve = "5"
        }
        setenv("DOTNET_GCConserveMemory", gcConserve, 1)

        let heapLimitMiB = (prefs["managedHeapLimitMiB"] as? Int) ?? 0
        if heapLimitMiB >= 256 {
            let limitHex = String(UInt64(heapLimitMiB) * 1024 * 1024, radix: 16)
            setenv("DOTNET_GCHeapHardLimit", limitHex, 1)
        } else {
            unsetenv("DOTNET_GCHeapHardLimit")
        }

        let patchList = Array(patches).sorted().joined(separator: ",")
        setenv("TML_MOBILE_PATCHES", patchList, 1)
        if patches.contains("mobile-perf") {
            setenv("TML_PERF_PRESET", perfPreset, 1)
        } else {
            unsetenv("TML_PERF_PRESET")
        }

        appendLog("[Launcher] Env: mode=\(runtimeMode), interp=\(interpMode), W^X=1, scale=\(scalePct)%, gc=\(gcConserve), patches=[\(patchList)], preset=\(perfPreset), jit=\(jitActive ? 1 : 0)")
        return interpMode
    }
}
