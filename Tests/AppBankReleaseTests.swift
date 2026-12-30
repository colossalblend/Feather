import Foundation

@main
struct ReleaseTests {
 static func main() throws {
  let hash = String(repeating: "a", count: 64)
  func release(url: String = "https://cert.appbank.pw/Feather.ipa", size: Int64 = 1234, sha: String? = nil) -> AppBankRelease {
   AppBankRelease(build: "abc1234", version: "2.9.2", notes: "Исправления установки и исправление ошибок.", size: size, downloadURL: URL(string: url)!, sha256: sha ?? hash)
  }
  func fails(_ action: () throws -> Void) { do { try action(); fatalError("Expected validation failure") } catch {} }
  try release().validate()
  fails { try release(url: "https://cert.appbank.pw:8443/Feather.ipa").validate() }
  fails { try release(url: "https://cert.appbank.pw/Feather.ipa#other").validate() }
  fails { try release(sha: hash + "\n").validate() }
  var invalidPair = release()
  invalidPair.installer = AppBankInstallerRelease(build: "123", version: "1.1.0", size: 125,
   downloadURL: URL(string: "https://wrong.example/FeatherInstaller.ipa")!, sha256: hash)
  fails { try invalidPair.validate() }
  precondition(release().isNewer(than: "2.9.1"))
  precondition(release().isNewer(than: "2.9"))
  precondition(!release().isNewer(than: "2.9.2"))
  precondition(!release().isNewer(than: "2.10.0"))
  precondition(!release().isNewer(than: "2.9.2-debug"))
  precondition(!release().isNewer(than: ""))
  precondition(!release().isNewer(than: "2..0"))
  precondition(!release().isNewer(than: "2.9.1.0"))
  precondition(AppBankInstallRoute.choose(paired: true, installed: false, bootstrap: false) == .paired)
  precondition(AppBankInstallRoute.choose(paired: false, installed: false, bootstrap: false) == .export)
  precondition(AppBankInstallRoute.choose(paired: false, installed: true, bootstrap: false) == .handoff)
  precondition(AppBankInstallRoute.choose(paired: false, installed: false, bootstrap: true) == .bootstrap)
  fails { try release(url: "http://cert.appbank.pw/Feather.ipa").validate() }
  fails { try release(url: "https://evil.example/Feather.ipa").validate() }
  fails { try release(url: "https://cert.appbank.pw.evil.example/Feather.ipa").validate() }
  fails { try release(url: "https://user:pass@cert.appbank.pw/Feather.ipa").validate() }
  fails { try release(size: 0).validate() }
  fails { try release(size: 300_000_001).validate() }
  fails { try release(sha: "invalid").validate() }
  var info: [String: Any] = ["CFBundleIdentifier": "thewonderofyou.Feather", "CFBundleVersion": "abc1234", "CFBundleShortVersionString": "2.9.2"]
  try release().validateBundle(info)
  info["CFBundleVersion"] = "old"
  fails { try release().validateBundle(info) }
  info["CFBundleVersion"] = "abc1234"; info["CFBundleIdentifier"] = "other.app"
  fails { try release().validateBundle(info) }
  info["CFBundleIdentifier"] = "thewonderofyou.Feather"; info["CFBundleShortVersionString"] = "2.9.0"
  fails { try release().validateBundle(info) }
  let suite = "AppBankUpdateTests." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  precondition(AppBankUpdatePreferences.shouldCheck(manual: false, defaults: defaults))
  defaults.set(false, forKey: AppBankUpdatePreferences.automaticKey)
  precondition(!AppBankUpdatePreferences.shouldCheck(manual: false, defaults: defaults))
  precondition(AppBankUpdatePreferences.shouldCheck(manual: true, defaults: defaults))
  defaults.set(true, forKey: AppBankUpdatePreferences.automaticKey)
  precondition(AppBankUpdatePreferences.shouldCheck(manual: false, defaults: defaults))
  print("Release validation, version ordering and update preferences passed")
 }
}
