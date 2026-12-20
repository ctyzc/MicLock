# MicLock

Press **⌥M** anywhere on macOS to mute and unmute every microphone at once.
Hold **⌥R** for push-to-talk: the mic is live only while the keys are held.

A white 🎙 in the menu bar means the mic is **on**. A red crossed-out mic means all inputs are **muted**.
A short two-note chime confirms each switch: rising = on, falling = off.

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

Needs Xcode Command Line Tools (`xcode-select --install`):

```bash
./build.sh
cp -R MicLock.app ~/Applications/
open ~/Applications/MicLock.app
```

To start at login, tick **Запускать при входе** (start at login) in the menu, or run:

```bash
~/Applications/MicLock.app/Contents/MacOS/MicLock --login-on
```

## Notes

- ⌥M and ⌥R are taken system-wide while the app runs, so they no longer type µ and ®.
  To use other shortcuts, change `kVK_ANSI_M` / `kVK_ANSI_R` / `optionKey` in `main.swift` and rebuild.
- This is a driver-level mute, not a hardware disconnect: no app can physically power off the mic.
  On Apple Silicon MacBooks the mic is cut in hardware only when the lid is closed.

---

## По-русски

**⌥M** в любом приложении включает и выключает все микрофоны сразу.
**Зажатый ⌥R** — рация: микрофон работает, только пока клавиши зажаты.
Белый микрофон в строке меню — микрофон работает, красный перечёркнутый — все входы заглушены.
Короткий двухтоновый сигнал: вверх — включён, вниз — выключен.

Каждое устройство ввода глушится на уровне драйвера CoreAudio: mute и громкость 0 на всех каналах.
Если программа поднимет громкость, через 0,5 с она снова станет нулевой. Новые микрофоны глушатся сразу.
При выходе исходная громкость возвращается.

Сборка и установка:

```bash
./build.sh
cp -R MicLock.app ~/Applications/
open ~/Applications/MicLock.app
```

Автозапуск — пункт «Запускать при входе» в меню.

⌥M и ⌥R заняты во всей системе, поэтому символы µ и ® через них больше не набираются.
Микрофоны без регулятора у драйвера (например, микрофон iPhone через Continuity) заглушить нельзя — в меню они помечены ⚠️.
