public struct ThemeMessagePreferences: Codable, Equatable, Hashable, Sendable { public init() {} }
public enum AppearanceMode: String, Codable, Sendable { case system, light, dark }
import Foundation
enum ThemeCompiler { static let rawLibrary = try! JSONDecoder().decode(DesignWorkingDocument.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))); static let library = try! rawLibrary.resolvingColors() }
func L(_ s: String) -> String { s }
