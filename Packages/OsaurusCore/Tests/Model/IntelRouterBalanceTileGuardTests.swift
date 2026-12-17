import Foundation
import Testing

/// The Router Account balance was cut off on Rosy (build 92): the tile's icon
/// sat beside the value and left it about 110 pt. Source guard, since the
/// bug only shows in a rendered window.
struct IntelRouterBalanceTileGuardTests {
    @Test func metricTileGivesTheValueTheWholeTileWidth() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/Router/RouterAccountUsageCenterView.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let tile = try #require(source.range(of: "private func metricTile("))
        let body = String(source[tile.lowerBound...].prefix(2200))
        #expect(body.contains("VStack(alignment: .leading, spacing: 6)"))
        #expect(body.contains("minimumScaleFactor(0.5)"))
        #expect(body.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
    }
}
