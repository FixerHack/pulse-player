<div align="center">

<img src="assets/app_icon.png" width="112" alt="Pulse">

# Pulse

**Мінімалістичний музичний плеєр для Windows і Android**
**A minimalist music player for Windows and Android**

[![Release](https://img.shields.io/github/v/release/FixerHack/pulse-player?label=%D0%B7%D0%B0%D0%B2%D0%B0%D0%BD%D1%82%D0%B0%D0%B6%D0%B8%D1%82%D0%B8%20%2F%20download&color=8b7cff)](https://github.com/FixerHack/pulse-player/releases/latest)
![Windows](https://img.shields.io/badge/Windows-10%2F11-0078D4?logo=windows)
![Android](https://img.shields.io/badge/Android-7%2B-3DDC84?logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B?logo=flutter)
![License](https://img.shields.io/badge/license-GPL--3.0-blue)

[🇺🇦 Українська](#-українська) · [🇬🇧 English](#-english) · [⬇️ Завантажити / Download](https://github.com/FixerHack/pulse-player/releases/latest)

</div>

---

## 🇺🇦 Українська

Pulse — це плеєр для вашої **власної** музичної колекції: без підписок, без реклами, без хмари.
Додайте файли або вставте посилання — Pulse збереже трек у себе, підтягне обкладинку й текст,
проаналізує ритм і тональність, а потім синхронізує все між комп'ютером і телефоном по Wi-Fi.

### ⬇️ Встановлення

Усі збірки — на сторінці **[Releases](https://github.com/FixerHack/pulse-player/releases/latest)**:

| Платформа | Файл | Примітка |
|---|---|---|
| 🪟 Windows 10/11 (x64) | `Pulse-Setup-x.y.z.exe` | Інсталятор, права адміністратора не потрібні |
| 🤖 Android (більшість телефонів) | `Pulse-x.y.z-android-arm64.apk` | arm64-v8a |
| 🤖 Android (старі/бюджетні) | `Pulse-x.y.z-android-armv7.apk` | armeabi-v7a |

> На Android дозвольте встановлення «з цього джерела». У Google Play застосунку немає й не буде
> (через функцію завантаження за посиланням).

### ✨ Можливості

**🎵 Бібліотека**
- Перетягніть файли чи папки у вікно — **MP3, FLAC, WAV, OGG, Opus, M4A/AAC, ALAC, AIFF, WMA** та інші.
- Кожен трек **копіюється в папку Pulse**: видалили оригінал — у плеєрі він лишається. Дублікати відсікаються за хешем вмісту.
- Треки, альбоми, виконавці, улюблені, редагування тегів і обкладинок (і для кількох треків одразу), перейменування альбомів і виконавців.
- Пошук дублікатів (та сама пісня в іншому форматі) з об'єднанням статистики й плейлистів.

**▶️ Відтворення**
- Без пауз між треками (gapless), черга з перетягуванням, «грати наступним», перемішування, повтор усіх / одного.
- **10-смуговий еквалайзер** з пресетами, **вирівнювання гучності**, швидкість зі збереженням тону, **повтор фрагмента A–B**, **таймер сну**.
- Повноекранний режим з розмитою обкладинкою, **хвильова смуга прогресу** і **візуалізатор**.
- Акцентний колір інтерфейсу й фон підлаштовуються під обкладинку треку.

**📋 Плейлисти**
- Звичайні плейлисти (імпорт/експорт **M3U**) і **розумні** — за правилами: «найчастіше», «нові за 30 днів», «давно не слухали», за жанром, роком, BPM…

**🌐 Онлайн**
- **Пошук в інтернеті за назвою** прямо в плеєрі — YouTube Music, YouTube і SoundCloud — і завантаження одним кліком.
- **Spotify**: вставте посилання на трек, альбом або плейлист — Pulse знайде ті самі пісні на YouTube Music і завантажить їх.
- **Профіль виконавця**: фото, біографія, популярне, альбоми, схожі виконавці.
- **Відео в плеєрі** за бажанням: вимкнене, доки його не ввімкнути. Офіційний кліп вмикається сам, а з решти можна вибрати за уривками; ролики зі статичною картинкою відсіюються.
- **Студійний трек, а не звук кліпу**: за посиланням на відео завантажується сама пісня, без вступів і шуму зі сцени. Для вже скачаного є кнопка «Знайти й замінити» на сторінці «Завантаження».
- **Саме та версія, яку ви вибрали**: ремікс, концерт чи кавер не підміняється оригіналом, а оригінал — реміксом. Назви впізнаються й тоді, коли реліз підписано іншою абеткою («ДУЛО» = «DULO»).
- **Завантаження за посиланням** (yt-dlp): YouTube, YouTube Music, SoundCloud, Bandcamp та сотні інших сайтів, **цілі плейлисти** — треки, які вже є, просто додаються, а повторна вставка посилання докачує нове й відновлює порядок; автоповтори при збоях, пошук заміни для недоступних відео.
- **Офіційні обкладинки до 1200×1200** з YouTube Music (кадр із відео — лише коли офіційної немає), **синхронізовані тексти пісень** (LRCLIB), пошук обкладинок (iTunes).

**🎉 Party Mode**
- **Сети** — сценарій вечірки з блоків: треки з точками старту й кінця, паузи, ефекти, переходи й оголошення; Pulse виконує його сам, а ви керуєте з live-екрана.
- **Soundboard** із вбудованими ефектами (airhorn, сирена, скретч…) і власними звуками.
- **Спільна черга**: гості сканують QR-код і замовляють треки з телефона в тій самій мережі Wi-Fi — з лімітом на гостя, забороною повторів і, за бажанням, схваленням.
- **Великий екран** для телевізора чи проєктора: обкладинка, текст пісні, QR-код і що гратиме далі.

**🔬 Аналіз треків** (ffmpeg)
- Хвильова форма, **BPM**, **тональність** (у нотації Camelot — зручно для DJ), гучність для вирівнювання.

**🔄 Синхронізація й архів**
- **ПК ↔ телефон по Wi-Fi**: пристрої знаходять один одного в мережі, вводите 6-значний код — і обидва мають спільну бібліотеку (треки, обкладинки, плейлисти, «улюблені», статистику). Нічого не видаляється, новіша зміна перемагає.
- **Архів `.pulse`** — один файл з усією музикою, плейлистами, статистикою й налаштуваннями. Імпортується на будь-якому пристрої з Pulse.

**📊 Статистика** — скільки й що ви слухаєте: топ треків, виконавців, альбомів, активність за днями й годинами.

**🪟 Windows** — медіа-клавіші й панель відтворення Windows, глобальні гарячі клавіші (`Ctrl+Alt+…`), трей, міні-плеєр поверх вікон, командна палітра `Ctrl+K`, Discord «Слухає…».

**🤖 Android** — фонове відтворення, керування зі шторки й екрана блокування, «Поділитися → Pulse» з YouTube/SoundCloud, імпорт усієї музики з телефону.

**📝 Журнал** — усі дії завантажувача, аналізу й синхронізації з кнопкою «Копіювати», якщо щось пішло не так.

### ⌨️ Гарячі клавіші (Windows)

| Клавіші | Дія |
|---|---|
| `Пробіл` | Відтворення / пауза |
| `Ctrl+K` | Командна палітра (дії й пошук) |
| `Ctrl+→` / `Ctrl+←` | Наступний / попередній трек |
| `Ctrl+↑` / `Ctrl+↓` | Гучність |
| `Ctrl+F` · `Ctrl+L` · `Ctrl+Q` · `Ctrl+M` | Пошук · текст · черга · міні-плеєр |
| `Ctrl+V` | Вставити посилання для завантаження |
| `Ctrl+Alt+Пробіл`, `Ctrl+Alt+→/←` | Глобально, навіть коли Pulse згорнутий |

### 🛠️ Збірка з вихідного коду

Потрібен [Flutter](https://flutter.dev) 3.47+.

```bash
flutter pub get
dart run build_runner build      # генерація коду бази даних (drift)

# Windows (потрібен Visual Studio з «Desktop development with C++»)
flutter build windows --release
iscc installer\pulse.iss          # інсталятор (Inno Setup 6)

# Android (потрібні JDK 17 і Android SDK з NDK 28)
flutter build apk --release --split-per-abi
```

Тести: `flutter test --exclude-tags online`; мережеві, що справді качають з інтернету, — `flutter test --tags online`.

### ⚖️ Відповідальність

Pulse — інструмент для вашої власної колекції. Завантажуйте лише те, на що маєте право
(власні записи, вільні ліцензії, контент, дозволений правовласником).

---

## 🇬🇧 English

Pulse is a player for **your own** music collection: no subscriptions, no ads, no cloud.
Drop in files or paste a link — Pulse keeps its own copy of the track, fetches the cover and lyrics,
analyzes tempo and key, and then syncs everything between your PC and your phone over Wi-Fi.

### ⬇️ Install

All builds are on the **[Releases](https://github.com/FixerHack/pulse-player/releases/latest)** page:

| Platform | File | Note |
|---|---|---|
| 🪟 Windows 10/11 (x64) | `Pulse-Setup-x.y.z.exe` | Installer, no admin rights needed |
| 🤖 Android (most phones) | `Pulse-x.y.z-android-arm64.apk` | arm64-v8a |
| 🤖 Android (older/budget) | `Pulse-x.y.z-android-armv7.apk` | armeabi-v7a |

> On Android, allow installing "from this source". The app is not (and won't be) on Google Play
> because of the download-by-link feature.
>
> The interface is currently in Ukrainian only.

### ✨ Features

**🎵 Library**
- Drag files or folders into the window — **MP3, FLAC, WAV, OGG, Opus, M4A/AAC, ALAC, AIFF, WMA** and more.
- Every track is **copied into Pulse's own folder**: delete the original and it stays in the player. Duplicates are detected by content hash.
- Tracks, albums, artists, favorites, tag & cover editing (also in bulk), renaming albums and artists.
- Duplicate finder (same song in another format) that merges stats and playlists.

**▶️ Playback**
- Gapless playback, drag-and-drop queue, "play next", shuffle, repeat all / one.
- **10-band equalizer** with presets, **volume normalization**, speed with pitch preservation, **A–B loop**, **sleep timer**.
- Full-screen view with a blurred cover, **waveform seek bar** and a **visualizer**.
- The accent color and background adapt to the current cover.

**📋 Playlists**
- Regular playlists (**M3U** import/export) and **smart** ones built from rules: most played, added in the last 30 days, not played for a while, by genre, year, BPM…

**🌐 Online**
- **Search the web by name** right in the player — YouTube Music, YouTube and SoundCloud — and download in one click.
- **Spotify**: paste a track, album or playlist link and Pulse finds the same songs on YouTube Music and downloads them.
- **Artist profiles**: photo, bio, popular tracks, albums, similar artists.
- **Music videos** in the player, off until you turn them on. The official clip starts by itself; otherwise pick one from short previews. Still-image uploads are filtered out.
- **Studio audio, not the clip's soundtrack**: a video link downloads the song itself, without intros or stage noise. For tracks you already have, the Downloads page has a "find and replace" button.
- **The exact version you picked**: a remix, live take or cover is never swapped for the original, or the other way round. Titles match even when the release is spelled in another alphabet ("ДУЛО" = "DULO").
- **Download by link** (yt-dlp): YouTube, YouTube Music, SoundCloud, Bandcamp and hundreds of other sites, **whole playlists** — tracks you already have are simply added, and pasting the link again fetches what is new and restores the original order; automatic retries, and replacements for unavailable videos.
- **Official covers up to 1200×1200** from YouTube Music (a video frame only when there is no official one), **synced lyrics** (LRCLIB), cover search (iTunes).

**🎉 Party Mode**
- **Sets** — a scripted party built from blocks: tracks with cue-in/cue-out points, pauses, effects, transitions and announcements. Pulse plays it by itself while you control it from the live screen.
- **Soundboard** with built-in effects (airhorn, siren, scratch…) and your own sounds.
- **Guest queue**: guests scan a QR code and request tracks from their phones on the same Wi-Fi, with a per-guest limit, no repeats and optional host approval.
- **Big screen** for a TV or projector: cover, lyrics, QR code and what is up next.

**🔬 Track analysis** (ffmpeg)
- Waveform, **BPM**, **musical key** (Camelot notation — handy for DJs), loudness for normalization.

**🔄 Sync & archive**
- **PC ↔ phone over Wi-Fi**: devices discover each other on the network, enter a 6-digit code, and both end up with the same library (tracks, covers, playlists, favorites, stats). Nothing is deleted; the newest edit wins.
- **`.pulse` archive** — a single file with all your music, playlists, stats and settings. Import it on any device running Pulse.

**📊 Stats** — what and how much you listen to: top tracks, artists, albums, activity by day and hour.

**🪟 Windows** — media keys and the Windows media overlay, global hotkeys (`Ctrl+Alt+…`), tray, always-on-top mini player, `Ctrl+K` command palette, Discord "Listening to…".

**🤖 Android** — background playback, notification and lock-screen controls, "Share → Pulse" from YouTube/SoundCloud, import all music already on the phone.

**📝 Log** — every downloader, analysis and sync action, with a "Copy" button for when something goes wrong.

### ⌨️ Hotkeys (Windows)

| Keys | Action |
|---|---|
| `Space` | Play / pause |
| `Ctrl+K` | Command palette (actions & search) |
| `Ctrl+→` / `Ctrl+←` | Next / previous track |
| `Ctrl+↑` / `Ctrl+↓` | Volume |
| `Ctrl+F` · `Ctrl+L` · `Ctrl+Q` · `Ctrl+M` | Search · lyrics · queue · mini player |
| `Ctrl+V` | Paste a link to download |
| `Ctrl+Alt+Space`, `Ctrl+Alt+→/←` | Global, even when Pulse is minimized |

### 🛠️ Building from source

Requires [Flutter](https://flutter.dev) 3.47+.

```bash
flutter pub get
dart run build_runner build      # generates the database code (drift)

# Windows (needs Visual Studio with "Desktop development with C++")
flutter build windows --release
iscc installer\pulse.iss          # installer (Inno Setup 6)

# Android (needs JDK 17 and the Android SDK with NDK 28)
flutter build apk --release --split-per-abi
```

Tests: `flutter test --exclude-tags online`; the ones that really download from the internet: `flutter test --tags online`.

### ⚖️ Disclaimer

Pulse is a tool for your own collection. Only download what you have the right to
(your own recordings, freely licensed works, content the rights holder allows).

---

<div align="center">

**Стек / Stack:** Flutter · media_kit (libmpv) · drift (SQLite) · yt-dlp · ffmpeg · youtubedl-android · audio_service

Ліцензія / License: [GPL-3.0](LICENSE)

</div>
