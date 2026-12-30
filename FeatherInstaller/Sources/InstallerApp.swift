import SwiftUI
import Zip

private final class LocalTransfer: NSObject, URLSessionTaskDelegate {
 func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                 newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
  completionHandler(nil)
 }
}

@main
struct FeatherInstallerApp: App {
 @StateObject private var model = InstallerModel()
 var body: some Scene {
  WindowGroup {
   VStack(spacing: 22) {
    Image(systemName: "shippingbox.and.arrow.backward.fill").font(.system(size: 64)).foregroundStyle(.orange)
    Text("Feather Installer").font(.title.bold())
    Text(model.stage).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    if model.busy { ProgressView() }
    if let error = model.error { Text(error).foregroundStyle(.red).multilineTextAlignment(.center) }
    if !model.busy, model.pending != nil {
     Button(model.saved ? "Повторить установку" : "Повторить передачу") { model.retry() }.buttonStyle(.borderedProminent)
    }
    if model.waiting {
     Button("Завершить ожидание") { model.stopWaiting() }.buttonStyle(.bordered)
    }
    Text("Установщик обновлений Feather").font(.footnote).foregroundStyle(.secondary)
   }.padding(28).onOpenURL { model.open($0) }
  }
 }
}

@MainActor
final class InstallerModel: ObservableObject {
 @Published var stage = "Открой обновление в основном Feather. Подписанный файл появится здесь автоматически."
 @Published var error: String?
 @Published var busy = false
 @Published var pending: InstallerHandoff?
 @Published private(set) var saved = false
 @Published private(set) var waiting = false
 private var server: InstallerServer?
 private var attemptID: UUID?
 private var timer: Task<Void, Never>?
 private let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Installer", isDirectory: true)
 private var ipa: URL { directory.appendingPathComponent("Update.ipa") }
 init() {
  if let data = try? Data(contentsOf: directory.appendingPathComponent("request.json")),
     let saved = try? JSONDecoder().decode(InstallerHandoff.self, from: data),
     (try? saved.validate()) != nil, FileManager.default.fileExists(atPath: ipa.path) {
   pending = saved; self.saved = true; stage = "Feather \(saved.version) сохранён. Можно повторить установку."
  }
 }
 func open(_ url: URL) {
  if url.absoluteString == "\(InstallerHandoff.scheme)://resume" { return }
  do { let request = try InstallerHandoff.parse(url); receive(request) }
  catch { self.error = error.localizedDescription }
 }
 func retry() { if let pending { receive(pending) } }
 private func receive(_ request: InstallerHandoff) {
  guard !busy else {
   let same = pending.map { request.canResumeTransfer(from: $0) } ?? false
   stage = same ? "Эта версия уже передана в Installer. Проверь установку на экране «Домой»." : "Сначала заверши предыдущую установку."
   Task {
    var ack = URLRequest(url: request.acknowledgement, timeoutInterval: 3)
    ack.httpMethod = "POST"
    ack.httpBody = try? JSONEncoder().encode(InstallerReceipt(build: request.build, sha256: request.sha256,
        cleanup: URL(string: "http://127.0.0.1:\(request.receiptPort)/complete/\(request.token)")!, busy: true))
    _ = try? await URLSession.shared.data(for: ack, delegate: LocalTransfer())
   }
   return
  }
  busy = true; error = nil; pending = request; saved = false
  BackgroundAudioManager.shared.start()
  Task {
   do {
    try request.validate()
    timer?.cancel(); server = nil
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    stage = "Проверка обновления Feather \(request.version)…"
    if (try? await Self.verifyBundle(request, ipa: ipa)) == nil {
     stage = "Получение подписанного обновления Feather \(request.version)…"
     do { try await download(request) }
     catch let error as URLError where [.cannotConnectToHost, .networkConnectionLost, .timedOut].contains(error.code) {
      stage = "Передача прервалась. Повторная попытка…"
      try await Task.sleep(nanoseconds: 750_000_000)
      try await download(request)
     }
    }
    saved = true
    try JSONEncoder().encode(request).write(to: directory.appendingPathComponent("request.json"), options: .atomic)
    stage = "Подготовка установки…"
    let attempt = UUID()
    attemptID = attempt
    let local = InstallerServer(ipa: ipa, request: request, completed: { [weak self] in
     Task { @MainActor in
      try? await Task.sleep(nanoseconds: 500_000_000)
       guard self?.attemptID == attempt else { return }
       self?.confirmed()
     }
    }, delivered: { [weak self] in
     Task { @MainActor in if self?.attemptID == attempt { self?.delivered() } }
    })
    server = local
    try await local.prepare()
    // A retry after the sending app has exited uses the already saved file.
    var ack = URLRequest(url: request.acknowledgement, timeoutInterval: 3)
    ack.httpMethod = "POST"; ack.setValue("application/json", forHTTPHeaderField: "Content-Type")
    ack.httpBody = try JSONEncoder().encode(InstallerReceipt(build: request.build, sha256: request.sha256, cleanup: local.cleanup))
    _ = try? await URLSession.shared.data(for: ack, delegate: LocalTransfer())
    guard let manifest = local.manifest, await UIApplication.shared.open(InstallationLinks.installURL(manifest: manifest)) else { throw URLError(.cannotOpenFile) }
    guard server === local else { return }
    waiting = true
    stage = "Подтверди установку Feather в системном окне."
    timer = Task { [weak self] in
     try? await Task.sleep(nanoseconds: 300_000_000_000)
     guard !Task.isCancelled, let self else { return }
     self.stopWaiting()
    }
   } catch {
    stage = saved ? "Файл сохранён. Повтори установку без новой передачи." : "Повтори передачу. Если Feather уже закрылся, запусти обновление в нём заново."
    self.error = error.localizedDescription; busy = false; server = nil; attemptID = nil
    BackgroundAudioManager.shared.stop()
   }
  }
 }
 func stopWaiting() {
  guard waiting else { return }
  timer?.cancel(); server = nil; busy = false; waiting = false; attemptID = nil
  stage = "Открой основной Feather и проверь версию. При ошибке можно повторить установку сохранённого файла."
  BackgroundAudioManager.shared.stop()
 }
 private func download(_ request: InstallerHandoff) async throws {
  let query = URLRequest(url: request.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
  let (temporary, response) = try await URLSession.shared.download(for: query, delegate: LocalTransfer())
  let fm = FileManager.default
  defer { try? fm.removeItem(at: temporary) }
  try request.checkTransfer(url: response.url, status: (response as? HTTPURLResponse)?.statusCode, length: response.expectedContentLength)
  stage = "Проверка размера, SHA-256 и содержимого IPA…"
  let staged = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("ipa")
  try fm.moveItem(at: temporary, to: staged)
  defer { try? fm.removeItem(at: staged) }
  try await Self.verifyBundle(request, ipa: staged)
  if fm.fileExists(atPath: ipa.path) { _ = try fm.replaceItemAt(ipa, withItemAt: staged) }
  else { try fm.moveItem(at: staged, to: ipa) }
 }
 private nonisolated static func verifyBundle(_ request: InstallerHandoff, ipa: URL) async throws {
  try request.verifyFile(ipa)
  let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: work) }
  Zip.addCustomFileExtension("ipa")
  try Zip.unzipFile(ipa, destination: work, overwrite: false, password: nil)
  let apps = try FileManager.default.contentsOfDirectory(at: work.appendingPathComponent("Payload"), includingPropertiesForKeys: nil).filter { $0.pathExtension == "app" }
  guard apps.count == 1 else { throw HandoffError.package }
  func requiredFile(_ name: String) throws -> URL {
   let file = apps[0].appendingPathComponent(name)
   let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
   guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) > 0 else { throw HandoffError.package }
   return file
  }
  let data = try Data(contentsOf: requiredFile("Info.plist"))
  guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw HandoffError.package }
  _ = try requiredFile(request.executable(in: info))
  _ = try requiredFile("embedded.mobileprovision")
 }
 private func delivered() { stage = "iOS получила файл. Дождись установки и открой основной Feather." }
 private func confirmed() {
  timer?.cancel(); server = nil; pending = nil; busy = false; saved = false; waiting = false; attemptID = nil
  try? FileManager.default.removeItem(at: directory)
  stage = "Feather обновлён. Временный файл удалён."
  BackgroundAudioManager.shared.stop()
 }
}
