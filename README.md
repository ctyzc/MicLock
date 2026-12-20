# MicLock

Press **⌥M** anywhere on macOS to mute and unmute every microphone at once.
Hold **⌥R** for push-to-talk: the mic is live only while the keys are held.
Both shortcuts can be changed in Settings.

A white 🎙 in the menu bar means the mic is **on**. A red crossed-out mic means all inputs are **muted**.
A short chime confirms each switch: rising = on, falling = off.

## Settings

Open **Настройки…** (Settings) from the menu, press ⌘, while the menu is open, or open the app again from Finder.

- **Shortcuts:** click a shortcut, then press the new combo (Esc cancels). It needs ⌃, ⌥ or ⌘, or an F-key.
  MicLock refuses a combo that is already taken by macOS or another app. **Сбросить клавиши** restores ⌥M / ⌥R.
- **Sound:** Чайм, Высокий, Низкий, Аккорд, Капля, Щелчок (all synthesized), Системный (macOS Tink / Pop) or none.
  **▶︎ Послушать** plays the on and off sounds.

## How it works

Every input device is muted at the CoreAudio driver level: the mute flag is set and the volume is
dropped to 0 on every channel, so apps like Zoom or Discord receive silence.

- If an app raises the input volume again, MicLock pushes it back down within 0.5 s.
- A newly plugged-in mic is muted right away.
- On quit (including `kill`) the original volume of each device is restored.

The menu lists every input device and its state. Devices whose driver has no mute or volume control
(for example an iPhone mic over Continuity) can't be muted and are marked ⚠️.

No Accessibility or Input Monitoring permission needed.

## Install

Open Terminal and run:

```bash
curl -fsSL https://raw.githubusercontent.com/ctyzc/MicLock/main/install.sh | bash
```

The installer downloads the latest release into `~/Applications/MicLock.app`, starts it and turns on start at login.
No Xcode needed. Works on macOS 13+ (Apple Silicon and Intel).

You can also download `MicLock.zip` from [Releases](https://github.com/ctyzc/MicLock/releases/latest).
The app isn't notarized by Apple, so the first time macOS blocks it:
open System Settings → Privacy & Security and click **Open Anyway**.

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/ctyzc/MicLock/main/uninstall.sh | bash
```

This quits MicLock (microphones come back on), removes the app and its settings.

## Build from source

Needs Xcode Command Line Tools (`xcode-select --install`):

```bash
./build.sh   # → MicLock.app (universal) and MicLock.zip
```

## Notes

- The shortcuts are taken system-wide while the app runs: with the defaults, ⌥M and ⌥R no longer type µ and ®.
- This is a driver-level mute, not a hardware disconnect: no app can physically power off the mic.
  On Apple Silicon MacBooks the mic is cut in hardware only when the lid is closed.

---

## По-русски

**⌥M** в любом приложении включает и выключает все микрофоны сразу.
**Зажатый ⌥R** — рация: микрофон работает, только пока клавиши зажаты.
Белый микрофон в строке меню — микрофон работает, красный перечёркнутый — все входы заглушены.
Короткий сигнал: вверх — включён, вниз — выключен.

Каждое устройство ввода глушится на уровне драйвера CoreAudio: mute и громкость 0 на всех каналах.
Если программа поднимет громкость, через 0,5 с она снова станет нулевой. Новые микрофоны глушатся сразу.
При выходе исходная громкость возвращается.

Установка (Xcode не нужен, macOS 13+, Apple Silicon и Intel):

```bash
curl -fsSL https://raw.githubusercontent.com/ctyzc/MicLock/main/install.sh | bash
```

Удаление (заодно включит микрофоны обратно):

```bash
curl -fsSL https://raw.githubusercontent.com/ctyzc/MicLock/main/uninstall.sh | bash
```

Если скачать `MicLock.zip` из Releases через браузер, при первом запуске macOS его заблокирует:
Системные настройки → Конфиденциальность и безопасность → «Всё равно открыть».

Установщик сам включает автозапуск; выключить можно пунктом «Запускать при входе» в меню.

**Настройки** (пункт в меню, ⌘, при открытом меню или повторный запуск приложения из Finder):

- **Клавиши:** нажми на сочетание, потом новое (Esc — отмена). Нужен ⌃, ⌥ или ⌘, либо клавиша F1–F20.
  Занятое системой или другой программой сочетание не примется. «Сбросить клавиши» возвращает ⌥M / ⌥R.
- **Звук:** Чайм, Высокий, Низкий, Аккорд, Капля, Щелчок, Системный или без звука. «▶︎ Послушать» проигрывает оба сигнала.

Сочетания заняты во всей системе: со стандартными ⌥M и ⌥R символы µ и ® больше не набираются.
Микрофоны без регулятора у драйвера (например, микрофон iPhone через Continuity) заглушить нельзя — в меню они помечены ⚠️.
