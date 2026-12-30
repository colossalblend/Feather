# Feather AppBank 2.10.0 · Installer 1.1.0

## Установка и обновление

В библиотеке открой установку подписанного приложения. Окно показывает упаковку, ожидание iOS, передачу и установку. Для частичных запросов учитываются только уникальные диапазоны. Если iOS перестала сообщать прогресс, проверь экран «Домой». Повторяй запрос только при отсутствии начавшейся установки. Окно можно развернуть.

**Настройки → Проверить обновления** запрашивает `https://cert.appbank.pw/feather_update.php?mode=local`. Там же можно отключить проверку при запуске. Установка начинается только по нажатию. Публикуй каждый следующий выпуск с новым, большим номером версии: смена Git-хеша сама по себе больше не вызывает обновление.

1. Выбери действующий сертификат и не удаляй установленный Feather. Сохрани отдельную копию сертификата: автоматическая резервная копия содержит только настройки и источники.
2. При первой установке через сервер подтверди установку Feather Installer и вернись в Feather. Приложение проверяет размер и SHA-256 исходных файлов, сверяет `Info.plist` и подписывает их на устройстве. Сертификат и пароль в Installer не передаются.
3. Installer принимает подписанный IPA локально. Подтверди системный запрос и открой обновлённый Feather. Получение файла установщиком ещё не означает, что iOS установила приложение.
4. При обрыве предусмотрена одна автоматическая повторная передача для временных сетевых ошибок. Если файл сохранён, повтори установку из Installer. При отсутствии Installer и его описания в ответе сервера можно экспортировать подписанный IPA. Режим iDevice использует существующее сопряжение.

Владельцам 2.9.2 сборки `1e857e5` при первом переходе потребуется передать подписанный IPA в другой установщик либо использовать сопряжение. Логика новой версии появится после её установки.

### Сборка и выпуск

Запусти **Build fork** на ветке `appbank-2.10.0`, оставив `installer_only=false`. Полная сборка создаёт `Feather-ipa`, `FeatherInstaller-ipa` и `Feather-OTA`. Последний артефакт содержит `feather_release.json`, рассчитанный по двум исходным IPA из того же запуска. CI не публикует обновление. Для повторной проверки помести обе IPA в один каталог и выполни `python3 Tests/release_pair.py packages "$(git rev-parse --short HEAD)"` на коммите сборки с каталогом `packages`.

До публикации проверь на тестовом iPhone и iPad: обновление поверх старой версии с тем же идентификатором и командой подписи, холодный запуск и сохранность источников, Wi-Fi и мобильную сеть, отмену системного запроса, повтор после обрыва и отсутствие повторного предложения текущего выпуска. Проверь отключение автоматического поиска и ручную проверку.

Для рабочего канала сохрани предыдущую пару с манифестом, подготовь **оригинальные** `Feather.ipa`, `FeatherInstaller.ipa` и `feather_release.json` вместе, переключи комплект атомарно и сверяй доступные по HTTPS байты с хешами ответа `mode=local`. Индивидуально подписанные файлы в общий канал не помещай. При проблемах верни весь предыдущий комплект и выпусти исправление с большим номером. Откат канала не откатит уже установленные приложения.

## Earlier AppBank changes (2.9.2)

Preserves the AppBank catalog, certificate import names, Russian translation and AppBank updater.

- Keeps the selected installation method. A failed fully-local installation can recover using semi-local for this installation only. UserDefaults are not changed.
- Checks the local server and external manifest before handing off to iOS.
- Uses loopback on cellular networks, including IPv6-only mobile networks, instead of a cellular interface IP.
- Handles server startup errors, missing SSL files and wildcard SSL hostnames.
- Encodes nested installation URLs correctly for names containing special characters.
- Opens itms-services directly with Safari fallback; provides Retry and explicit waiting/error status.
- Polls installation progress every 500 ms in 2.10.0 and stops after repeated missing readings.

## Repository download routing

At launch, a background HTTPS HEAD request to `https://github.com/` checks availability with a 3-second timeout and no HTTP cache. A successful GitHub response selects `downloadURL-git` / `DownloadURL-git`; otherwise the regular `downloadURL` / `DownloadURL` is used. The result is shared for this application launch. Missing or invalid optional GitHub URLs preserve legacy behaviour. Both application-level and version-level links are supported. Older versions never inherit the latest version's GitHub link. Cancellation while the check is pending cannot start a download afterwards. Source metadata keeps the canonical repository URL, regardless of which mirror was used.

Model regression cases are in `AltSourceKit/Tests/AltSourceKitTests/DownloadURLTests.swift` and can be run on macOS using `swift test --package-path AltSourceKit`. No IPA build is needed for these tests.

## Attribution

Server self-check, manifest validation and direct handoff are adapted from [RyukSign](https://github.com/faroukbmiled/RyukSign), commit 844466cee6f212291913ba5216f8f19a9c016dea, created by Ryuk, GPL-3.0. Feather is created by claration. Existing copyright notices and licenses are preserved.

Semi-local uses the same public manifest services as RyukSign. IPAs remain on-device; nothing is deployed to AppBank hosting.

## Validation

GitHub Actions runs the Swift regression suites, repository download tests and package checks, and compiles both iOS applications on macOS. Device tests on Wi-Fi and mobile data are still required: compilation does not verify installd, carrier DNS, VPN behaviour or certificate validity.

## 2.9.2 self updates

Uses a shared HTTPS release endpoint (`feather_update.php?mode=local`) and a SHA-256-verified source IPA. The update is signed on-device with the currently selected certificate; it does not upload certificates or IPAs. Uses a dedicated signing path without user tweak/name/version/PPQ modifications and preserves the installed bundle identifier. Prepared files are reused only for the same release hash and certificate fingerprint. OCSP, profile expiry and signing results are checked before installation. The local installation server is retained outside the sheet; pairing-based installations use the existing installation proxy. The selected local/full-local setting is preserved. A 20-second fallback applies only before iOS has requested the manifest; no accepted installation is restarted.

Certificate selection is stored by UUID with migration from the legacy sorted-list index. Deleted selections do not silently select another certificate. Settings and source URLs can be exported/restored from Settings; each update also saves the most recent backup to Documents/AppBank-Backup.plist. Backups exclude certificate keys and app files. Restore merges sources and validates the entire input before mutation. Referenced tweak/entitlements files are not restored.

Legacy 2.9.0/2.9.1 clients need one last server-signed bootstrap update. Subsequent updates from 2.9.2 use local signing. Actual self-installation still requires an iPhone test; compilation does not verify iOS lifecycle or certificate trust.
