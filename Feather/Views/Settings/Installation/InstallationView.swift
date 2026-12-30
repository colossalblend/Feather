//
//  InstallationView.swift
//  Feather
//
//  Created by samara on 3.06.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct InstallationView: View {
	@AppStorage("Feather.installationMethod") private var _installationMethod: Int = 0
	@State private var _showMethodChangedAlert = false

	// MARK: Body
	var body: some View {
		NBList(.localized("Installation")) {
			Section {
				Picker(selection: $_installationMethod) {
					Text(installationText("Server (recommended)", "Сервер (рекомендуется)")).tag(0)
					Text(installationText("iDevice (advanced)", "iDevice (для опытных)")).tag(1)
				} label: {
					Text(.localized("Installation Type"))
				}
				.pickerStyle(.inline)
			} footer: {
				if _installationMethod == 0 {
					Text(installationText("A local server sends the IPA to iOS. Confirm the system prompt and keep the installation window open until the transfer finishes.", "Локальный сервер передаёт IPA в iOS. Подтвердите установку в системном окне и дождитесь окончания передачи, не закрывая окно установки."))
				} else {
					Text(installationText("Requires a VPN and a pairing file. iDevice installs directly and reports progress without an installation server.", "Нужны VPN и файл сопряжения. iDevice устанавливает приложение напрямую и сообщает о ходе установки без сервера."))
				}
			}
			
			if _installationMethod == 0 {
				ServerView()
			} else if _installationMethod == 1 {
				TunnelView()
			}
		}
		.onChange(of: _installationMethod) { newValue in
			guard newValue == 1 else { return }
			_showMethodChangedAlert = true
		}
		.alert(.localized("Advanced Installation Method"), isPresented: $_showMethodChangedAlert) {
			Button(.localized("Switch Back"), role: .cancel) {
				_installationMethod = 0
			}
			Button(installationText("Use iDevice", "Использовать iDevice")) {}
		} message: {
			Text(.localized("idevice warning"))
		}
	}
}

