import Foundation
import Testing
@testable import VoiceCore

/// Fixtures/repo-match.json: spoken names and their matches, which the bridge's TypeScript copy of
/// `matchRepo` reads too (bridge/src/repos.test.ts, specs/archive/save-to-repo.md step 3), so both match alike.
struct RepoMatchFixture: Decodable {
    struct Case: Decodable { let name: String, expect: String }
    let worktrees: [String]
    let cases: [Case]
}

@Test func theSharedRepoMatchFixtureMatchesAsTheListenerDoes() throws {
    let fixture = try JSONDecoder().decode(RepoMatchFixture.self, from: Data(try fixture("repo-match.json").utf8))
    #expect(fixture.worktrees.count == 6)
    #expect(fixture.cases.count > 20)
    for c in fixture.cases {
        let expected: RepoMatch
        switch c.expect {
        case "tie": expected = .tie
        case "miss": expected = .miss
        default: expected = .match(try #require(fixture.worktrees.first { worktreeFolder($0) == c.expect }, "\(c.expect)"))
        }
        #expect(matchRepo(repoKey(c.name), worktrees: fixture.worktrees) == expected, "\(c.name)")
    }
}
