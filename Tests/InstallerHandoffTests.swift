import Foundation

@main struct HandoffTests {
 static func main() throws {
  let token = String(repeating: "a", count: 32), hash = String(repeating: "b", count: 64)
  func request(source: String? = nil, size: Int64 = 1234, id: String = "thewonderofyou.Feather", sha: String? = nil, key: String? = nil) -> InstallerHandoff {
   InstallerHandoff(source: URL(string: source ?? "http://127.0.0.1:23456/transfer/\(token)/Update.ipa")!, sha256: sha ?? hash,
        size: size, identifier: id, version: "2.9.2", build: "newbuild", token: key ?? token)
  }
  func fails(_ action: () throws -> Void) { do { try action(); fatalError("Expected failure") } catch {} }
  let valid = request()
  try valid.validate()
  let decoded = try InstallerHandoff.parse(valid.link())
  precondition(decoded == valid)
  precondition(decoded.receiptPort == valid.receiptPort)
  precondition((50001...60000).contains(valid.receiptPort))
  precondition(valid.canResumeTransfer(from: decoded))
  precondition(!valid.canResumeTransfer(from: request(sha: String(repeating: "c", count: 64))))
  precondition(valid.acknowledgement.path == "/ack/\(token)")
  for url in ["http://evil.example:23456/transfer/\(token)/Update.ipa", "file:///Update.ipa", "http://127.0.0.1:80/transfer/\(token)/Update.ipa", "http://user:pass@127.0.0.1:23456/transfer/\(token)/Update.ipa", "http://127.0.0.1:23456/wrong", "http://127.0.0.1:23456/transfer/\(token)/Update.ipa?x=1"] { fails { try request(source: url).validate() } }
  fails { try request(size: 0).validate() }
  fails { try request(size: 300_000_001).validate() }
  fails { try request(id: InstallerHandoff.bundleIdentifier).validate() }
  fails { try request(sha: "bad").validate() }
  fails { try request(key: "bad").validate() }
  fails { _ = try InstallerHandoff.parse(URL(string: "\(InstallerHandoff.scheme)://install?request=bad")!) }
  fails { _ = try InstallerHandoff.parse(URL(string: "https://evil.example/install")!) }
  fails { try request(sha: hash + "\n").validate() }
  let link = try valid.link().absoluteString
  for bad in [link + "#fragment", link.replacingOccurrences(of: "//install", with: "//user@install:1234")] {
   fails { _ = try InstallerHandoff.parse(URL(string: bad)!) }
  }
  let info = ["CFBundleIdentifier": valid.identifier, "CFBundleVersion": valid.build,
              "CFBundleShortVersionString": valid.version, "CFBundlePackageType": "APPL", "CFBundleExecutable": "Feather"]
  let executable = try valid.executable(in: info)
  precondition(executable == "Feather")
  for field in info.keys {
   var bad = info; bad[field] = "../other"
   fails { _ = try valid.executable(in: bad) }
  }
  try valid.checkTransfer(url: valid.source, status: 200, length: -1)
  try valid.checkTransfer(url: valid.source, status: 200, length: valid.size)
  fails { try valid.checkTransfer(url: valid.source, status: 206, length: valid.size) }
  fails { try valid.checkTransfer(url: valid.source, status: 200, length: valid.size - 1) }
  fails { try valid.checkTransfer(url: valid.acknowledgement, status: 200, length: valid.size) }
  #if canImport(CryptoKit)
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  try Data("abc".utf8).write(to: file)
  let abc = request(size: 3, sha: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  try abc.verifyFile(file)
  try Data("abd".utf8).write(to: file)
  fails { try abc.verifyFile(file) }
  try Data("ab".utf8).write(to: file)
  fails { try abc.verifyFile(file) }
  #endif
  print("Installer handoff checks passed")
 }
}
