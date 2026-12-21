import AppKit

// weaver-mcp: MCP over stdio for clients that launch a command. Each line on
// stdin is a JSON-RPC message; it is posted to the server inside the running
// Weaver app and the reply is written to stdout as one line.
//
// With --headless, a tool call while Weaver is closed starts it in the
// background: no window and no Dock icon. It quits after the assistant does.

let headless = CommandLine.arguments.dropFirst().contains("--headless")
let bundleID = "com.weaver.app"
let supportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Weaver")
let endpointFile = supportDirectory.appendingPathComponent("mcp-endpoint.json")
let standbyFile = supportDirectory.appendingPathComponent("mcp-standby.json")
let launchTimeout: TimeInterval = 30

let turnOn = "turn on Settings › AI Assistants › Allow AI assistants"
let notRunning = "Weaver isn't running. Open Weaver and \(turnOn). To let the assistant start Weaver in the background, add --headless after weaver-mcp in its setup."
let serverOff = "Weaver is open but its MCP server is off. In Weaver, \(turnOn)."
let neverAllowed = "Weaver can't start in the background until you allow assistants. Open Weaver and \(turnOn)."

struct Endpoint: Decodable {
    let port: Int
    let token: String
}

struct Failure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Weaver is closed, or not listening.
struct Unreachable: Error {}

func reply(_ line: String) async -> String? {
    let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    let id = message?["id"]
    do {
        let (data, status) = try await deliver(line, method: message?["method"] as? String, id: id)
        if status == 202 || data.isEmpty { return nil }
        if status == 200 { return String(decoding: data, as: UTF8.self) }
        let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
            .flatMap { ($0["error"] as? [String: Any])?["message"] as? String }
        return failure(id: id, detail ?? "Weaver answered HTTP \(status).")
    } catch let error as Failure {
        return failure(id: id, error.message)
    } catch {
        return failure(id: id, notRunning)
    }
}

/// Posts to Weaver. While it's closed, answers what needs no traffic from the
/// standby file, and starts it for anything else when allowed to.
func deliver(_ line: String, method: String?, id: Any?) async throws -> (Data, Int) {
    do {
        return try await post(line)
    } catch is Unreachable {
        if let standby = standbyReply(method: method, id: id, line: line) { return (standby, 200) }
        guard headless else {
            throw Failure(isWeaverRunning() ? serverOff : notRunning)
        }
        let app = try await launchWeaver()
        let deadline = Date().addingTimeInterval(launchTimeout)
        while true {
            do {
                return try await post(line)
            } catch is Unreachable {
                if app.isTerminated { throw Failure(neverAllowed) }
                if Date() > deadline { throw Failure("Weaver started but didn't answer within \(Int(launchTimeout)) seconds. It may be waiting on a macOS prompt, such as a keychain request.") }
                try await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}

func post(_ line: String) async throws -> (Data, Int) {
    guard let data = try? Data(contentsOf: endpointFile),
          let endpoint = try? JSONDecoder().decode(Endpoint.self, from: data) else { throw Unreachable() }
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(endpoint.port)/mcp")!)
    request.httpMethod = "POST"
    request.httpBody = Data(line.utf8)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
    request.setValue(String(getpid()), forHTTPHeaderField: "Weaver-Client-PID")
    do {
        let (body, response) = try await URLSession.shared.data(for: request)
        return (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
    } catch {
        throw Unreachable()
    }
}

/// The handshake and tool list Weaver saved the last time its server ran.
/// Notifications need no reply.
func standbyReply(method: String?, id: Any?, line: String) -> Data? {
    guard let method else { return nil }
    guard let id, !(id is NSNull) else { return Data() }
    guard let data = try? Data(contentsOf: standbyFile),
          let standby = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          var result = (standby["replies"] as? [String: Any])?[method] else { return nil }
    if method == "initialize", var initialize = result as? [String: Any] {
        let requested = ((try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["params"]
            as? [String: Any])?["protocolVersion"] as? String
        if let requested, (standby["supportedVersions"] as? [String])?.contains(requested) == true {
            initialize["protocolVersion"] = requested
        }
        result = initialize
    }
    return try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": result])
}

func isWeaverRunning() -> Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
}

func launchWeaver() async throws -> NSRunningApplication {
    if isWeaverRunning() { throw Failure(serverOff) }
    // Not UserDefaults(suiteName:): inside the app bundle that is this process's own domain, which it refuses.
    guard CFPreferencesCopyAppValue("mcpEnabled" as CFString, bundleID as CFString) as? Bool == true else {
        throw Failure(neverAllowed)
    }
    // This helper lives in Weaver.app/Contents/MacOS, so the main bundle is the app.
    let appURL = Bundle.main.bundleURL.pathExtension == "app"
        ? Bundle.main.bundleURL
        : NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    guard let appURL else { throw Failure("Couldn't find Weaver.app.") }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.arguments = ["--headless", "--owner-pid", String(getpid())]
    configuration.activates = false
    configuration.addsToRecentItems = false
    configuration.createsNewApplicationInstance = false
    do {
        return try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
    } catch {
        throw Failure("Couldn't start Weaver: \(error.localizedDescription)")
    }
}

func failure(id: Any?, _ text: String) -> String? {
    guard let id, !(id is NSNull) else { return nil }
    let object: [String: Any] = ["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": text]]
    return (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) }
}

for try await line in FileHandle.standardInput.bytes.lines {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let output = await reply(trimmed) else { continue }
    FileHandle.standardOutput.write(Data((output.replacingOccurrences(of: "\n", with: "") + "\n").utf8))
}
