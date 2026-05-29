import Foundation
import Combine

/// Downloads and manages the on-disk lifecycle of the local LLM that
/// powers the "advanced" text polish pass.
///
/// Design goals:
///   - **Explicit opt-in.** No model bytes are fetched until the user
///     clicks "Download Model" in Preferences. Nothing leaves the device
///     until they say so.
///   - **Visible on disk.** Weights live under
///     `~/Library/Application Support/Vani/models/<id>/` so the user can
///     inspect / back up / delete them by hand if they want to.
///   - **Observable.** SwiftUI preferences bind to `state` and update
///     live while the download runs.
///   - **Recoverable.** A partial / failed download leaves the directory
///     in a clean state so the next attempt starts from scratch.
///
/// We download the raw files directly from Hugging Face's CDN rather
/// than via a dedicated hub client, because it keeps dependencies to
/// zero and the file list for MLX community model repos is small and
/// predictable.
///
/// Not marked `@MainActor` at the class level so `AppDelegate` can
/// construct it as a stored property; instead, every write to
/// `@Published state` is explicitly hopped onto the main queue below.
final class ModelInstaller: ObservableObject {

    // MARK: - Models we offer

    struct Model: Equatable {
        /// Short stable identifier used for on-disk directory naming and
        /// UserDefaults keys. Never displayed to the user.
        let id: String

        /// Hugging Face repo id, e.g. `mlx-community/Qwen2.5-0.5B-Instruct-4bit`.
        let repoId: String

        /// Human-readable name shown in the UI.
        let displayName: String

        /// Rough download footprint shown in the UI before we know the
        /// real byte total.
        let approxSizeMB: Int

        /// Files we actually need on disk. Anything not in this list
        /// (READMEs, images, optimizer states, etc.) is skipped.
        let requiredFiles: [String]
    }

    /// Default model Vani downloads. Small enough that first-launch users
    /// aren't scared off (~280 MB), big enough to meaningfully clean up
    /// proper nouns and punctuation.
    static let defaultModel = Model(
        id: "qwen2.5-0.5b-instruct-4bit",
        repoId: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
        displayName: "Qwen 2.5 0.5B Instruct (4-bit)",
        approxSizeMB: 280,
        requiredFiles: [
            "config.json",
            "tokenizer.json",
            "tokenizer_config.json",
            "special_tokens_map.json",
            "model.safetensors"
        ]
    )

    // MARK: - State

    enum State: Equatable {
        case notInstalled
        case downloading(receivedBytes: Int64, totalBytes: Int64, currentFile: String)
        case installed
        case failed(message: String)

        var isInstalled: Bool {
            if case .installed = self { return true }
            return false
        }

        var isDownloading: Bool {
            if case .downloading = self { return true }
            return false
        }
    }

    @Published private(set) var state: State

    // MARK: - Deps

    let model: Model
    private let settings: SettingsManager

    private var session: URLSession
    private var currentTask: URLSessionDownloadTask?
    private var currentObservation: NSKeyValueObservation?

    init(model: Model = defaultModel, settings: SettingsManager = .shared) {
        self.model = model
        self.settings = settings

        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 30 * 60  // allow slow connections
        self.session = URLSession(configuration: config)

        // Reconcile persisted "installed" flag with what's actually on disk.
        // Stops us from trusting UserDefaults if the user deleted the
        // directory manually or the download was interrupted last time.
        let diskHasModel = Self.filesPresent(for: model)
        if diskHasModel {
            self.state = .installed
            if !settings.isLLMModelInstalled {
                settings.isLLMModelInstalled = true
            }
        } else {
            self.state = .notInstalled
            if settings.isLLMModelInstalled {
                settings.isLLMModelInstalled = false
                settings.isLLMPolishEnabled = false
            }
        }
    }

    // MARK: - Public API

    var modelDirectory: URL {
        Self.modelDirectory(for: model)
    }

    var isInstalled: Bool { state.isInstalled }
    var isBusy: Bool { state.isDownloading }

    func install() {
        guard !isBusy else { return }
        setState(.downloading(
            receivedBytes: 0,
            totalBytes: Int64(model.approxSizeMB) * 1_000_000,
            currentFile: "Preparing…"
        ))

        Task.detached { [weak self] in
            await self?.performInstall()
        }
    }

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        currentObservation?.invalidate()
        currentObservation = nil

