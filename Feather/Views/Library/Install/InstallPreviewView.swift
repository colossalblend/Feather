//
//  InstallPreview.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import SwiftUI
import NimbleViews
import IDeviceSwift

struct InstallPreviewView: View {
	@Environment(\.dismiss) var dismiss
	@AppStorage("Feather.useShareSheetForArchiving") private var _useShareSheet = false
	@State private var _isWebviewPresenting = false
	@State private var started = false
	@State private var checking = false
	@State private var showRetry = false
	@State private var confirmRetry = false
	@State private var progressUnavailable = false
	@State private var requestTask: Task<Void, Never>?
	@State private var progressTask: Task<Void, Never>?
	@State private var stalledTask: Task<Void, Never>?

	let app: AppInfoPresentable
	let isSharing: Bool
	@StateObject var viewModel: InstallerStatusViewModel
	@StateObject var installer: ServerInstaller

	init(app: AppInfoPresentable, isSharing: Bool = false) {
		self.app = app
		self.isSharing = isSharing
		let viewModel = InstallerStatusViewModel(isIdevice: UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 1)
		self._viewModel = StateObject(wrappedValue: viewModel)
		self._installer = StateObject(wrappedValue: ServerInstaller(app: app, viewModel: viewModel))
	}

	private var canRetry: Bool {
		guard !checking, installer.packageUrl != nil, !_isWebviewPresenting else { return false }
		switch viewModel.status {
		case .broken, .completed(.failure): return true
		case .ready, .sendingManifest, .sendingPayload: return showRetry
		default: return false
		}
	}

	var body: some View {
		ScrollView {
			VStack(spacing: 10) {
				InstallProgressView(app: app, viewModel: viewModel, checking: checking,
					sharing: isSharing, progressUnavailable: progressUnavailable)
				if canRetry {
					Button { confirmRetry = true } label: {
						Label(installationText("Try Again", "Повторить"), systemImage: "arrow.clockwise")
							.frame(maxWidth: .infinity, minHeight: 32)
					}
					.confirmationDialog(installationText("Send another request only if iOS didn’t start the installation.", "Повторите запрос, только если iOS не начала установку."), isPresented: $confirmRetry, titleVisibility: .visible) {
						Button(installationText("Send Again", "Повторить запрос")) {
							guard canRetry else { return }
							if case .sendingPayload = viewModel.status {
								_requestInstallation(useFallback: false)
							} else { _requestInstallation(useFallback: showRetry) }
						}
					}
				} else if case .completed(.success) = viewModel.status, let id = app.identifier {
					Button { UIApplication.openApp(with: id) } label: {
						Text(installationText("Open", "Открыть")).frame(maxWidth: .infinity, minHeight: 32)
					}
				}
			}
			.buttonStyle(.borderedProminent)
			.padding(12)
			.background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
			.padding(.horizontal)
			.padding(.vertical, 18)
		}
		.sheet(isPresented: $_isWebviewPresenting) {
			SafariRepresentableView(url: installer.pageEndpoint).ignoresSafeArea()
		}
		.onReceive(viewModel.$status) { status in
			switch status {
			case .sendingPayload, .installing:
				_stopRequest()
				if case .sendingPayload = status, !viewModel.isIDevice {
					stalledTask = Task { @MainActor in
						try? await Task.sleep(nanoseconds: 60_000_000_000)
						guard !Task.isCancelled, case .sendingPayload = viewModel.status else { return }
						showRetry = true
					}
				}
				if case .installing = status, !viewModel.isIDevice, progressTask == nil {
					guard let id = app.identifier, !id.isEmpty else {
						progressUnavailable = true
						_stop()
						return
					}
					progressTask = Task { await _pollProgress(for: id) }
				}
			case .completed, .broken: _stop()
			default: break
			}
		}
		.task {
			guard !started else { return }
			started = true
			await _install()
		}
		.onDisappear(perform: _stop)
	}

