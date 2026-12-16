import Foundation

/// Saves captured requests to disk as they happen, keeping only bookkeeping in
/// memory. Built for the packet-tunnel extension, which iOS ends when it uses
/// too much. See `CaptureFiles` for the format.
public final class CaptureWriter: @unchecked Sendable {

    public struct Limits: Sendable {
        /// Requests per segment; also how many are dropped at a time.
        public var segmentRequests: Int
        public var maxRequests: Int
        public var maxBytes: Int
        /// Bytes saved of one body relayed in pieces.
        public var maxBodyBytes: Int

        public init(segmentRequests: Int = 1_000, maxRequests: Int = 10_000, maxBytes: Int = 1 << 30,
                    maxBodyBytes: Int = 100 << 20) {
            self.segmentRequests = segmentRequests
            self.maxRequests = maxRequests
            self.maxBytes = maxBytes
            self.maxBodyBytes = maxBodyBytes
        }
    }

    private final class Segment {
        let url: URL
        let index: Int32
        let bodies: Int32
        var bodyEnd: Int
        /// Bytes in files of their own.
        var ownFileBytes = 0
        var requests: Int

        init?(url: URL, requests: Int) {
            self.url = url
            self.requests = requests
            index = open(url.appendingPathComponent(CaptureFiles.index).path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
            bodies = open(url.appendingPathComponent(CaptureFiles.bodies).path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
            bodyEnd = bodies >= 0 ? Int(lseek(bodies, 0, SEEK_END)) : 0
            if index < 0 || bodies < 0 { return nil }
        }

        deinit {
            if index >= 0 { close(index) }
            if bodies >= 0 { close(bodies) }
        }
    }

    /// A request still in progress. It stays in the segment it started in.
    private struct Open {
        let segment: Segment
        var request = Body()
        var response = Body()
        var messages = 0
        var isEventStream = false
        var isGrowthScheduled = false
    }

    private struct Body {
        var saved = 0
        var spans: [CaptureLine.Span] = []
        /// Pieces not on disk yet; see `add(_:_:to:)`.
        var waiting = Data()
        var ownFile: OwnFile?
    }

    private final class OwnFile {
        let file: Int32
        var bytes = 0
        init?(_ url: URL) {
            file = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
            if file < 0 { return nil }
        }
        deinit { if file >= 0 { close(file) } }
    }

    /// Larger bodies get a file of their own, so the reader can map them
    /// even when several arrived at once.
    private static let ownFileThreshold = 32 * 1024
    /// How often an event stream's progress is written for the reader.
    private static let growthInterval = 0.5

    private let root: URL
    private let limits: Limits
    /// While off, new requests are not saved; ones already started still
    /// receive their response.
    private let isRecording: LockedFlag
    private let queue = DispatchQueue(label: "com.weaver.capture.writer", qos: .utility)
    private let encoder = CaptureFiles.encoder()

    private var current: Segment?
    /// Outlives `clear()`, so a name is never used twice.
    private var lastName = 0
    private var older: [(url: URL, requests: Int, bytes: Int)] = []
    private var openRequests: [UUID: Open] = [:]
    /// Recently finished requests, so a late event doesn't save one twice.
    private var finished: [UUID] = []
    private static let finishedKept = 256

    public init(root: URL, limits: Limits = Limits(), isRecording: LockedFlag = LockedFlag(true)) {
        self.root = root
        self.limits = limits
        self.isRecording = isRecording
        queue.async { self.load() }
    }

    /// Save `flow`'s current state. Call it whenever the flow changes, and
    /// with `isFinished` once it won't change any more.
    public func save(_ flow: Flow, isFinished: Bool = false) {
        let record = SharedFlowRecord(from: flow, capped: false)
        queue.async { self.write(record, isFinished: isFinished) }
    }

    /// Save the next piece of a body that isn't in the flow. Returns once it is
    /// written, so a sender that waits can't get ahead of the disk.
    public func add(_ chunk: Data, _ part: BodyPart, to flow: UUID) async {
        await withCheckedContinuation { done in
            queue.async {
                let body: WritableKeyPath<Open, Body> = part == .request ? \.request : \.response
                if var entry = self.openRequests[flow] {
                    self.openRequests[flow] = nil   // keep the buffer unique while it grows
                    let isLive = entry.isEventStream && part == .response
                    self.add(chunk, part, to: &entry[keyPath: body], of: flow, in: entry.segment, isLive: isLive)
                    if isLive, !entry.isGrowthScheduled {
                        entry.isGrowthScheduled = true
                        self.queue.asyncAfter(deadline: .now() + Self.growthInterval) { self.writeGrowth(of: flow) }
                    }
                    self.openRequests[flow] = entry
                }
                done.resume()
            }
        }
    }

    /// Delete everything captured so far. Requests in progress are forgotten.
    public func clear() {
        queue.async {
            self.openRequests = [:]
            self.current = nil
            self.older = []
            for segment in CaptureFiles.segments(in: self.root) {
                try? FileManager.default.removeItem(at: segment)
            }
        }
    }

    /// Wait until everything saved so far is on disk.
    public func flush() { queue.sync {} }

    // MARK: - On `queue`

    private func load() {
        let files = FileManager.default
        var attributes: [FileAttributeKey: Any] = [:]
        #if os(iOS)
        // Readable while the device is locked, which is when much of the
        // capturing happens, but not before its first unlock.
        attributes[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        try? files.createDirectory(at: root, withIntermediateDirectories: true, attributes: attributes)
        // Captured traffic contains credentials; keep it out of backups.
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var url = root
        try? url.setResourceValues(excluded)

        older = CaptureFiles.segments(in: root).map {
            ($0, Self.requestCount(in: $0), CaptureFiles.size(of: $0))
        }
        // Carry on with the last segment if it has room.
        if let last = older.last, last.requests < limits.segmentRequests {
            current = Segment(url: last.url, requests: last.requests)
            if current != nil { older.removeLast() }
        }
    }

    private static func requestCount(in segment: URL) -> Int {
        guard let data = try? Data(contentsOf: segment.appendingPathComponent(CaptureFiles.index),
                                   options: .alwaysMapped) else { return 0 }
        let marker = Data(#""new":true"#.utf8)
        var count = 0
        var start = data.startIndex
        while let found = data.range(of: marker, in: start..<data.endIndex) {
            count += 1
            start = found.upperBound
        }
        return count
    }

    private func write(_ full: SharedFlowRecord, isFinished: Bool) {
        var entry: Open
        var line = CaptureLine()
        if let known = openRequests[full.id] {
            entry = known
        } else {
            guard !finished.contains(full.id), isRecording.value, let segment = segmentForNewRequest() else { return }
            entry = Open(segment: segment)
            segment.requests += 1
            line.new = true
        }

        if isFinished {
            finish(&entry.request, in: entry.segment)
            finish(&entry.response, in: entry.segment)
        }
        append(full.requestBody, to: &entry.request, in: entry.segment)
        append(full.responseBody, to: &entry.response, in: entry.segment)

        entry.isEventStream = full.responseHeaders.isEventStream
        var record = full
        record.requestBody = nil
        record.responseBody = nil
        record.webSocketMessages = nil
        line.flow = record
        line.request = entry.request.spans.isEmpty ? nil : entry.request.spans
        line.response = entry.response.spans.isEmpty ? nil : entry.response.spans
        line.requestFile = entry.request.ownFile?.bytes
        line.responseFile = entry.response.ownFile?.bytes

        // A socket changes on every message; its own line only needs writing
        // when something else about it did.
        let messages = full.webSocketMessages ?? []
        let total = (full.webSocketMessagesDropped ?? 0) + messages.count
        let unsaved = messages.suffix(max(0, total - entry.messages))
        if unsaved.isEmpty || isFinished || line.new == true { write(line, to: entry.segment) }
        if !unsaved.isEmpty {
            write(CaptureLine(socket: full.id, messages: unsaved.map {
                $0.truncated(to: SharedFlowRecord.webSocketPayloadCap)
            }), to: entry.segment)
            entry.messages = total
        }

        if isFinished {
            openRequests[full.id] = nil
            finished.append(full.id)
            if finished.count > Self.finishedKept { finished.removeFirst() }
        } else {
            openRequests[full.id] = entry
        }
    }

    private func add(_ chunk: Data, _ part: BodyPart, to body: inout Body, of flow: UUID, in segment: Segment,
                     isLive: Bool) {
        if body.ownFile == nil {
            body.waiting.append(chunk)
            guard isLive || body.waiting.count > Self.ownFileThreshold else { return }
            body.ownFile = OwnFile(CaptureFiles.ownFile(part, of: flow, in: segment.url))
            write(body.waiting, to: body.ownFile, in: segment)
            body.waiting = Data()
        } else {
            write(chunk, to: body.ownFile, in: segment)
        }
    }

    private func writeGrowth(of flow: UUID) {
        guard let entry = openRequests[flow] else { return }
        openRequests[flow]?.isGrowthScheduled = false
        guard let bytes = entry.response.ownFile?.bytes else { return }
        write(CaptureLine(responseFile: bytes, growing: flow), to: entry.segment)
    }

    private func write(_ data: Data, to own: OwnFile?, in segment: Segment) {
        guard let own, own.bytes < limits.maxBodyBytes else { return }
        let part = data.prefix(limits.maxBodyBytes - own.bytes)
        guard Self.write(part, to: own.file) else { return }
        own.bytes += part.count
        segment.ownFileBytes += part.count
    }

    /// A body that stayed small goes with the others.
    private func finish(_ body: inout Body, in segment: Segment) {
        guard !body.waiting.isEmpty else { return }
        let waiting = body.waiting
        body.waiting = Data()
        append(waiting, to: &body, in: segment)
    }

    /// Append what `data` gained since the last save.
    private func append(_ data: Data?, to body: inout Body, in segment: Segment) {
        guard let data, data.count > body.saved else { return }
        let added = data.dropFirst(body.saved)
        guard Self.write(added, to: segment.bodies) else {
            // Keep offsets right after a partial write (a full disk).
            segment.bodyEnd = Int(lseek(segment.bodies, 0, SEEK_END))
            return
        }
        body.spans.append(.init(offset: segment.bodyEnd, count: added.count))
        body.saved = data.count
        segment.bodyEnd += added.count
    }

    private func write(_ line: CaptureLine, to segment: Segment) {
        guard var data = try? encoder.encode(line) else { return }
        data.append(0x0A)
        if !Self.write(data, to: segment.index) {
            // End the broken line so the next one can still be read.
            _ = Self.write(Data([0x0A]), to: segment.index)
        }
    }

    private static func write(_ data: Data, to file: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let n = Darwin.write(file, bytes.baseAddress! + done, bytes.count - done)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return false }
                done += n
            }
            return true
        }
    }

    private func segmentForNewRequest() -> Segment? {
        if let current, current.requests < limits.segmentRequests,
           current.bodyEnd + current.ownFileBytes < limits.maxBytes / 10 { return current }
        if let current {
            older.append((current.url, current.requests, CaptureFiles.size(of: current.url)))
        }
        dropOldest()
        // Named by time, and always after the newest one even if the clock
        // was set back.
        let newest = max(lastName, older.last.flatMap { Int($0.url.lastPathComponent) } ?? 0)
        let name = max(Int(Date().timeIntervalSince1970 * 1000), newest + 1)
        lastName = name
        let url = root.appendingPathComponent(String(format: "%015ld", name), isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        current = Segment(url: url, requests: 0)
        return current
    }

    /// Make room for one more full segment.
    private func dropOldest() {
        var requests = older.reduce(limits.segmentRequests) { $0 + $1.requests }
        var bytes = older.reduce(limits.maxBytes / 10) { $0 + $1.bytes }
        while let oldest = older.first, requests > limits.maxRequests || bytes > limits.maxBytes {
            try? FileManager.default.removeItem(at: oldest.url)
            requests -= oldest.requests
            bytes -= oldest.bytes
            older.removeFirst()
        }
    }
}
