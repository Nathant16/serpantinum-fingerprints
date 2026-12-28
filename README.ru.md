# Отпечатки пальцев

[English](README.md)

Плагин для [Serpantinum](https://github.com/ilyamiro/serpantinum), который
добавляет вкладку **Fingerprints** в настройки (**Settings → Plugins →
Fingerprints**), как это сделано в Selion-dots.

![Вкладка отпечатков пальцев](preview.png)

## Что умеет

- Проверяет, установлен ли `fprintd`. Если его нет, вкладка показывает метку
  **fprintd не установлен** и карточку установки. Кнопка **Установить fprintd**
  открывает штатное окно polkit/пароля Serpantinum; после ввода пароля
  открывается терминал с выводом установки пакета. Плагин сам определяет
  `pacman`, `apt-get`, `dnf`, `zypper`, `xbps-install`, `apk` и `emerge` (в
  NixOS сообщает, что пакет нужно установить вручную).
- Показывает, найден ли сканер отпечатков, его название, тип сканирования
  (касание или проведение) и число шагов записи, которое сообщает сам сканер.
  Без сканера показывает **Сканер не обнаружен**.
- Включает и выключает вход по отпечатку для экрана блокировки
  (`lockscreen.fingerprintEnabled` в настройках оболочки). Переключатель
  синхронизирован с **Settings → Display → Lock screen**.
- Показывает список сохранённых пальцев и позволяет удалять их.
- Записывает новый палец через то же анимированное окно, что и в Selion-dots:
  выбор пальца, запуск сканирования, радиальная заливка отпечатка по шагам и
  подсказки, когда нужно поднять, отцентрировать палец или прижать его снова.
- Аккуратно отменяет незавершённую запись (включая процесс `fprintd-enroll`)
  при закрытии окна или вкладки и показывает понятное сообщение, если
  аутентификация polkit отменена или отклонена.
- Установкой управляет `Main.qml` плагина, поэтому она продолжается, даже если
  окно настроек закрыто. Когда установка действительно начинается, вкладка
  закрывает Settings, чтобы терминал был полностью виден.

Плагин не изменяет файлы Serpantinum. Если его выключить, вкладка исчезает и
настройки возвращаются к штатному виду. Единственное системное изменение —
установка `fprintd`, и она происходит только после нажатия **Установить
fprintd**.

## Требования

- Serpantinum со сборкой, поддерживающей вкладки плагинов в настройках
  (`settingsTabs` / `SettingsTab`). Это текущий `master` и более новые сборки;
  релиз 2.8.0 до 28 декабря 2026 пропускает вкладку и сообщает о
  неподдерживаемом вкладе.
- `python3`
- `busctl` из systemd (необязательно; используется для имени сканера, типа
  сканирования и числа шагов)
- Сканер отпечатков, поддерживаемый `fprintd`
- `fprintd` (`fprintd-list`, `fprintd-enroll`, `fprintd-delete`). Если его ещё
  нет, нажмите **Установить fprintd** на вкладке; для запуска пакетного
  менеджера с правами администратора используются `pkexec` и polkit-агент
  Serpantinum.

В Arch Linux: `sudo pacman -S fprintd python`. На машине без сканера вкладка
всё равно открывается и показывает **Сканер не обнаружен**. В NixOS установите
`fprintd` декларативно.

## Особенности штатного Serpantinum

- `fprintd` использует стандартную политику polkit: проверка разрешена активной
  сессии, а запись и удаление отпечатков требуют аутентификации. Поэтому в
  штатном Serpantinum при нажатии **Начать сканирование** или удаления пальца
  сначала появляется штатное окно polkit с паролем. Плагин не устанавливает
  дополнительные правила polkit и не изменяет файлы PAM.
- Интеграция с экраном блокировки принадлежит самому Serpantinum
  (`/etc/pam.d/serpantinum` и настройки экрана блокировки). Вкладка управляет
  только переключателем и сохранёнными пальцами.

## Установка

Из маркетплейса (после одобрения):

```sh
serpantinum plugin install nathant.fingerprints
```

Напрямую из репозитория (непроверенный плагин):

```sh
serpantinum plugin install Nathant16/serpantinum-fingerprints
```

Для локальной разработки:

```sh
git clone https://github.com/Nathant16/serpantinum-fingerprints.git
cd serpantinum-fingerprints
serpantinum plugin validate .
serpantinum plugin link .
```

После установки откройте **Settings → Plugins → Fingerprints** или выполните:

```sh
serpantinum settings open plugins nathant.fingerprints/fingerprints
```

## Разрешения

- `exec` — запуск встроенного помощника `fingerprint_manager.py`, который
  вызывает `fprintd-list`, `fprintd-enroll`, `fprintd-delete`, `busctl` и (при
  установке) `pkexec` с root-скриптом и определённым пакетным менеджером.
- `shell-settings` — чтение и запись `lockscreen.fingerprintEnabled` при
  переключении главного тумблера.

Плагин не делает сетевых запросов. Установка создаёт временные лог и файлы-
маркеры в runtime-папке плагина, чтобы терминал мог следить за установкой.

## Как устроено

- `FingerprintTab.qml` — страница `SettingsTab`, адаптация `FingerprintTab.qml`
  из Selion-dots под API плагинов (`SettingsTab`, `qs.reusables`); для статуса
  используется штатный `SettingsRow.titleBadge` Serpantinum.
- `Main.qml` — точка входа плагина (`PluginMain`). Управляет установкой и
  передаёт вкладке `installStage` / `installErrorCode`, поэтому закрытие
  вкладки не отменяет установку.
- `FingerprintEnrollPopup.qml` — модальное окно записи (радиальная заливка
  отпечатка, прогресс по шагам, выбор пальца), адаптированное так же.
- `fingerprint_manager.py` — помощник из Selion-dots, расширенный командами
  `status` / `install` и JSON-прогрессом `fprintd-enroll`. Берёт реальное число
  шагов у сканера, подавляет калибровочное сканирование Synaptics и завершает
  `fprintd-enroll` при отмене.
- `install_fprintd_root.sh` запускается через `pkexec`: пишет лог установки
  пакета и файлы-маркеры, по которым плагин понимает, когда открыть терминал и
  когда установка завершена.
- `install_fprintd_watch.sh` работает в терминале и следит за логом до
  окончания установки.
- `CollapsibleSection.qml` — небольшая анимация раскрытия карточки сохранённых
  отпечатков.

## Лицензия

- Код плагина: Copyright (C) 2026 Nathant.
- Адаптировано из [Selion-dots](https://github.com/Nathant16/Selion-dots)
  (`FingerprintTab.qml`, `FingerprintEnrollPopup.qml`,
  `fingerprint_manager.py`, `CollapsibleSection.qml`) и переиспользуемых
  компонентов Serpantinum; Serpantinum — Copyright (C) 2026 Illia Miroshnichenko.

Лицензия: **GNU Affero General Public License version 3 or later**
(`AGPL-3.0-or-later`). См. [LICENSE](LICENSE).
