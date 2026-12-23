import Foundation
import Testing
@testable import PalmierPro

@Suite("Opus 5.6 agent requests")
struct AgentOpus56Tests {
    @Test func requestBodyCarriesOutputLimitEffortAndThinkingBinding() throws {
        let body = AnthropicRequestBody.build(
            model: .opus56, system: "Instructions", tools: [], messages: [])
        #expect(body["model"] as? String == "claude-opus-5-6")
        #expect(body["max_tokens"] as? Int == 128_000)
        #expect((body["output_config"] as? [String: String])?["effort"] == "medium")
        let thinking = try #require(body["thinking"] as? [String: Any])
        #expect(thinking["type"] as? String == "adaptive")
        #expect(thinking["display"] as? String == "summarized")
        let binding = try #require(thinking["block_binding"] as? [String: String])
        #expect(binding == ["prefix_mismatch_behavior": "drop_block"])
        #expect(body["tool_choice"] == nil)
    }

    @Test func otherAnthropicModelsOmitThinkingBinding() throws {
        let body = AnthropicRequestBody.build(
            model: .opus5, system: "Instructions", tools: [], messages: [])
        let thinking = try #require(body["thinking"] as? [String: Any])
        #expect(thinking["block_binding"] == nil)
    }

    @Test func emptyTextThinkingBlockReplaysUnchanged() throws {
        let body = AnthropicRequestBody.build(
            model: .opus56, system: "Instructions", tools: [],
            messages: [
                AgentRequestMessage(role: .user, content: [.content(.text("Hi"))]),
                AgentRequestMessage(role: .assistant, content: [
                    .content(.thinking(text: "", signature: "sig-1")),
                    .content(.text("Hello")),
                ]),
                AgentRequestMessage(role: .user, content: [.content(.text("Next"))]),
            ])
        let messages = try #require(body["messages"] as? [[String: Any]])
        let assistant = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(assistant[0]["type"] as? String == "thinking")
        #expect(assistant[0]["thinking"] as? String == "")
        #expect(assistant[0]["signature"] as? String == "sig-1")
        #expect(assistant[0]["cache_control"] == nil)
    }

    @Test func parserSplitsConsecutiveThinkingBlocksAndIgnoresKeepalives() async throws {
        let events = try await parse([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"First"}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"s1"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"thinking","thinking":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"signature_delta","signature":"s2"}}"#,
            #"{"type":"content_block_stop","index":1}"#,
            #"{"type":"content_block_start","index":2,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"Done"}}"#,
            #"{"type":"content_block_stop","index":2}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#,
        ])
        #expect(events == [
            .thinkingStart, .thinkingDelta("First"), .thinkingSignature("s1"),
            .thinkingStart, .thinkingSignature("s2"),
            .textStart, .textDelta("Done"),
            .messageStop(stopReason: .endTurn),
        ])

        let final = try await presentAgentStream(stream(events), model: .opus56) { _ in }
        #expect(final.blocks.count == 3)
        guard case .thinking("First", "s1") = final.blocks[0],
              case .thinking("", "s2") = final.blocks[1],
              case .text("Done") = final.blocks[2] else {
            Issue.record("Thinking blocks were merged or reordered: \(final.blocks)")
            return
        }
    }

    @Test(arguments: [
        ("refusal", AgentStopReason.refusal), ("max_tokens", .maxTokens), ("tool_use", .toolUse),
        ("model_context_window_exceeded", .contextWindowExceeded),
    ])
    func parserReportsStopReason(raw: String, expected: AgentStopReason) async throws {
        let events = try await parse([#"{"type":"message_delta","delta":{"stop_reason":"\#(raw)"}}"#])
        #expect(events == [.messageStop(stopReason: expected)])
    }

    @Test func contextWindowStopReportsItsOwnError() {
        guard case .contextWindowExceeded(let model) = AgentServiceError.forStop(.contextWindowExceeded, model: .opus56) else {
            Issue.record("expected contextWindowExceeded")
            return
        }
        #expect(model == .opus56)
        #expect(AgentServiceError.forStop(.endTurn, model: .opus56) == nil)
    }

    @MainActor
    @Test func refusedAssistantTurnIsRemovedFromHistory() {
        let service = AgentService()
        let conversation = UUID()
        service.currentSessionId = conversation
        let user = AgentMessage(role: .user, blocks: [.text("hi")])
        let refused = AgentMessage(role: .assistant, blocks: [.text("I can't help with that.")])
        service.messages = [user, refused]

        service.removeAssistantTurn(id: refused.id, conversationID: conversation)

        #expect(service.messages.map(\.id) == [user.id])
    }

    @Test(arguments: ["{\"a\":", "[1,2]", "not json", ""])
    func invalidToolInputIsRejected(json: String) {
        #expect(AgentService.parseJSONObject(json) == nil)
    }

    @Test func validToolInputParses() throws {
        let object = try #require(AgentService.parseJSONObject(#"{"timelineId":"t1"}"#))
        #expect(object["timelineId"] as? String == "t1")
    }

    private func parse(_ payloads: [String]) async throws -> [AgentStreamEvent] {
        let lines = AsyncStream<String> { continuation in
            for payload in payloads { continuation.yield("data: " + payload) }
            continuation.finish()
        }
        var events: [AgentStreamEvent] = []
        let stream = AsyncThrowingStream<AgentStreamEvent, Error> { continuation in
            Task {
                do {
                    try await AnthropicSSE.parse(lines: lines, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
        for try await event in stream { events.append(event) }
        return events
    }

    private func stream(_ events: [AgentStreamEvent]) -> AsyncThrowingStream<AgentStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }
}
