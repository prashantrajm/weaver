import XCTest
@testable import WeaverCore
@testable import InspectorKit

@MainActor
final class SavedRequestsTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private func store() -> SavedRequests { SavedRequests(directory: directory) }

    private func flow(_ path: String = "/items", finished: Bool = true) -> Flow {
        let flow = Flow(method: "POST", url: URL(string: "https://api.example.com\(path)?q=1")!, scheme: "https",
                        host: "api.example.com", path: path,
                        requestHeaders: [.init(name: "Authorization", value: "Bearer secret")],
                        requestBody: Data("question".utf8), isTLS: true, clientDescription: "App/1.0")
        flow.statusCode = 201
        flow.responseHeaders = [.init(name: "Content-Type", value: "application/octet-stream")]
        flow.responseBody = Data([0, 1, 2, 255])
        if finished { flow.completedAt = flow.startedAt.addingTimeInterval(0.25) }
        return flow
    }

    func testSurvivesARestart() async throws {
        let original = flow()
        let first = store()
        let folder = try XCTUnwrap(first.addFolder("Login"))
        let result = await first.save(original, name: "  Create item ", in: folder.id)
        let saved = try XCTUnwrap(result)

        let second = store()
        XCTAssertEqual(second.requests, [saved])
        XCTAssertEqual(second.folders, [folder])
        XCTAssertEqual(saved.name, "Create item")
        XCTAssertEqual(saved.folderID, folder.id)

        let loaded = await second.open(saved.id)
        let opened = try XCTUnwrap(loaded)
        XCTAssertEqual(opened.id, saved.id)
        XCTAssertNotEqual(opened.id, original.id)
        XCTAssertEqual(opened.url, original.url)
        XCTAssertEqual(opened.requestHeaders, original.requestHeaders)
        XCTAssertEqual(opened.requestBody, original.requestBody)
        XCTAssertEqual(opened.responseBody, original.responseBody)
        XCTAssertEqual(opened.statusCode, 201)
        XCTAssertEqual(try XCTUnwrap(opened.durationMS), 250, accuracy: 1)
        XCTAssertTrue(opened.canResend)
        XCTAssertNil(second.errorMessage)
    }

    func testRenameMoveAndDelete() async throws {
        let saved = store()
        await saved.save(flow(), name: "")
        let request = try XCTUnwrap(saved.requests.first)
        XCTAssertEqual(request.name, "POST /items")

        let folder = try XCTUnwrap(saved.addFolder("A"))
        XCTAssertEqual(saved.addFolder("a"), folder)
        XCTAssertNil(saved.addFolder("  "))
        saved.update(request.id, name: "Renamed", folder: folder.id)
        saved.renameFolder(folder.id, to: "B")
        XCTAssertEqual(store().groups(matching: "").map(\.folder?.name), ["B"])
        XCTAssertEqual(store().requests.map(\.name), ["Renamed"])

        saved.deleteFolder(folder.id)
        XCTAssertEqual(store().requests.map(\.folderID), [nil])

        saved.delete(request.id)
        XCTAssertEqual(store().requests, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["index.json"])
    }

    func testForm() async throws {
        let saved = store()
        let form = SavedRequestForm(saving: flow())
        XCTAssertTrue(form.isNew)
        XCTAssertEqual(form.name, "POST /items")
        form.folder = .new
        XCTAssertFalse(form.canSave)
        form.newFolderName = "Orders"
        let didSave = await form.save(to: saved)
        XCTAssertTrue(didSave)
        let request = try XCTUnwrap(saved.requests.first)
        XCTAssertEqual(saved.folders.map(\.id), [request.folderID])

        let edit = SavedRequestForm(editing: request)
        XCTAssertEqual(edit.folder, .existing(try XCTUnwrap(request.folderID)))
        edit.name = "New name"
        edit.folder = .none
        _ = await edit.save(to: saved)
        XCTAssertEqual(saved.requests.map(\.name), ["New name"])
        XCTAssertEqual(saved.requests.map(\.folderID), [nil])
    }

    func testGroups() async throws {
        let saved = store()
        let zoo = try XCTUnwrap(saved.addFolder("Zoo")), empty = try XCTUnwrap(saved.addFolder("Empty"))
        await saved.save(flow("/one"), name: "One")
        await saved.save(flow("/two"), name: "Two", in: zoo.id)
        await saved.save(flow("/three"), name: "Three")
        XCTAssertEqual(saved.groups().map(\.folder), [nil, empty, zoo])
        XCTAssertEqual(saved.groups().map { $0.requests.map(\.name) }, [["Three", "One"], [], ["Two"]])
        XCTAssertEqual(saved.groups(matching: "/TWO").map(\.folder), [zoo])
        XCTAssertEqual(saved.groups(matching: "nothing"), [])
    }

    func testLosingTheIndexLosesNoRequest() async throws {
        await store().save(flow(), name: "Named")
        try Data("broken".utf8).write(to: directory.appendingPathComponent("index.json"))
        let recovered = store()
        XCTAssertEqual(recovered.requests.map(\.name), ["POST /items"])
        XCTAssertEqual(recovered.requests.map(\.statusCode), [201])
    }

    func testOpenStreamsAreSavedAsTheyStand() async throws {
        let plain = flow(finished: false)
        XCTAssertFalse(SavedRequests.canSave(plain))
        plain.responseHeaders = [.init(name: "Content-Type", value: "text/event-stream")]
        XCTAssertTrue(SavedRequests.canSave(plain))
        let saved = store()
        let result = await saved.save(plain, name: "Stream")
        let opened = await saved.open(try XCTUnwrap(result).id)
        XCTAssertNotNil(opened?.completedAt)
        XCTAssertNil(plain.completedAt)
    }

    func testFilesArePrivateAndNotBackedUp() async throws {
        await store().save(flow(), name: "x")
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testFailureIsReported() async throws {
        try Data().write(to: directory)
        let saved = store()
        let result = await saved.save(flow(), name: "x")
        XCTAssertNil(result)
        XCTAssertNotNil(saved.errorMessage)
        XCTAssertEqual(saved.requests, [])
    }
}