	private func _stopRequest() {
		stalledTask?.cancel()
		stalledTask = nil
		requestTask?.cancel()
		requestTask = nil
		checking = false
		showRetry = false
		confirmRetry = false
		_isWebviewPresenting = false
	}

	private func _stop() {
		_stopRequest()
		progressTask?.cancel()
		progressTask = nil
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.stop()
		#endif
	}

	@MainActor
	private func _install() async {
		guard isSharing || app.identifier != Bundle.main.bundleIdentifier || viewModel.isIDevice else {
			viewModel.status = .broken(installer.installationError(.localized("You cannot update ‘%@‘ with itself, please use an alternative tool to update it.", arguments: Bundle.main.name)))
			return
		}
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.start()
		#endif
		do {
			let handler = ArchiveHandler(app: app, viewModel: viewModel)
			try await handler.move()
			try Task.checkCancellation()
			let packageUrl = try await handler.archive()
			try Task.checkCancellation()
			if isSharing {
				let package = try await handler.moveToArchive(packageUrl, shouldOpen: !_useShareSheet)
				dismiss()
				if _useShareSheet, let package { UIActivityViewController.show(activityItems: [package]) }
			} else if viewModel.isIDevice {
				let proxy = InstallationProxy(viewModel: viewModel)
				try await proxy.install(at: packageUrl, suspend: app.identifier == Bundle.main.bundleIdentifier)
			} else {
				installer.packageUrl = packageUrl
				_requestInstallation(useFallback: false)
			}
		} catch {
			guard !Task.isCancelled else { return }
			viewModel.status = .broken(error)
			if viewModel.isIDevice { HeartbeatManager.shared.start(true) }
		}
	}

	@MainActor
	private func _requestInstallation(useFallback: Bool) {
		guard !checking else { return }
		_stopRequest()
		checking = true
		viewModel.status = .none
		#if !targetEnvironment(macCatalyst)
		BackgroundAudioManager.shared.start()
		#endif
		requestTask = Task { @MainActor in
			do {
				if useFallback && installer.getServerMethod() == 0 {
					guard try await installer.recoverToSemiLocal() else { throw URLError(.cannotConnectToHost) }
				} else {
					try await installer.prepare()
				}
				guard !Task.isCancelled else { return }
				checking = false
				if case .none = viewModel.status { viewModel.status = .ready }
				while !Task.isCancelled {
					guard case .ready = viewModel.status else { break }
					let local = installer.getServerMethod() == 0
					guard let url = URL(string: local ? installer.iTunesLink : installer.iTunesLinkExternal) else { throw URLError(.badURL) }
					let opened = await UIApplication.shared.open(url)
					guard !Task.isCancelled else { return }
					// An accepted request can still be waiting for user confirmation.
					if opened { break }
					guard case .ready = viewModel.status else { break }
					if !local {
						_isWebviewPresenting = true
						break
					}
					checking = true
					guard try await installer.recoverToSemiLocal() else { throw URLError(.cannotConnectToHost) }
					guard !Task.isCancelled else { return }
					checking = false
				}
				try await Task.sleep(nanoseconds: 20_000_000_000)
				showRetry = true
			} catch {
				guard !Task.isCancelled else { return }
				viewModel.status = .broken(error)
			}
		}
	}

	@MainActor
	private func _pollProgress(for id: String) async {
		var missingSamples = 0
		while !Task.isCancelled {
			let value = UIApplication.installProgress(for: id, makeSynchronous: false)
			if let value, value.isFinite, value > 0 {
				missingSamples = 0
				progressUnavailable = false
				viewModel.installProgress = min(value, 1)
				if value >= 1 {
					viewModel.status = .completed(.success(()))
					return
				}
			} else {
				// A disappearing progress object can also mean cancellation or failure.
				missingSamples += 1
				if missingSamples == 20 {
					viewModel.installProgress = 0
					progressUnavailable = true
				}
				if missingSamples >= 120 {
					_stop()
					return
				}
			}
			try? await Task.sleep(nanoseconds: 500_000_000)
		}
	}
}
