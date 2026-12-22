import Foundation
import CoreServices

/// Watches indexed roots with FSEvents and reports changed paths.
/// APFS/HFS+ deliver fine-grained events; exFAT volumes are handled on mount.
final class FSEventsWatcher {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "rayfind.fsevents")
    private var pending: Set<String> = []
    private var flushWork: DispatchWorkItem?

    /// Called on the main thread with the paths changed during the debounce window.
    var onChanges: (([String]) -> Void)?

    func start(paths: [String]) {
        stop()
        guard !paths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            guard let cfArray = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }
            watcher.handle(changed: Array(cfArray.prefix(numEvents)))
        }

        let flags: UInt32 = UInt32(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagNoDefer |
            kFSEventStreamCreateFlagWatchRoot |
            kFSEventStreamCreateFlagIgnoreSelf
        )

        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.4,
            flags
        ) else {
            NSLog("RayFind: unable to create FSEvents stream")
            return
        }

        stream = newStream
        FSEventStreamSetDispatchQueue(newStream, queue)
        FSEventStreamStart(newStream)
    }

    func stop() {
        flushWork?.cancel()
        flushWork = nil
        pending.removeAll()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    private func handle(changed: [String]) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pending.formUnion(changed)
            self.flushWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let paths = Array(self.pending)
                self.pending.removeAll()
                DispatchQueue.main.async {
                    self.onChanges?(paths)
                }
            }
            self.flushWork = work
            self.queue.asyncAfter(deadline: .now() + 0.6, execute: work)
        }
    }

    deinit {
        stop()
    }
}
