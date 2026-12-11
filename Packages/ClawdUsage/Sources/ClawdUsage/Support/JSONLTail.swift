import Foundation

/// Incremental, byte-level JSONL reading.
enum JSONLTail {
    struct FileInfo: Sendable, Equatable {
        var inode: UInt64
        var size: UInt64
        var modified: Date
    }

    static func info(_ path: String) -> FileInfo? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        let mtime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
        return FileInfo(inode: UInt64(st.st_ino), size: UInt64(max(0, st.st_size)), modified: Date(timeIntervalSince1970: mtime))
    }

    /// Reads `url` starting at `offset` and calls `onLine` for every COMPLETE line (newline excluded).
    /// A trailing line without `\n` is not consumed. Returns the offset just past the last newline.
    @discardableResult
    static func forEachLine(
        in url: URL,
        from offset: UInt64,
        chunkSize: Int = 4 << 20,
        onBytesRead: (Int) -> Void = { _ in },
        onLine: (UnsafeRawBufferPointer) -> Void
    ) throws -> UInt64 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        var carry: [UInt8] = []
        var totalRead: UInt64 = 0
        while true {
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            totalRead += UInt64(chunk.count)
            onBytesRead(chunk.count)
            chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let base = raw.baseAddress else { return }
                let n = raw.count
                var start = 0
                while start < n {
                    guard let hit = memchr(base + start, 0x0A, n - start) else { break }
                    let nl = base.distance(to: UnsafeRawPointer(hit))
                    let piece = UnsafeRawBufferPointer(start: base + start, count: nl - start)
                    if carry.isEmpty {
                        onLine(piece)
                    } else {
                        carry.append(contentsOf: piece)
                        carry.withUnsafeBytes { onLine($0) }
                        carry.removeAll(keepingCapacity: true)
                    }
                    start = nl + 1
                }
                if start < n {
                    carry.append(contentsOf: UnsafeRawBufferPointer(start: base + start, count: n - start))
                }
            }
        }
        return offset + totalRead - UInt64(carry.count)
    }

    /// Walks the file's lines from the END backwards (the last line may lack `\n`).
    /// `body` returns true to stop. Reads at most `maxBytes` from the end.
    static func forEachLineReversed(
        in url: URL,
        chunkSize: Int = 256 << 10,
        maxBytes: UInt64 = 256 << 20,
        body: (UnsafeRawBufferPointer) -> Bool
    ) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        var position = size
        let floor = size > maxBytes ? size - maxBytes : 0
        // Bytes at the start of the already-read region that may be an incomplete line.
        var head: [UInt8] = []
        while position > floor {
            let readSize = Int(min(UInt64(chunkSize), position - floor))
            position -= UInt64(readSize)
            try handle.seek(toOffset: position)
            guard let chunk = try handle.read(upToCount: readSize), !chunk.isEmpty else { break }
            var buffer = [UInt8](chunk)
            buffer.append(contentsOf: head)
            let atStart = position == floor
            // Lines fully contained: after the first newline (unless we are at the start of the region).
            var end = buffer.count
            var stop = false
            buffer.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var i = end - 1
                while i >= 0 {
                    if raw[i] == 0x0A {
                        if i + 1 < end, body(UnsafeRawBufferPointer(start: base + i + 1, count: end - i - 1)) {
                            stop = true
                            return
                        }
                        end = i
                    }
                    i -= 1
                }
                if atStart, end > 0, body(UnsafeRawBufferPointer(start: base, count: end)) {
                    stop = true
                }
            }
            if stop { return }
            head = Array(buffer[0..<end])
        }
    }

    /// Byte substring test (memmem).
    @inline(__always)
    static func contains(_ haystack: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = haystack.baseAddress, haystack.count >= needle.count else { return false }
        return needle.withUnsafeBytes { n in
            memmem(base, haystack.count, n.baseAddress!, n.count) != nil
        }
    }
}
