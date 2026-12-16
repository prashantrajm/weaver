import Foundation

/// Reads what a `CaptureWriter` in another process saves. Each `poll()` only
/// reads what was added since the last one, and bodies are mapped from disk
/// rather than loaded.
public actor CaptureReader {
    private final class Segment {
        let url: URL
        var offset: UInt64 = 0
        var order: [UUID] = []
        var flows: [UUID: Flow] = [:]
        /// WebSocket requests, kept to add later messages to.
        var sockets: [UUID: SharedFlowRecord] = [:]
        init(url: URL) { self.url = url }
    }

    private let root: URL
    private var segments: [Segment] = []
    private let decoder = CaptureFiles.decoder()

    public init(root: URL) { self.root = root }

    /// Every saved request, oldest first, or nil if nothing changed. A changed
    /// request is a new `Flow`; the others are the same objects as before.
    public func poll() -> [Flow]? {
        let found = CaptureFiles.segments(in: root)
        var changed = false
        let kept = segments.filter { segment in found.contains { $0.lastPathComponent == segment.url.lastPathComponent } }
        if kept.count != segments.count {
            segments = kept
            changed = true
        }
        for url in found where !segments.contains(where: { $0.url.lastPathComponent == url.lastPathComponent }) {
            segments.append(Segment(url: url))
        }
        for segment in segments where read(segment) { changed = true }
        guard changed else { return nil }
        return segments.flatMap { segment in segment.order.compactMap { segment.flows[$0] } }
    }

    /// Delete everything saved so far. `notifyWriter` should tell the writer to
    /// clear too; what it saves after that is kept.
    public func clear(notifyWriter: @Sendable () -> Void) {
        let old = CaptureFiles.segments(in: root)
        notifyWriter()
        for url in old { try? FileManager.default.removeItem(at: url) }
        segments = []
    }

    private func read(_ segment: Segment) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: segment.url.appendingPathComponent(CaptureFiles.index))
        else { return false }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: segment.offset)) != nil,
              let data = try? file.readToEnd(),
              // A line still being written is read next time.
              let end = data.lastIndex(of: 0x0A) else { return false }
        segment.offset += UInt64(end - data.startIndex + 1)

        let bodies = open(segment.url.appendingPathComponent(CaptureFiles.bodies).path, O_RDONLY)
        defer { if bodies >= 0 { close(bodies) } }

        // Only a request's last line matters, so build each one once.
        var lines: [UUID: CaptureLine] = [:]
        var touched: [UUID] = []
        for raw in data[...end].split(separator: 0x0A) {
            guard let line = try? decoder.decode(CaptureLine.self, from: Data(raw)) else { continue }
            if let flow = line.flow {
                if lines.updateValue(line, forKey: flow.id) == nil { touched.append(flow.id) }
                if flow.isWebSocket == true {
                    var socket = flow
                    socket.webSocketMessages = segment.sockets[flow.id]?.webSocketMessages
                    segment.sockets[flow.id] = socket
                }
            } else if let id = line.socket, let messages = line.messages, let socket = segment.sockets[id] {
                let earlier = socket.webSocketMessages ?? []
                segment.sockets[id]?.webSocketMessages = earlier + messages
                if lines[id] == nil, !touched.contains(id) { touched.append(id) }
            } else if let id = line.growing {
                if lines[id] == nil, let flow = segment.flows[id] {
                    lines[id] = CaptureLine(flow: SharedFlowRecord(from: flow, capped: false))
                    touched.append(id)
                }
                lines[id]?.responseFile = line.responseFile
            }
        }
        for id in touched {
            var record: SharedFlowRecord
            if let socket = segment.sockets[id] {
                record = socket
                // The writer's own memory limit; every message was saved.
                record.webSocketMessagesDropped = nil
            } else if let flow = lines[id]?.flow {
                record = flow
            } else { continue }
            record.requestBody = Self.map(lines[id]?.request, in: bodies)
                ?? Self.map(lines[id]?.requestFile, at: CaptureFiles.ownFile(.request, of: id, in: segment.url))
                ?? record.requestBody
            record.responseBody = Self.map(lines[id]?.response, in: bodies)
                ?? Self.map(lines[id]?.responseFile, at: CaptureFiles.ownFile(.response, of: id, in: segment.url))
            if segment.flows.updateValue(record.toFlow(), forKey: id) == nil { segment.order.append(id) }
        }
        return !touched.isEmpty
    }

    private static func map(_ count: Int?, at url: URL) -> Data? {
        guard let count else { return nil }
        let file = open(url.path, O_RDONLY)
        guard file >= 0 else { return nil }
        defer { close(file) }
        return map(CaptureLine.Span(offset: 0, count: count), in: file)
    }

    private static func map(_ spans: [CaptureLine.Span]?, in file: Int32) -> Data? {
        guard let spans, file >= 0 else { return nil }
        let parts = spans.compactMap { map($0, in: file) }
        guard parts.count == spans.count else { return nil }
        return parts.count == 1 ? parts[0] : parts.reduce(into: Data()) { $0.append($1) }
    }

    private static func map(_ span: CaptureLine.Span, in file: Int32) -> Data? {
        var info = stat()
        guard span.count > 0, span.offset >= 0, fstat(file, &info) == 0,
              span.offset + span.count <= Int(info.st_size) else { return nil }
        let start = span.offset / Int(getpagesize()) * Int(getpagesize())
        let skipped = span.offset - start
        let length = span.count + skipped
        guard let base = mmap(nil, length, PROT_READ, MAP_PRIVATE, file, off_t(start)), base != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: base + skipped, count: span.count, deallocator: .custom { _, _ in munmap(base, length) })
    }
}
