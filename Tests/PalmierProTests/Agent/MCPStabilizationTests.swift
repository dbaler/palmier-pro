import Foundation
import MCP
import Testing
@testable import PalmierPro

@Suite("MCP stabilization", .serialized)
@MainActor
struct MCPStabilizationTests {
    @Test func discoveryMergeReadbackValidationNoOpAndUndo() async throws {
        let video = Fixtures.clip(id: "video", start: 0, duration: 30)
        let image = Fixtures.clip(id: "still", mediaType: .image, start: 30, duration: 30)
        let editor = EditorViewModel()
        editor.timeline = Fixtures.timeline(tracks: [Fixtures.videoTrack(clips: [video, image])])
        let undoManager = UndoManager()
        editor.undo.attach(undoManager)

        let server = Server(name: "stabilization-test", version: "1.0.0",
                            capabilities: .init(tools: .init(listChanged: false)))
        await MCPService.registerTools(on: server, executor: ToolExecutor(editor: editor))
        let transports = await InMemoryTransport.createConnectedPair()
        let client = Client(name: "stabilization-test", version: "1.0.0")

        try await server.start(transport: transports.server)
        do {
            _ = try await client.connect(transport: transports.client)
            let (tools, _) = try await client.listTools()
            let tool = try #require(tools.first { $0.name == "set_clip_properties" })
            let schema = try #require(tool.inputSchema.objectValue?["properties"]?.objectValue?["stabilization"]?.objectValue)
            #expect(schema["type"]?.stringValue == "object")
            #expect(schema["properties"]?.objectValue?["mode"]?.objectValue?["enum"]?.arrayValue?.count == 2)

            let set = try await call(client, ["clipIds": .array([.string("video")]),
                                              "stabilization": .object(["enabled": .bool(true), "mode": .string("locked")])])
            #expect(set.isError != true)
            let receipt = try json(text(set.content))
            #expect((receipt["stabilizationAnalysis"] as? [String: String])?["video"] == "mediaMissing")

            let merge = try await call(client, ["clipIds": .array([.string("video")]),
                                                "stabilization": .object(["smoothness": .double(0.8)])])
            #expect(merge.isError != true)
            let read = try await stabilization(client)
            #expect(read?["mode"] as? String == "locked")
            #expect(read?["smoothness"] as? Double == 0.8)
            #expect(read?["cropLimit"] as? Double == 0.15)
            #expect(read?["analysis"] as? String == "mediaMissing")

            for invalid: [String: Value] in [
                ["cropLimit": .double(0.5)],
                ["smoothness": .double(-0.1)],
                ["mode": .string("tripod")],
                [:],
                ["enabled": .bool(false), "mode": .string("smooth")],
            ] {
                let result = try await call(client, ["clipIds": .array([.string("video")]), "stabilization": .object(invalid)])
                #expect(result.isError == true)
            }
            let onImage = try await call(client, ["clipIds": .array([.string("still")]),
                                                  "stabilization": .object(["enabled": .bool(true)])])
            #expect(onImage.isError == true)
            #expect(editor.clipFor(id: "still")?.stabilization == nil)
            #expect(editor.clipFor(id: "video")?.stabilization == Stabilization(mode: .locked, smoothness: 0.8))

            #expect(try await client.callTool(name: "undo").isError != true)
            #expect(editor.clipFor(id: "video")?.stabilization == Stabilization(mode: .locked))

            let off = try await call(client, ["clipIds": .array([.string("video")]),
                                              "stabilization": .object(["enabled": .bool(false)])])
            #expect(try json(text(off.content))["changed"] as? Bool == true)
            #expect(try await stabilization(client) == nil)
            let repeatOff = try await call(client, ["clipIds": .array([.string("video")]),
                                                    "stabilization": .object(["enabled": .bool(false)])])
            #expect(try json(text(repeatOff.content))["changed"] as? Bool == false)
        } catch {
            await server.stop()
            await client.disconnect()
            throw error
        }
        await server.stop()
        await client.disconnect()
    }

    private func call(_ client: Client, _ arguments: [String: Value]) async throws -> CallTool.Result {
        let (content, isError) = try await client.callTool(name: "set_clip_properties", arguments: arguments)
        return CallTool.Result(content: content, isError: isError)
    }

    private func stabilization(_ client: Client) async throws -> [String: Any]? {
        let timeline = try json(text(try await client.callTool(name: "get_timeline").content))
        let clips = (timeline["tracks"] as? [[String: Any]])?.first?["clips"] as? [[String: Any]]
        return clips?.first { $0["id"] as? String == "video" }?["stabilization"] as? [String: Any]
    }

    private func json(_ text: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func text(_ content: [Tool.Content]) throws -> String {
        for item in content {
            if case .text(let text, _, _) = item { return text }
        }
        throw CocoaError(.coderReadCorrupt)
    }
}
