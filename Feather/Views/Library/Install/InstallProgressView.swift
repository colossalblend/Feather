//
//  InstallProgressView.swift
//  Feather
//
//  Created by samara on 23.04.2025.
//

import SwiftUI
import IDeviceSwift

func installationText(_ english: String, _ russian: String) -> String {
	Bundle.main.preferredLocalizations.first?.hasPrefix("ru") == true ? russian : english
}

struct InstallProgressView: View {
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	let checking: Bool
	let sharing: Bool
	let progressUnavailable: Bool

	private var stage: (title: String, fraction: Double?) {
		if checking { return (installationText("Checking the server", "Проверка сервера"), nil) }
		switch viewModel.status {
		case .none:
			return (installationText("Preparing IPA", "Подготовка IPA"), viewModel.packageProgress)
		case .ready, .sendingManifest:
			return (installationText("Waiting for iOS", "Ожидание iOS"), nil)
		case .sendingPayload:
			return (installationText("Transferring IPA", "Передача IPA"), viewModel.uploadProgress)
		case .installing where progressUnavailable:
			return (installationText("Check the Home Screen", "Проверьте экран «Домой»"), nil)
		case .installing:
			return (installationText("Installing on device", "Установка на устройство"), viewModel.installProgress)
		case .completed(.success):
			return (installationText("Installed", "Установлено"), nil)
		case .completed(.failure), .broken:
			return (sharing ? installationText("Archive failed", "Ошибка архивации") : installationText("Installation failed", "Ошибка установки"), nil)
		}
	}

	var body: some View {
		let current = stage
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 12) {
				FRAppIconView(app: app, size: 44)
					.frame(width: 44, height: 44)
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 3) {
					Text(app.name ?? app.identifier ?? "IPA").font(.headline).lineLimit(2)
					Text(current.title).font(.subheadline).foregroundStyle(.secondary)
				}
				.accessibilityElement(children: .combine)
				Spacer(minLength: 0)
				Group {
					switch viewModel.status {
					case .completed(.success):
						Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
					case .broken, .completed(.failure):
						Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
					default:
						if progressUnavailable {
							Image(systemName: "info.circle").foregroundStyle(.secondary)
						} else if (current.fraction ?? 0) <= 0 { ProgressView() }
					}
				}
				.font(.title2).accessibilityHidden(true)
			}
			if let value = current.fraction, value.isFinite, value > 0 {
				HStack {
					ProgressView(value: min(value, 1))
						.accessibilityLabel(Text(current.title))
					Text(min(value, 1), format: .percent.precision(.fractionLength(0)))
						.font(.subheadline.monospacedDigit()).accessibilityHidden(true)
				}
			}
			if !checking {
				Group {
					switch viewModel.status {
					case .ready, .sendingManifest:
						Text(installationText("Tap Install when iOS asks. Keep this sheet open.", "Нажмите «Установить» в запросе iOS. Оставьте это окно открытым."))
					case .sendingPayload:
						Text(installationText("Keep this window open until the transfer finishes.", "Не закрывайте окно до завершения передачи."))
					case .installing where progressUnavailable:
						Text(installationText("iOS isn’t reporting progress. Make sure the app isn’t installing before trying again.", "iOS не сообщает о ходе установки. Перед повтором убедитесь, что приложение не устанавливается."))
					case .broken(let error), .completed(.failure(let error)):
						Text(error.localizedDescription).textSelection(.enabled)
					default: EmptyView()
					}
				}
				.font(.subheadline).foregroundStyle(.secondary)
			}
		}
	}
}
