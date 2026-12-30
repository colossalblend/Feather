//
//  Server.swift
//  feather
//
//  Created by samara on 22.08.2024.
//  Copyright © 2024 Lakr Aream. All Rights Reserved.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR FEATHER
//

import Foundation
import Vapor
import NIOSSL
import NIOTLS
import SwiftUI
import IDeviceSwift
import NimbleExtensions

// MARK: - Class
class ServerInstaller: Identifiable, ObservableObject {
	let id = UUID()
	let port = Int.random(in: 4000...8000)
	private var _needsShutdown = false
    private(set) var startupError: Error?
    private(set) var manifestUrl: URL?
    private var _serverMethod = UserDefaults.standard.integer(forKey: "Feather.serverMethod")
    private var _didFallback = false
    private var _semiLocalHost: String = "127.0.0.1"
	
	var packageUrl: URL?
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	private var _server: Application?
	private let _attemptLock = NSLock()
	private var _payloadCoverage = PayloadCoverage()
	private var currentAttempt: PayloadCoverage {
		_attemptLock.lock(); defer { _attemptLock.unlock() }
		return _payloadCoverage
	}

	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) {
		self.app = app
		self.viewModel = viewModel
        _semiLocalHost = InstallationLinks.semiLocalHost(wifiAddress: Self.getLocalAddress(), onlyLocalhost: getIPFix())
	}
	
	deinit {
		_shutdownServer()
	}
	
    private func _startServer() throws {
        do {
            let server = try setupApp(port: port)
            _server = server
            try _configureRoutes()
            try server.server.start()
            _needsShutdown = true
            startupError = nil
        } catch {
            startupError = error
            _server?.shutdown()
            _server = nil
            throw error
        }
    }

    // Inspired by RyukSign's server self-check and ManifestService (GPL-3.0).
    // Probe /healthz, not /manifest: a diagnostic must not advance install status.
    @MainActor
    func prepare() async throws {
        try Task.checkCancellation()
        _resetAttempt()
        viewModel.uploadProgress = 0
        manifestUrl = nil
        guard let packageUrl else { throw installationError("Missing IPA file.") }
        _ = try payloadSize(at: packageUrl)
        do {
            if _server == nil { try _startServer() }
            var components = URLComponents(url: pageEndpoint, resolvingAgainstBaseURL: false)!
            components.path = "/healthz"
            let request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            let (data, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            guard (response as? HTTPURLResponse)?.statusCode == 200, data == Data(healthToken.utf8) else {
                throw installationError("Local installation server is unavailable.")
            }
        } catch {
            try Task.checkCancellation()
            guard _serverMethod == 0, !_didFallback else { throw error }
            try switchToSemiLocal()
            try await prepare()
            return
        }
        if _serverMethod == 1 {
            // Existing public services used by RyukSign. No AppBank server,
            // uploaded IPA, stored manifest or certificate is involved.
            var failures: [String] = []
            for endpoint in ["https://ryuksign-install.ryuksign.workers.dev/genPlist", "https://api.palera.in/genPlist"] {
                let url = InstallationLinks.manifestURL(identifier: app.identifier ?? "", name: app.name ?? "", version: app.version ?? "1", payload: payloadEndpoint, endpoint: endpoint)
                let host = url.host ?? "genPlist"
                do {
                    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
                    let (data, response) = try await URLSession.shared.data(for: request)
                    try Task.checkCancellation()
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        failures.append("\(host): HTTP \(status)")
                        continue
                    }
                    guard InstallationLinks.validatesManifest(data, identifier: app.identifier ?? "", payload: payloadEndpoint) else {
                        failures.append("\(host): \(String.localized("Invalid manifest"))")
                        continue
                    }
                } catch {
                    try Task.checkCancellation()
                    let cause = error as NSError
                    failures.append("\(host): \(cause.domain) \(cause.code)")
                    continue
                }
                manifestUrl = url
                break
            }
            guard manifestUrl != nil else {
                throw installationError("Could not load the installation manifest. Check your internet connection and try again.", details: failures)
            }
        }
    }

    @MainActor
    func recoverToSemiLocal() async throws -> Bool {
        try Task.checkCancellation()
        guard _serverMethod == 0, !_didFallback else { return false }
        try switchToSemiLocal()
        try await prepare()
        return true
    }

    private func switchToSemiLocal() throws {
        // This override belongs to this install only; keep the user's setting.
        _didFallback = true
        _shutdownServer()
        _server = nil
        _serverMethod = 1
        _semiLocalHost = "127.0.0.1"
        try _startServer()
    }

    func semiLocalHost() -> String { _semiLocalHost }

    func installationError(_ message: String, details: [String] = []) -> Error {
        let description = ([String.localized(message)] + details).joined(separator: "\n")
        return NSError(domain: "AppBank.Installation", code: -1, userInfo: [NSLocalizedDescriptionKey: description])
    }

    private let healthToken = UUID().uuidString

    private func payloadSize(at url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.int64Value, size > 0 else {
            throw installationError("Invalid or empty IPA file.")
        }
        return size
    }

    private func _resetAttempt() {
        _attemptLock.lock(); defer { _attemptLock.unlock() }
        _payloadCoverage = PayloadCoverage()
    }
		
	private func _configureRoutes() throws {
		_server?.get("*") { [weak self] req in
			guard let self else { return Response(status: .badGateway) }
			let attempt = self.currentAttempt
			let isDownload = req.method == .GET
			switch req.url.path {
			case plistEndpoint.path:
				if isDownload { self._updateStatus(.sendingManifest, for: attempt) }
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "text/xml",
				], body: .init(data: installManifestData))
			case displayImageSmallEndpoint.path:
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "image/png",
				], body: .init(data: displayImageSmallData))
			case displayImageLargeEndpoint.path:
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "image/png",
				], body: .init(data: displayImageLargeData))
			case payloadEndpoint.path:
				guard let packageUrl = packageUrl else {
					return Response(status: .notFound)
				}
				
				let size: Int64
				do { size = try self.payloadSize(at: packageUrl) }
				catch {
					if isDownload { self._updateStatus(.broken(error), for: attempt) }
					return Response(status: .notFound)
				}
				if isDownload { self._updateStatus(.sendingPayload, for: attempt) }
				let range = req.headers.first(name: .range)
				
				return req.fileio.streamFile(
					at: packageUrl.path
				) { result in
					guard isDownload else { return }
					switch result {
					case .success:
						if attempt.record(rangeHeader: range, size: size) {
							self._updateStatus(.installing, for: attempt)
						} else {
							self._updateStatus(.sendingPayload, for: attempt)
						}
					case .failure(let error):
						self._updateStatus(.broken(error), for: attempt)
					}

				}
            case "/healthz":
                return Response(status: .ok, headers: ["Cache-Control": "no-store"], body: .init(string: self.healthToken))
			case "/install":
				var headers = HTTPHeaders()
				headers.add(name: .contentType, value: "text/html")
				return Response(status: .ok, headers: headers, body: .init(string: self.html))
			default:
				return Response(status: .notFound)
			}
		}
	}
	
	private func _shutdownServer() {
		guard _needsShutdown else { return }
		
		_needsShutdown = false
		_server?.server.shutdown()
		_server?.shutdown()
	}
	
	private func _updateStatus(_ newStatus: InstallerStatusViewModel.InstallerStatus, for attempt: PayloadCoverage) {
		DispatchQueue.main.async {
			guard self.currentAttempt === attempt else { return }
			switch self.viewModel.status {
			case .installing, .completed, .broken: return
			case .sendingPayload:
				if case .sendingManifest = newStatus { return }
			default: break
			}
			if case .broken = newStatus, attempt.isComplete { return }
			if case .sendingPayload = newStatus { self.viewModel.uploadProgress = attempt.fraction }
			self.viewModel.status = newStatus
		}
	}
		
	func getServerMethod() -> Int {
		_serverMethod
	}
	
	func getIPFix() -> Bool {
		UserDefaults.standard.bool(forKey: "Feather.ipFix")
	}
}
