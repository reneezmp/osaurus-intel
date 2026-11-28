//
//  ChatTitleServiceTests.swift
//  osaurusTests
//
//  Pin the sanitizer contract for AI-generated chat titles. `sanitize` is a
//  pure function, so we can lock in the quality gate without a model.
//  Upstream's cases first, then Intel's rejection of reasoning and cut
//  replies (synthetic data).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("ChatTitleService sanitize")
struct ChatTitleServiceTests {

    @Test("clean title passes through unchanged")
    func cleanTitle() {
        #expect(ChatTitleService.sanitize("Fixing a SwiftUI Layout Bug") == "Fixing a SwiftUI Layout Bug")
    }

    @Test("wrapping quotes and trailing punctuation are stripped")
    func quotesAndPunctuation() {
        #expect(ChatTitleService.sanitize("\"Planning a Trip to Kyoto.\"") == "Planning a Trip to Kyoto")
        #expect(ChatTitleService.sanitize("“Weekly Meal Prep Ideas!”") == "Weekly Meal Prep Ideas")
        #expect(ChatTitleService.sanitize("'Rust Borrow Checker Basics…'") == "Rust Borrow Checker Basics")
    }

    @Test("leading Title: label is dropped")
    func titleLabel() {
        #expect(ChatTitleService.sanitize("Title: Debugging Python Imports") == "Debugging Python Imports")
        #expect(ChatTitleService.sanitize("TITLE:  Tax Filing Questions") == "Tax Filing Questions")
    }

    @Test("markdown emphasis is stripped")
    func markdown() {
        #expect(ChatTitleService.sanitize("**Docker Compose Setup**") == "Docker Compose Setup")
        #expect(ChatTitleService.sanitize("# Resume Review") == "Resume Review")
    }

    @Test("only the first non-empty line is used")
    func firstLineOnly() {
        let raw = "\n\nGarden Irrigation Plan\nThis title captures the topic."
        #expect(ChatTitleService.sanitize(raw) == "Garden Irrigation Plan")
    }

    @Test("structural markup characters reject the title outright")
    func corruptedOutput() {
        #expect(ChatTitleService.sanitize("{\"title\": \"Chat\"}") == nil)
        #expect(ChatTitleService.sanitize("<title>Chat</title>") == nil)
        #expect(ChatTitleService.sanitize("icon|label|prompt") == nil)
    }

    @Test("empty and whitespace output rejects")
    func emptyOutput() {
        #expect(ChatTitleService.sanitize("") == nil)
        #expect(ChatTitleService.sanitize("   \n\n  ") == nil)
        #expect(ChatTitleService.sanitize("\"...\"") == nil)
    }

    @Test("long output is capped at the word budget")
    func wordCap() {
        let raw = "one two three four five six seven eight nine ten"
        #expect(ChatTitleService.sanitize(raw) == "one two three four five six seven eight")
    }

    @Test("character clamp lands on a word boundary")
    func characterClamp() throws {
        let raw = "Comprehensive Kubernetes Deployment Troubleshooting Walkthrough Guide"
        let unwrapped = try #require(ChatTitleService.sanitize(raw))
        #expect(unwrapped.count <= ChatTitleService.maxTitleChars)
        #expect(!unwrapped.hasSuffix(" "))
        #expect(raw.hasPrefix(unwrapped))
    }

    @Test("auto titles ship default-on")
    func defaultOn() {
        #expect(ChatConfiguration.default.autoGenerateChatTitles == true)
    }

    // MARK: Intel: reasoning and deliberation

    private func response(_ content: String?, finish: String?) -> ChatCompletionResponse {
        ChatCompletionResponse(
            id: nil, object: nil, created: nil, model: "fixture",
            choices: [
                .init(
                    index: 0,
                    message: .init(role: "assistant", content: content, tool_calls: nil, reasoning_content: nil),
                    finish_reason: finish)
            ],
            usage: nil)
    }

    @Test("The leaked deliberation string is not a title, however the reply ended")
    func leakedStringIsRejected() {
        let leaked = "Top Level Contents* (Wait, Dropbox"
        #expect(ChatTitleService.sanitize(leaked) == nil)
        #expect(ChatTitleService.title(from: response(leaked, finish: "stop")) == nil)
        #expect(ChatTitleService.title(from: response(leaked, finish: "length")) == nil)
        #expect(ChatTitleService.title(from: response(leaked, finish: nil)) == nil)
    }

    @Test("A cut or filtered reply is never a title")
    func cutReplyIsRejected() {
        for finish in ["length", "max_tokens", "incomplete", "content_filter"] {
            #expect(ChatTitleService.title(from: response("Top Level Contents", finish: finish)) == nil)
        }
        #expect(ChatTitleService.title(from: response("Top Level Contents", finish: "stop")) == "Top Level Contents")
        #expect(ChatTitleService.title(from: response("Top Level Contents", finish: nil)) == "Top Level Contents")
        #expect(ChatTitleService.title(from: response(nil, finish: "stop")) == nil)
    }

    @Test("Think blocks are removed, including unopened and unclosed ones")
    func thinkBlocks() {
        #expect(ChatTitleService.sanitize("<think>\nWait, Dropbox\n</think>\nDropbox Folder Listing")
            == "Dropbox Folder Listing")
        #expect(ChatTitleService.sanitize("<Thinking>hmm</Thinking> Dropbox Folder Listing")
            == "Dropbox Folder Listing")
        #expect(ChatTitleService.sanitize("The folder is Dropbox\n</think>\n\nDropbox Folder Listing")
            == "Dropbox Folder Listing")
        #expect(ChatTitleService.sanitize("<think>\nThe user wants a folder listing") == nil)
        #expect(ChatTitleService.sanitize("Dropbox Folder Listing\n<think>checking") == "Dropbox Folder Listing")
        #expect(ChatTitleService.sanitize("Only reasoning</think>") == nil)
    }

    @Test("Deliberation written as the answer is rejected")
    func deliberation() {
        for raw in [
            "Wait, the folder is Dropbox",
            "Hmm, a short title",
            "Folder Listing (actually, Dropbox)",
            "The user is asking about folders",
            "Let me think about a title",
            "We need to produce a title",
            "Contents of [Dropbox",
            "Dropbox) folder",
            "Here is a title for this chat:\nDropbox Folder Listing",
            "The question concerns the top level of a Dropbox folder and what it holds so a title could be that one",
        ] {
            #expect(ChatTitleService.sanitize(raw) == nil, "\(raw)")
        }
    }

    @Test("Ordinary titles with brackets, asterisks or 'wait' still pass")
    func ordinaryTitlesPass() {
        for raw in [
            "Resume Review (Second Draft)", "Using A* Pathfinding", "Airport Wait Times",
            "Why We Need Sleep", "Let Me Explain Docker", "Dropbox 文件夹（顶层）",
        ] {
            #expect(ChatTitleService.sanitize(raw) == raw)
        }
    }

    @Test("A cap that cuts inside a bracket drops the bracket")
    func capInsideBracket() {
        #expect(ChatTitleService.sanitize("Setting Up Docker Compose For Local Development (Part 2)")
            == "Setting Up Docker Compose For Local Development")
        #expect(ChatTitleService.sanitize("one two three four five six seven (eight nine)")
            == "one two three four five six seven")
    }
}
