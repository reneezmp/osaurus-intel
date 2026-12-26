//
//  IntelStopDuringToolArgumentsTests.swift
//  OsaurusCoreTests
//
//  Stop while a tool call's arguments are still streaming: the request is
//  closed, nothing runs and no second request goes out.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Intel Stop during tool arguments", .serialized)
struct IntelStopDuringToolArgumentsTests {
    @Test("Stop closes the stream and never runs the call")
    func stopWhileArgumentsStream() async throws {
        // Half an object, and a whole one the provider hasn't finished yet.
        for arguments in [#"{"timezone":"#, "{}"] {
            let fixture = ToolStreamFixture(
                host: "stop-args.invalid",
                steps: [IntelNoArgumentToolCallTests.chat(arguments: arguments, ending: "")],
                holdsLast: true)
            let stream = try await fixture.stream(type: .openaiLegacy)
            let (started, startedSignal) = AsyncStream<Void>.makeStream()
            let consumer = Task {
                var tools: [String] = []
                for try await delta in stream {
                    startedSignal.yield()
                    if StreamingToolHint.decodeDone(delta) != nil { tools.append(delta) }
                }
                return tools
            }
            var iterator = started.makeAsyncIterator()
            _ = await iterator.next()
            consumer.cancel()
            #expect(try await consumer.value.isEmpty)
            for _ in 0 ..< 200 where fixture.stoppedCount == 0 {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            #expect(fixture.stoppedCount == 1)
            // A call that ran would be followed by the next round's request.
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(fixture.requestCount == 1)
        }
    }
}
