import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A capability URL transfers only a signed IPA, never a key or certificate password.
struct InstallerHandoff: Codable, Equatable {
 static let scheme = "appbank-feather-installer"
 static let bundleIdentifier = "pw.appbank.FeatherInstaller"
 let source: URL
 let sha256: String
 let size: Int64
 let identifier: String
 let version: String
 let build: String
 let token: String

 // Keep the cleanup address in Feather's receipt valid when retrying a saved IPA.
 var receiptPort: Int { 50001 + (Int(token.prefix(6), radix: 16) ?? 0) % 10000 }
 func canResumeTransfer(from previous: Self) -> Bool {
  identifier == previous.identifier && version == previous.version && build == previous.build &&
   sha256 == previous.sha256 && size == previous.size
 }

 func validate() throws {
  guard let port = source.port, (1024...65535).contains(port),
        token.range(of: #"^[a-f0-9]{32}\z"#, options: .regularExpression) != nil,
        source.absoluteString == "http://127.0.0.1:\(port)/transfer/\(token)/Update.ipa",
        sha256.range(of: #"^[a-f0-9]{64}\z"#, options: .regularExpression) != nil,
        size > 0, size <= 300_000_000,
        identifier == "thewonderofyou.Feather", !version.isEmpty, !build.isEmpty
  else { throw HandoffError.invalid }
 }
 func checkTransfer(url: URL?, status: Int?, length: Int64) throws {
  guard url == source, status == 200, length == -1 || length == size else { throw HandoffError.transfer }
 }
 func executable(in info: [String: Any]) throws -> String {
  guard info["CFBundleIdentifier"] as? String == identifier,
        info["CFBundleVersion"] as? String == build,
        info["CFBundleShortVersionString"] as? String == version,
        info["CFBundlePackageType"] as? String == "APPL",
        let name = info["CFBundleExecutable"] as? String, !name.isEmpty,
        name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { throw HandoffError.package }
  return name
 }
 #if canImport(CryptoKit)
 static func fingerprint(_ file: URL) throws -> (size: Int64, sha256: String) {
  let handle = try FileHandle(forReadingFrom: file)
  defer { try? handle.close() }
  var hash = SHA256(), count: Int64 = 0
  while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
   count += Int64(chunk.count)
   guard count <= 300_000_000 else { throw HandoffError.integrity }
   hash.update(data: chunk)
  }
  return (count, hash.finalize().map { String(format: "%02x", $0) }.joined())
 }
 func verifyFile(_ file: URL) throws {
  let actual = try Self.fingerprint(file)
  guard actual.size == size, actual.sha256 == sha256 else { throw HandoffError.integrity }
 }
 #endif
 var acknowledgement: URL {
  var parts = URLComponents(url: source, resolvingAgainstBaseURL: false)!
  parts.path = "/ack/\(token)"
  return parts.url!
 }
 func link() throws -> URL {
  try validate()
  var parts = URLComponents()
  parts.scheme = Self.scheme; parts.host = "install"
  parts.queryItems = [URLQueryItem(name: "request", value: try JSONEncoder().encode(self).base64EncodedString())]
  return parts.url!
 }
 static func parse(_ url: URL) throws -> Self {
  guard url.scheme == scheme, url.host == "install", url.path.isEmpty,
        url.user == nil, url.password == nil, url.port == nil, url.fragment == nil,
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
        items.count == 1, items[0].name == "request",
        let value = items[0].value, value.count <= 8192,
        let data = Data(base64Encoded: value) else { throw HandoffError.invalid }
  let request = try JSONDecoder().decode(Self.self, from: data)
  try request.validate()
  return request
 }
}

struct InstallerReceipt: Codable {
 let build: String
 let sha256: String
 let cleanup: URL
 var busy: Bool? = nil
}

enum HandoffError: LocalizedError {
 case invalid, transfer, integrity, package
 var errorDescription: String? {
  switch self {
  case .invalid: return "Некорректный запрос установки."
  case .transfer: return "Feather не передал файл полностью."
  case .integrity: return "Размер или контрольная сумма файла не совпадают."
  case .package: return "Содержимое IPA не соответствует обновлению Feather."
  }
 }
}
