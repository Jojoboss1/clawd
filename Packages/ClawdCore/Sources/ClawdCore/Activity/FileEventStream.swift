import CoreServices
import Foundation

/// Recursive file-change notifications for a few folders (FSEvents). The handler is called on a
/// private queue with the changed file paths.
public final class FileEventStream: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "app.clawd.fsevents", qos: .utility)
    private let paths: [String]
    private let latency: Double
    private let handler: @Sendable ([String]) -> Void

    public init(paths: [String], latency: Double = 0.3, handler: @escaping @Sendable ([String]) -> Void) {
        self.paths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        self.latency = latency
        self.handler = handler
    }

    deinit { stop() }

    public var isWatchingAnything: Bool { !paths.isEmpty }

    public func start() {
        guard stream == nil, !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let me = Unmanaged<FileEventStream>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            me.handler(list)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
        else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }
}
