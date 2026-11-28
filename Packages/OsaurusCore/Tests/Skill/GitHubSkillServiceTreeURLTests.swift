//
//  GitHubSkillServiceTreeURLTests.swift
//  OsaurusCoreTests
//
//  `/tree/<ref>/<path>` import links (#3366): the ref and path are kept, and
//  a link that could leave the repository it names is refused. Pure parsing,
//  no network.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("GitHub tree links")
@MainActor
struct GitHubSkillServiceTreeURLTests {
    @Test func treeLinkKeepsRefAndPath() throws {
        let repo = try GitHubSkillService.shared.parseGitHubURL(
            "https://github.com/acme/skills/tree/v2/plugins/pdf/")
        #expect(repo.owner == "acme" && repo.name == "skills")
        #expect(repo.branch == "v2" && repo.path == "plugins/pdf")
        #expect(repo.hasExplicitRef)
        #expect(repo.rawBaseURL == "https://raw.githubusercontent.com/acme/skills/v2")

        let bare = try GitHubSkillService.shared.parseGitHubURL("github.com/acme/skills/tree/dev")
        #expect(bare.branch == "dev" && bare.path.isEmpty && bare.hasExplicitRef)
    }

    @Test func repositoryLinksStillDetectTheBranch() throws {
        for link in ["https://github.com/acme/skills.git", "github.com/acme/skills", "acme/skills"] {
            let repo = try GitHubSkillService.shared.parseGitHubURL(link)
            #expect(repo.owner == "acme" && repo.name == "skills", "\(link)")
            #expect(repo.branch == "main" && repo.path.isEmpty && !repo.hasExplicitRef, "\(link)")
        }
    }

    @Test(arguments: [
        "https://github.com/acme/skills/tree/../other",
        "https://github.com/acme/skills/tree/%2E%2E/other",
        "https://github.com/acme/skills/tree/%2e/other",
        "https://github.com/acme/skills/tree/main/../../..",
        "https://github.com/acme/skills/tree/main/%2E%2E%2F%2E%2E",
        "https://github.com/acme/skills/blob/main/a/%2E%2E/b",
        "https://github.com/acme/skills/tree/%252E%252E/other",
        "https://github.com/acme/skills/tree/main%3Fref=x",
        "https://github.com/acme/skills/tree/main%23x",
        "https://github.com/acme/skills/tree/main%26path=x",
        "https://github.com/acme/skills/tree/a%5C..%5Cb",
        "https://github.com/acme/skills/tree/main/a%0Ab",
        "https://github.com/%2E%2E/skills/tree/main",
        "https://github.com/acme/%2E%2E/tree/main",
    ])
    func linksThatCouldLeaveTheRepositoryAreRefused(link: String) {
        #expect(throws: GitHubSkillError.self) {
            try GitHubSkillService.shared.parseGitHubURL(link)
        }
    }

    @Test func locationParsesRepoTreeBlobAndRaw() throws {
        let repo = try #require(GitHubLocation.parse(URL(string: "https://github.com/acme/skills.git")!))
        #expect(repo.repo == "skills" && repo.kind == .repo && repo.candidates == [.init(ref: nil, path: "")])

        let tree = try #require(GitHubLocation.parse(URL(string: "https://github.com/acme/skills/tree/feature/x/pdf")!))
        #expect(tree.kind == .tree)
        #expect(tree.candidates.first == .init(ref: "feature", path: "x/pdf"))
        #expect(tree.candidates.contains(.init(ref: "feature/x", path: "pdf")), "refs with slashes are tried")

        let raw = try #require(GitHubLocation.parse(URL(string: "https://raw.githubusercontent.com/a/b/main/SKILL.md")!))
        #expect(raw.kind == .raw && raw.tail == ["main", "SKILL.md"])

        #expect(GitHubLocation.parse(URL(string: "https://github.com/settings/tokens")!) == nil)
        #expect(GitHubLocation.parse(URL(string: "https://github.com/acme/skills/issues/3")!) == nil)
    }
}