        // Leave any partial files behind so a retry can start clean —
        // we wipe the directory on entry to `install()` if needed.
        setState(.notInstalled)
    }

    func uninstall() {
        cancel()
        let dir = modelDirectory
        if FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.removeItem(at: dir)
        }
        settings.isLLMModelInstalled = false
        settings.isLLMPolishEnabled = false
        setState(.notInstalled)
    }

    // MARK: - State helpers

    private func setState(_ newValue: State) {
        if Thread.isMainThread {
            self.state = newValue
        } else {
            DispatchQueue.main.async { self.state = newValue }
        }
    }

    // MARK: - Download engine

    private func performInstall() async {
        do {
            // Wipe any leftover partial install — simpler than trying to
            // resume and much safer (partial safetensors is unusable).
            let dir = modelDirectory
            if FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.removeItem(at: dir)
            }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            let total = Int64(model.approxSizeMB) * 1_000_000
            var received: Int64 = 0

            for file in model.requiredFiles {
                setState(.downloading(receivedBytes: received, totalBytes: total, currentFile: file))

                let url = URL(string: "https://huggingface.co/\(model.repoId)/resolve/main/\(file)")!
                let target = dir.appendingPathComponent(file)
                let fileBytes = try await download(url: url,
                                                   to: target,
                                                   fileLabel: file,
                                                   bytesBefore: received,
                                                   totalEstimate: total)
                received += fileBytes
            }

            // Sanity check — if any required file is missing, bail out.
            guard Self.filesPresent(for: model) else {
                throw NSError(domain: "Vani.ModelInstaller", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Some files failed to land on disk."])
            }

            await MainActor.run { self.settings.isLLMModelInstalled = true }
            setState(.installed)
            print("[Vani][install] ✅ model ready at \(dir.path)")
        } catch {
            print("[Vani][install] ❌ \(error)")
            // Leave the directory behind for debugging; user can click
            // "Retry" or "Remove" from the UI.
            setState(.failed(message: error.localizedDescription))
        }
    }

    /// Download one file, streaming progress updates into `state` as it
    /// goes. Returns the number of bytes actually pulled so the caller
    /// can update its cumulative total.
    private func download(url: URL,
                          to target: URL,
                          fileLabel: String,
                          bytesBefore: Int64,
                          totalEstimate: Int64) async throws -> Int64 {

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int64, Error>) in
            let task = session.downloadTask(with: url) { [weak self] tempURL, response, error in
                guard let self else {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                self.currentObservation?.invalidate()
                self.currentObservation = nil
                self.currentTask = nil

                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                guard let tempURL else {
                    continuation.resume(throwing: URLError(.cannotOpenFile))
                    return
                }

                let http = response as? HTTPURLResponse
                if let http, !(200...299).contains(http.statusCode) {
                    continuation.resume(throwing: NSError(
                        domain: "Vani.ModelInstaller",
                        code: http.statusCode,
                        userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) for \(url.lastPathComponent)"]
                    ))
                    return
                }

                do {
                    if FileManager.default.fileExists(atPath: target.path) {
                        try FileManager.default.removeItem(at: target)
                    }
                    try FileManager.default.moveItem(at: tempURL, to: target)
                    let size = (try? FileManager.default
                        .attributesOfItem(atPath: target.path)[.size] as? Int64) ?? 0
                    continuation.resume(returning: size)
                } catch {
                    continuation.resume(throwing: error)
                }
            }

            currentTask = task

            // Progress via KVO. `task.progress` is an NSProgress whose
            // fractionCompleted ticks forward as bytes arrive.
            let observation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                guard let self else { return }
                let fileBytes = progress.completedUnitCount
                let runningTotal = bytesBefore + fileBytes
                self.setState(.downloading(
                    receivedBytes: runningTotal,
                    totalBytes: max(totalEstimate, runningTotal),
                    currentFile: fileLabel
                ))
            }
            currentObservation = observation

            task.resume()
        }
    }

    // MARK: - Disk layout

    static func modelDirectory(for model: Model) -> URL {
        let fm = FileManager.default
        let support = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return support
            .appendingPathComponent("Vani", isDirectory: true)
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(model.id, isDirectory: true)
    }

    /// True if every required file for `model` is present on disk. Cheap
    /// pre-flight check we use to reconcile `UserDefaults` with reality
    /// at launch time.
    static func filesPresent(for model: Model) -> Bool {
        let dir = modelDirectory(for: model)
        let fm = FileManager.default
        for name in model.requiredFiles {
            if !fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
                return false
            }
        }
        return true
    }
}
