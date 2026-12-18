# Заметки

Локальный-first трекер заметок для Android, Linux и Windows на Flutter.

## Что умеет приложение

- Заметки в формате простого текста (`*.txt`). Идентичность заметки — уникальное
  имя файла; двух заметок с одинаковым именем быть не может.
- Простой редактор: ручное сохранение, undo/redo, поиск по заметке и по всем
  заметкам, восстановление несохранённого буфера после падения, большие txt.
- Вложения: файлы хранятся как `Вложения/<uuid>.<ext>`, исходные имена и
  принадлежность к заметкам — в `config.json`. Лимитов на размер нет. Экспорт
  предлагает исходное имя, подсказывает хранимое имя и обрабатывает дубли.
- Единственный источник данных — зашифрованный архив `Заметки.7z` (7z, AES-256,
  `-mhe=on`). Пароль архива задаёт пользователь; он же открывает архив в любом
  7z-клиенте. Перед каждым сохранением архив проверяется: целостность,
  зашифрованные заголовки, `7zAES` для всех непустых записей.
- Синхронизация через приватный Git-репозиторий: ручные «Зафиксировать
  состояние» и «Стянуть состояние», проверка при открытии, экран конфликта с
  тремя действиями, `--force-with-lease`, компакт истории (trim) без
  backup-веток.
- Локальный бэкап: сохранение проверенного `Заметки.7z` в выбранное место.
- Секреты (пароль архива и PAT) хранятся в системном хранилище ОС: Android
  Keystore, Windows DPAPI, Linux Secret Service. PIN — замок приложения.
  При недоступности keyring приложение показывает предупреждение с нужными
  пакетами и переходит в режим ввода пароля и PAT на сессию.
- «Стереть все данные с устройства»: удаляет заметки, вложения, черновики,
  настройки, PIN, пароль архива и PAT из системного хранилища; Git не трогает.

## Архив `Заметки.7z`

```
README.md
config.json
<имя заметки>.txt
Вложения/<uuid>.<расширение>
```

Подробности формата и проверок — в [docs/archive-format.md](docs/archive-format.md).

## Разработка

Требования: Flutter 3.50.3, Git, 7-Zip (`7z`/`7zz`).

Linux-сборка:
```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev \
  liblzma-dev libsecret-1-dev libjsoncpp-dev \
  libsecret-1-0 gnome-keyring zenity
```
Для работы приложения на Linux нужен запущенный keyring (`gnome-keyring`).

Установка Linux-приложения в меню запуска пользователя (ярлык и иконка):

```bash
flutter build linux --release
./linux/scripts/install_linux.sh
```

Скрипт копирует бандл в `~/.local/opt/notes`, иконку — в
`~/.local/share/icons/hicolor`, и создаёт ярлык
`~/.local/share/applications/com.smelnikowww.notes.desktop`.

```bash
flutter pub get
flutter analyze
flutter test
```

Тесты покрывают ядро 7z (включая реальный `7z`), модель заметок и вложений,
Git-сценарии на локальном bare-репозитории, секреты/PIN, редактор и черновики,
а также UI-сценарии.

CI отключён: анализ, тесты и сборки выполняются локально. Для проверки:

```bash
flutter analyze
flutter test
flutter build linux --release
flutter build apk --release  # требуется Android SDK/NDK из раздела Android
```


## Releases

Готовые сборки лежат в `releases/<версия>/`:

- `releases/1.0.1/notes-1.0.1-android.apk` — Android APK
  (`arm64-v8a`, `x86_64`; подписан debug-ключом, для тестовой приёмки);
- `releases/1.0.1/notes-1.0.1-linux-amd64.deb` — Debian/Ubuntu пакет:
  ```bash
  sudo apt install ./notes-1.0.1-linux-amd64.deb
  ```
  После установки приложение доступно как `notes` и в меню запуска
  «Заметки»;
- `SHA256SUMS.txt` — контрольные суммы.

Сборка Linux-пакета:

```bash
flutter build linux --release
./linux/scripts/package_deb.sh
```

## Android: JGit и JNI 7-Zip

На Android системные `git` и `7z` недоступны, поэтому используются:

- **JGit** через `MethodChannel` (`notes/git`), включая `RefLeaseSpec` для
  `--force-with-lease`, reset на remote и trim истории;
- **7-Zip SDK**, собранный как JNI-библиотека `lib7zzjni.so` (`notes/7z`).
  Пароль передаётся в нативный код напрямую и очищается после вызова; вывод
  7z перехватывается в память. Обязательные проверки (целостность,
  зашифрованные заголовки, `7zAES`) сохранены.

Требования для сборки Android: JDK 17+, Android SDK 36, NDK 28.2.13676358.
Скрипт `android/scripts/build_7z_android.sh` автоматически запускается Gradle
перед сборкой и собирает `arm64-v8a` и `x86_64`. Исходники 7-Zip лежат в
`android/app/src/main/cpp/7zip` (лицензия в `DOC/License.txt`).

```bash
flutter build apk --debug
# instrumented-тесты на эмуляторе/устройстве:
cd android && ./gradlew app:connectedDebugAndroidTest
```

## Хранение данных на устройстве (вариант A)

Расшифрованные заметки, `config.json`, `README.md`, вложения и черновики
лежат в приватном каталоге приложения (`appData/state`, `appData/drafts`).
На Linux каталог ограничивается правами `0700`; на Android используется
песочница приложения и `allowBackup=false`; на Windows — `%LOCALAPPDATA%`.
Отдельного шифрования локального кэша нет: защита обеспечивается ОС
устройства. В `appData/repo` лежит только зашифрованный `Заметки.7z`;
`appData/tmp` очищается при старте и после операций.

## Приватный репозиторий для личных заметок

Личные данные и отладка хранятся только в приватном репозитории
`git@github.com:smelnikowww/notes-personal.git`. В публичный репозиторий не
должны попадать личные заметки, архивы `.7z`, ключи, токены и локальные
каталоги инструментов (`.gsd/`, `.bg-shell/`).
