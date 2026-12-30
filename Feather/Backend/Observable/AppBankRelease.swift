import Foundation

enum AppBankInstallRoute {
 case paired, handoff, bootstrap, export
 static func choose(paired: Bool, installed: Bool, bootstrap: Bool) -> Self {
  if paired { return .paired }
  if installed { return .handoff }
  return bootstrap ? .bootstrap : .export
 }
}

enum AppBankUpdatePreferences {
 static let automaticKey = "Feather.automaticUpdateChecks"
 static func shouldCheck(manual: Bool, defaults: UserDefaults = .standard) -> Bool {
  manual || (defaults.object(forKey: automaticKey) as? Bool ?? true)
 }
}

struct AppBankRelease: Decodable, Equatable {
 let build: String
 let version: String
 let notes: String
 let size: Int64
 let downloadURL: URL
 let sha256: String
 var installer: AppBankInstallerRelease? = nil
 static func trusted(_ url: URL) -> Bool {
  url.scheme == "https" && url.host == "cert.appbank.pw" && (url.port ?? 443) == 443 &&
   url.user == nil && url.password == nil && url.fragment == nil
 }
 private static func components(_ raw: String) -> [Int]? {
  let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
  guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
  let numbers = parts.compactMap { Int($0) }
  guard numbers.count == parts.count else { return nil }
  return numbers.count == 2 ? numbers + [0] : numbers
 }
 // Git hashes identify a build, but cannot establish its order.
 func isNewer(than installed: String) -> Bool {
  guard let current = Self.components(installed), let target = Self.components(version) else { return false }
  return current.lexicographicallyPrecedes(target)
 }
 func validate() throws {
  guard !build.isEmpty, Self.components(version) != nil, size > 0, size <= 300_000_000,
   Self.trusted(downloadURL), sha256.utf8.count == 64,
   sha256.allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase })
  else { throw AppBankUpdateError.message("Некорректные данные обновления.") }
  try installer?.release.validate()
 }
 func validateBundle(_ info: [String: Any], identifier: String = "thewonderofyou.Feather") throws {
  guard info["CFBundleIdentifier"] as? String == identifier,
   info["CFBundleVersion"] as? String == build,
   info["CFBundleShortVersionString"] as? String == version
  else { throw AppBankUpdateError.message("Загруженный файл не соответствует обновлению Feather.") }
 }
}

struct AppBankInstallerRelease: Decodable, Equatable {
 let build: String
 let version: String
 let size: Int64
 let downloadURL: URL
 let sha256: String
 var release: AppBankRelease { AppBankRelease(build: build, version: version, notes: "", size: size, downloadURL: downloadURL, sha256: sha256) }
}

enum AppBankUpdateError: LocalizedError {
 case message(String)
 var errorDescription: String? {
  if case .message(let text) = self { return text }
  return nil
 }
}
