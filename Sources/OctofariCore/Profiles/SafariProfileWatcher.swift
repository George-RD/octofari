import Darwin
import Foundation

/// Discovers Safari profiles and watches for live profile edits, additions,
/// deletions, and Full Disk Access permission grants without requiring a restart.
public final class SafariProfileWatcher: ProfileDiscoveryProviding, @unchecked Sendable {
    private let reader: SafariProfileDatabaseReader
    private let axFallback: SafariAXProfileFallback
    private let debounceInterval: TimeInterval
    private let fallbackPollInterval: TimeInterval
    private let queue = DispatchQueue(label: "com.octofari.safari-profile-watcher", qos: .utility)

    private var isWatching = false
    private var onChangeHandler: (@Sendable ([SafariProfile]) -> Void)?
    private var lastPublishedProfiles: [SafariProfile]?
    private var directorySources: [String: DispatchSourceFileSystemObject] = [:]
    private var debounceWorkItem: DispatchWorkItem?
    private var fallbackPollTimer: DispatchSourceTimer?

    public init(
        reader: SafariProfileDatabaseReader = SafariProfileDatabaseReader(),
        axFallback: SafariAXProfileFallback = SafariAXProfileFallback(),
        debounceInterval: TimeInterval = 0.35,
        fallbackPollInterval: TimeInterval = 3.0
    ) {
        self.reader = reader
        self.axFallback = axFallback
        self.debounceInterval = max(0.01, debounceInterval)
        self.fallbackPollInterval = max(0.1, fallbackPollInterval)
    }

    deinit {
        stopWatchingSync()
    }

    public func loadProfiles() -> [SafariProfile] {
        do {
            return try reader.readProfiles()
        } catch SafariProfileDatabaseError.databaseUnavailable {
            return axFallback.discoverProfiles()
        } catch {
            // If SQLite fails transiently while FDA is unavailable, fall back to AX.
            if !reader.hasReadableDatabase() {
                return axFallback.discoverProfiles()
            }
            return []
        }
    }

    public func startWatching(onChange: @escaping @Sendable ([SafariProfile]) -> Void) {
        queue.sync {
            stopWatchingLocked()
            self.isWatching = true
            self.onChangeHandler = onChange
            self.lastPublishedProfiles = self.loadProfiles()

            self.refreshWatchersLocked()
        }
    }

    public func stopWatching() {
        queue.sync {
            stopWatchingLocked()
        }
    }

    // MARK: - Internal Watch Management (must run on `queue`)

    private func stopWatchingSync() {
        queue.sync {
            stopWatchingLocked()
        }
    }

    private func stopWatchingLocked() {
        isWatching = false
        onChangeHandler = nil
        debounceWorkItem?.cancel()
        debounceWorkItem = nil

        fallbackPollTimer?.cancel()
        fallbackPollTimer = nil

        for (_, source) in directorySources {
            source.cancel()
        }
        directorySources.removeAll()
    }

    private func refreshWatchersLocked() {
        guard isWatching else { return }

        // Attach directory watchers for every accessible candidate parent directory.
        for dirPath in reader.parentDirectoryPaths() {
            guard directorySources[dirPath] == nil else { continue }
            if let source = makeDirectorySourceLocked(forPath: dirPath) {
                directorySources[dirPath] = source
            }
        }

        let hasLiveFSWatcher = !directorySources.isEmpty && reader.hasReadableDatabase()
        if hasLiveFSWatcher {
            stopFallbackTimerLocked()
        } else {
            startFallbackTimerLocked()
        }
    }

    private func makeDirectorySourceLocked(forPath path: String) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: queue
        )

        source.setEventHandler { [weak self] in
            guard let self, self.isWatching else { return }
            let flags = source.data
            if flags.contains(.rename) || flags.contains(.delete) {
                // Re-open the directory descriptor if it was replaced/moved.
                self.directorySources[path]?.cancel()
                self.directorySources.removeValue(forKey: path)
            }
            self.scheduleDebouncedReloadLocked()
        }

        source.setCancelHandler {
            close(fd)
        }

        source.resume()
        return source
    }

    private func scheduleDebouncedReloadLocked() {
        debounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.isWatching else { return }
            self.refreshWatchersLocked()
            self.evaluateAndNotifyIfChangedLocked()
        }
        debounceWorkItem = workItem
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    private func startFallbackTimerLocked() {
        guard fallbackPollTimer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now() + fallbackPollInterval,
            repeating: fallbackPollInterval,
            leeway: .milliseconds(250)
        )
        timer.setEventHandler { [weak self] in
            guard let self, self.isWatching else { return }
            self.refreshWatchersLocked()
            self.evaluateAndNotifyIfChangedLocked()
        }
        timer.resume()
        fallbackPollTimer = timer
    }

    private func stopFallbackTimerLocked() {
        fallbackPollTimer?.cancel()
        fallbackPollTimer = nil
    }

    private func evaluateAndNotifyIfChangedLocked() {
        guard isWatching, let handler = onChangeHandler else { return }
        let updated = loadProfiles()
        guard updated != lastPublishedProfiles else { return }
        lastPublishedProfiles = updated
        handler(updated)
    }
}
