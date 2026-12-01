import Foundation
import Combine

public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    private let defaults: UserDefaults
    private let keyDefaultsKey = "gistYT_GeminiAPIKey"
    private let saveDirDefaultsKey = "gistYT_SaveDirectory"
    private let langDefaultsKey = "gistYT_Languages"
    private let browserCookiesKey = "gistYT_BrowserCookies"
    private let knownModelsKey = "gistYT_KnownModels"
    private let selectedModelsKey = "gistYT_SelectedModels"

    // Legacy fallback keys
    private let legacyKeyDefaultsKey = "GistYT_GeminiAPIKey"
    private let legacySaveDirDefaultsKey = "GistYT_SaveDirectory"
    private let legacyLangDefaultsKey = "GistYT_Languages"
    private let legacyBrowserCookiesKey = "GistYT_BrowserCookies"

    @Published public var apiKey: String = "" {
        didSet {
            defaults.set(apiKey, forKey: keyDefaultsKey)
        }
    }

    @Published public var saveDirectoryPath: String = "" {
        didSet {
            defaults.set(saveDirectoryPath, forKey: saveDirDefaultsKey)
        }
    }

    @Published public var languagePreferences: String = "en" {
        didSet {
            defaults.set(languagePreferences, forKey: langDefaultsKey)
        }
    }

    @Published public var browserCookies: String = "none" {
        didSet {
            defaults.set(browserCookies, forKey: browserCookiesKey)
        }
    }

    @Published public var knownModels: [String] = GeminiService.defaultModels {
        didSet {
            defaults.set(knownModels, forKey: knownModelsKey)
        }
    }

    @Published public var selectedModels: [String] = GeminiService.defaultModels {
        didSet {
            defaults.set(selectedModels, forKey: selectedModelsKey)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Load API key from UserDefaults, or environment, or .env files
        if let saved = (defaults.string(forKey: keyDefaultsKey) ?? defaults.string(forKey: legacyKeyDefaultsKey)), !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.apiKey = saved
        } else if let envKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !envKey.isEmpty {
            self.apiKey = envKey
        } else if let foundKey = Self.findEnvFileKey() {
            self.apiKey = foundKey
        }

        // Save directory
        if let savedDir = defaults.string(forKey: saveDirDefaultsKey) ?? defaults.string(forKey: legacySaveDirDefaultsKey), !savedDir.isEmpty {
            self.saveDirectoryPath = savedDir
        } else {
            self.saveDirectoryPath = StorageService.defaultBaseDirectory.path
        }

        // Language preferences
        if let savedLang = defaults.string(forKey: langDefaultsKey) ?? defaults.string(forKey: legacyLangDefaultsKey), !savedLang.isEmpty {
            self.languagePreferences = savedLang
        }

        // Browser cookies
        if let savedCookies = defaults.string(forKey: browserCookiesKey) ?? defaults.string(forKey: legacyBrowserCookiesKey), !savedCookies.isEmpty {
            self.browserCookies = savedCookies
        }

        // Known & selected Gemini models
        if let savedKnown = defaults.stringArray(forKey: knownModelsKey) {
            let cleaned = Self.deduplicateModels(savedKnown)
            if !cleaned.isEmpty {
                self.knownModels = cleaned
            }
        }
        if let savedSelected = defaults.stringArray(forKey: selectedModelsKey) {
            let cleaned = Self.deduplicateModels(savedSelected)
            if !cleaned.isEmpty {
                self.selectedModels = cleaned
            }
        }
    }

    public var effectiveSaveDirectory: URL {
        let trimmed = saveDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: trimmed, isDirectory: true)
        }
        return StorageService.defaultBaseDirectory
    }

    public var parsedLanguages: [String] {
        return languagePreferences.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Ordered list of models to use for summarization. Never empty.
    public var effectiveModels: [String] {
        let cleaned = Self.deduplicateModels(selectedModels)
        return cleaned.isEmpty ? GeminiService.defaultModels : cleaned
    }

    public func isModelSelected(_ model: String) -> Bool {
        selectedModels.contains(model)
    }

    /// Toggles a model in `selectedModels`, keeping at least one model enabled.
    public func toggleModel(_ model: String) {
        if selectedModels.contains(model) {
            guard selectedModels.count > 1 else { return }
            selectedModels.removeAll { $0 == model }
        } else {
            let updated = selectedModels + [model]
            selectedModels = Self.orderModels(updated, accordingTo: knownModels)
        }
    }

    public func moveModels(from source: IndexSet, to destination: Int) {
        var reordered = knownModels
        var moving: [String] = []
        for idx in source.sorted(by: >) {
            moving.insert(reordered.remove(at: idx), at: 0)
        }
        let removedBeforeDestination = source.filter { $0 < destination }.count
        let targetIndex = max(0, min(reordered.count, destination - removedBeforeDestination))
        reordered.insert(contentsOf: moving, at: targetIndex)
        knownModels = reordered
        selectedModels = Self.orderModels(selectedModels, accordingTo: reordered)
    }

    public func addCustomModel(_ raw: String) {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("models/") {
            name = String(name.dropFirst("models/".count))
        }
        guard !name.isEmpty else { return }
        if !knownModels.contains(name) {
            knownModels.append(name)
        }
        if !selectedModels.contains(name) {
            selectedModels = Self.orderModels(selectedModels + [name], accordingTo: knownModels)
        }
    }

    /// Replaces `knownModels` with models fetched from the Gemini API, sorted newest to oldest,
    /// and restricts `selectedModels` to models present in the fetched list.
    public func applyFetchedModels(_ fetched: [String]) {
        let ordered = Self.sortModelsNewestFirst(Self.deduplicateModels(fetched))
        guard !ordered.isEmpty else { return }

        knownModels = ordered

        let kept = ordered.filter { selectedModels.contains($0) }
        if !kept.isEmpty {
            selectedModels = kept
        } else {
            let flashModels = ordered.filter { $0.lowercased().contains("flash") }
            selectedModels = flashModels.isEmpty ? [ordered[0]] : Array(flashModels.prefix(3))
        }
    }

    /// Sorts Gemini model IDs from newest version to oldest version.
    public static func sortModelsNewestFirst(_ models: [String]) -> [String] {
        let specializedMarkers = ["-tts", "-transcribe", "-robotics", "-computer-use", "-image"]
        return models.sorted { a, b in
            let va = extractVersion(from: a)
            let vb = extractVersion(from: b)
            if va.major != vb.major { return va.major > vb.major }
            if va.minor != vb.minor { return va.minor > vb.minor }

            let da = GeminiService.defaultModels.firstIndex(of: a)
            let db = GeminiService.defaultModels.firstIndex(of: b)
            if let da = da, let db = db { return da < db }
            if da != nil { return true }
            if db != nil { return false }

            let sa = specializedMarkers.contains { a.lowercased().contains($0) }
            let sb = specializedMarkers.contains { b.lowercased().contains($0) }
            if sa != sb { return !sa }

            return a < b
        }
    }

    private static func extractVersion(from model: String) -> (major: Int, minor: Int) {
        let lower = model.lowercased()
        let pattern = #"(?:^|-)(\d+)(?:\.(\d+))?(?=-|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
              let majorRange = Range(match.range(at: 1), in: lower),
              let major = Int(lower[majorRange]) else {
            return (0, 0)
        }
        var minor = 0
        if match.range(at: 2).location != NSNotFound,
           let minorRange = Range(match.range(at: 2), in: lower),
           let parsedMinor = Int(lower[minorRange]) {
            minor = parsedMinor
        }
        return (major, minor)
    }

    public func resetModelsToDefault() {
        knownModels = GeminiService.defaultModels
        selectedModels = GeminiService.defaultModels
    }

    private static func deduplicateModels(_ models: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for m in models {
            let trimmed = m.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func orderModels(_ models: [String], accordingTo reference: [String]) -> [String] {
        let unique = deduplicateModels(models)
        let inRef = reference.filter { unique.contains($0) }
        let extra = unique.filter { !inRef.contains($0) }
        return inRef + extra
    }

    private static func findEnvFileKey() -> String? {
        let currentDir = FileManager.default.currentDirectoryPath
        let candidates = [
            URL(fileURLWithPath: currentDir).appendingPathComponent("cli/.env"),
            URL(fileURLWithPath: currentDir).appendingPathComponent(".env"),
            URL(fileURLWithPath: currentDir).deletingLastPathComponent().appendingPathComponent("cli/.env"),
            URL(fileURLWithPath: currentDir).deletingLastPathComponent().appendingPathComponent(".env"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".env")
        ]

        for candidate in candidates {
            if let content = try? String(contentsOf: candidate, encoding: .utf8) {
                for line in content.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix("GEMINI_API_KEY=") {
                        var val = String(trimmed.dropFirst("GEMINI_API_KEY=".count))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                            val = String(val.dropFirst().dropLast())
                        } else if val.hasPrefix("'") && val.hasSuffix("'") && val.count >= 2 {
                            val = String(val.dropFirst().dropLast())
                        }
                        if !val.isEmpty { return val }
                    }
                }
            }
        }
        return nil
    }
}
