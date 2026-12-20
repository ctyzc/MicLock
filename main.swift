import Cocoa
import CoreAudio
import Carbon.HIToolbox
import ServiceManagement

// MARK: - CoreAudio

struct InputDevice { let id: AudioDeviceID; let uid: String; let name: String }

enum Audio {
    static func addr(_ sel: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                     _ el: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: el)
    }

    static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
        var a = addr(sel); var s: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &s) == noErr, let v = s else { return "?" }
        return v.takeRetainedValue() as String
    }

    static func inputDevices() -> [InputDevice] {
        var a = addr(kAudioHardwarePropertyDevices); var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var sa = addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput); var ss: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &sa, 0, nil, &ss) == noErr, ss > 0 else { return nil }
            return InputDevice(id: id, uid: string(id, kAudioDevicePropertyDeviceUID), name: string(id, kAudioObjectPropertyName))
        }
    }

    static func channelCount(_ id: AudioDeviceID) -> Int {
        var a = addr(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput); var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16); defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func elements(_ id: AudioDeviceID) -> [AudioObjectPropertyElement] {
        [kAudioObjectPropertyElementMain] + (0..<channelCount(id)).map { AudioObjectPropertyElement($0 + 1) }
    }

    static func settable(_ id: AudioDeviceID, _ a: inout AudioObjectPropertyAddress) -> Bool {
        guard AudioObjectHasProperty(id, &a) else { return false }
        var s: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &a, &s) == noErr && s.boolValue
    }

    static func get<T: BitwiseCopyable>(_ id: AudioDeviceID, _ a: inout AudioObjectPropertyAddress, _ zero: T) -> T? {
        var v = zero; var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }
    @discardableResult
    static func set<T: BitwiseCopyable>(_ id: AudioDeviceID, _ a: inout AudioObjectPropertyAddress, _ value: T) -> Bool {
        var v = value
        return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr
    }
}

// MARK: - Blocker

/// Mutes every input device at driver level (mute flag + volume 0 on every channel).
/// Original values are persisted so they survive a crash.
final class Blocker {
    private let key = "savedLevels"   // uid -> ["m<el>": mute, "v<el>": volume]
    private var saved: [String: [String: Double]] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Double]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Returns true if the device could be silenced.
    @discardableResult
    func block(_ d: InputDevice) -> Bool {
        var store = saved[d.uid] ?? [:]
        var ok = false
        for el in Audio.elements(d.id) {
            var m = Audio.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, el)
            if Audio.settable(d.id, &m) {
                let cur: UInt32 = Audio.get(d.id, &m, 0) ?? 0
                if store["m\(el)"] == nil { store["m\(el)"] = Double(cur) }
                if cur != 1 { Audio.set(d.id, &m, UInt32(1)) }
                ok = true
            }
            var v = Audio.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, el)
            if Audio.settable(d.id, &v) {
                let cur: Float32 = Audio.get(d.id, &v, 0) ?? 0
                if store["v\(el)"] == nil { store["v\(el)"] = Double(cur) }
                if cur != 0 { Audio.set(d.id, &v, Float32(0)) }
                ok = true
            }
        }
        saved[d.uid] = store
        return ok
    }

    func unblock(_ d: InputDevice) {
        guard let store = saved[d.uid] else { return }
        for el in Audio.elements(d.id) {
            var m = Audio.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, el)
            if let x = store["m\(el)"], Audio.settable(d.id, &m) { Audio.set(d.id, &m, UInt32(x)) }
            var v = Audio.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, el)
            if let x = store["v\(el)"], Audio.settable(d.id, &v) {
                Audio.set(d.id, &v, Float32(x == 0 ? 0.75 : x))   // never "restore" to silence
            }
        }
        var s = saved; s[d.uid] = nil; saved = s
    }

    func isSilent(_ d: InputDevice) -> Bool {
        for el in Audio.elements(d.id) {
            var m = Audio.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, el)
            if AudioObjectHasProperty(d.id, &m), let x: UInt32 = Audio.get(d.id, &m, 0), x == 1 { return true }
            var v = Audio.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, el)
            if AudioObjectHasProperty(d.id, &v), let x: Float32 = Audio.get(d.id, &v, 0), x == 0, el == kAudioObjectPropertyElementMain { return true }
        }
        // per-channel volumes all zero?
        let chans = Audio.elements(d.id).dropFirst()
        let vols = chans.compactMap { el -> Float32? in
            var v = Audio.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, el)
            return AudioObjectHasProperty(d.id, &v) ? Audio.get(d.id, &v, Float32(0)) : nil
        }
        return !vols.isEmpty && vols.allSatisfy { $0 == 0 }
    }

    func blockAll() -> [InputDevice] { Audio.inputDevices().filter { !block($0) } }   // returns un-blockable
    func unblockAll() { Audio.inputDevices().forEach(unblock) }
}

// MARK: - Key bindings

struct Binding: Equatable {
    var key: Int
    var mods: Int   // Carbon modifier mask

    static let defaultToggle = Binding(key: kVK_ANSI_M, mods: optionKey)
    static let defaultTalk   = Binding(key: kVK_ANSI_R, mods: optionKey)

    static func load(_ name: String, _ def: Binding) -> Binding {
        guard let d = UserDefaults.standard.dictionary(forKey: "hotkey." + name),
              let k = d["key"] as? Int, let m = d["mods"] as? Int else { return def }
        return Binding(key: k, mods: m)
    }
    func save(_ name: String) { UserDefaults.standard.set(["key": key, "mods": mods], forKey: "hotkey." + name) }

    static func from(_ e: NSEvent) -> Binding {
        let f = e.modifierFlags; var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option)  { m |= optionKey }
        if f.contains(.shift)   { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        return Binding(key: Int(e.keyCode), mods: m)
    }

    static let fKeys: [Int] = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                               kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    var isFunctionKey: Bool { Binding.fKeys.contains(key) }
    /// A plain letter (or letter + ⇧) would break typing, so require ⌃/⌥/⌘ unless it's an F-key.
    var isUsable: Bool { isFunctionKey || mods & (controlKey | optionKey | cmdKey) != 0 }

    var display: String {
        var s = ""
        if mods & controlKey != 0 { s += "⌃" }
        if mods & optionKey  != 0 { s += "⌥" }
        if mods & shiftKey   != 0 { s += "⇧" }
        if mods & cmdKey     != 0 { s += "⌘" }
        return s + Binding.keyName(key)
    }

    static let special: [Int: String] = {
        var d: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
                                kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→",
                                kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
                                kVK_PageUp: "⇞", kVK_PageDown: "⇟"]
        for (i, k) in fKeys.enumerated() { d[k] = "F\(i + 1)" }
        return d
    }()

    /// Latin key name regardless of the active layout (so ⌥M shows as ⌥M, not ⌥Ь).
    static func keyName(_ k: Int) -> String {
        if let s = special[k] { return s }
        if let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
            var dead: UInt32 = 0, len = 0, chars = [UniChar](repeating: 0, count: 4)
            data.withUnsafeBytes { raw in
                guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
                UCKeyTranslate(layout, UInt16(k), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
            }
            if len > 0 { return String(utf16CodeUnits: chars, count: len).uppercased() }
        }
        return "#\(k)"
    }
}

// MARK: - Hotkeys (Carbon: no Accessibility permission needed, gives press + release)

final class HotKeys {
    static var handlers: [UInt32: (Bool) -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]

    init() {
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, ev, _ in
            var hk = EventHotKeyID()
            GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            HotKeys.handlers[hk.id]?(GetEventKind(ev) == UInt32(kEventHotKeyPressed))
            return noErr
        }, 2, &types, nil, nil)
    }

    /// Returns false if the combo is already taken by the system or another app.
    @discardableResult
    func register(id: UInt32, _ b: Binding, _ h: @escaping (Bool) -> Void) -> Bool {
        unregister(id)
        HotKeys.handlers[id] = h
        var ref: EventHotKeyRef?
        let err = RegisterEventHotKey(UInt32(b.key), UInt32(b.mods), EventHotKeyID(signature: OSType(0x4D49434C), id: id),
                                      GetApplicationEventTarget(), 0, &ref)
        guard err == noErr, let r = ref else { return false }
        refs[id] = r
        return true
    }

    func unregister(_ id: UInt32) { if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) } }
    func unregisterAll() { refs.keys.forEach(unregister) }
}

// MARK: - Sounds (synthesized, so no third-party audio files are shipped)

enum Synth {
    static let rate = 44100.0

    static func wav(_ buf: [Double]) -> NSSound {
        var pcm = Data()
        for x in buf { var v = Int16(max(-1, min(1, x)) * 32767).littleEndian; pcm.append(Data(bytes: &v, count: 2)) }
        func u32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }
        func u16(_ v: UInt16) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 2) }
        var w = Data("RIFF".utf8); w += u32(UInt32(36 + pcm.count)); w += Data("WAVEfmt ".utf8)
        w += u32(16) + u16(1) + u16(1) + u32(44100) + u32(88200) + u16(2) + u16(16)
        w += Data("data".utf8) + u32(UInt32(pcm.count)) + pcm
        return NSSound(data: w)!
    }

    /// Short plucked notes one after another.
    static func notes(_ freqs: [Double], step: Double = 0.07, len: Double = 0.085, decay: Double = 38,
                      harmonic: Double = 0.25, gain: Double = 0.32) -> NSSound {
        let total = Int(rate * (step * Double(freqs.count - 1) + len + 0.02))
        var buf = [Double](repeating: 0, count: total)
        for (i, f) in freqs.enumerated() {
            let start = Int(rate * step * Double(i))
            for n in 0..<Int(rate * len) where start + n < total {
                let t = Double(n) / rate
                let env = min(1, t / 0.004) * exp(-t * decay)
                buf[start + n] += gain * env * (sin(2 * .pi * f * t) + harmonic * sin(4 * .pi * f * t))
            }
        }
        return wav(buf)
    }

    /// One tone sliding from f0 to f1 (a "bloop").
    static func glide(_ f0: Double, _ f1: Double, len: Double = 0.12) -> NSSound {
        let count = Int(rate * len); var phase = 0.0
        let buf = (0..<count).map { n -> Double in
            let t = Double(n) / rate, p = t / len
            phase += 2 * .pi * f0 * pow(f1 / f0, p) / rate
            let env = min(1, t / 0.005) * pow(1 - p, 1.5)
            return 0.35 * env * sin(phase)
        }
        return wav(buf)
    }
}

struct SoundSet {
    let id: String, name: String
    let on: NSSound?, off: NSSound?
}

enum Sounds {
    static let all: [SoundSet] = [
        SoundSet(id: "chime",  name: "Чайм",      on: Synth.notes([659.25, 987.77]),           off: Synth.notes([987.77, 659.25])),
        SoundSet(id: "high",   name: "Высокий",   on: Synth.notes([880.00, 1318.51]),          off: Synth.notes([1318.51, 880.00])),
        SoundSet(id: "low",    name: "Низкий",    on: Synth.notes([392.00, 587.33], decay: 28), off: Synth.notes([587.33, 392.00], decay: 28)),
        SoundSet(id: "arp",    name: "Аккорд",    on: Synth.notes([523.25, 659.25, 783.99], step: 0.05),
                                                  off: Synth.notes([783.99, 659.25, 523.25], step: 0.05)),
        SoundSet(id: "bloop",  name: "Капля",     on: Synth.glide(500, 1100),                  off: Synth.glide(1100, 500)),
        SoundSet(id: "click",  name: "Щелчок",    on: Synth.notes([2093.0], len: 0.03, decay: 160, harmonic: 0, gain: 0.4),
                                                  off: Synth.notes([1396.9], len: 0.03, decay: 160, harmonic: 0, gain: 0.4)),
        SoundSet(id: "system", name: "Системный", on: NSSound(named: "Tink"),                  off: NSSound(named: "Pop")),
        SoundSet(id: "none",   name: "Без звука", on: nil,                                     off: nil),
    ]

    static var currentID: String {
        get {
            if let s = UserDefaults.standard.string(forKey: "soundSet") { return s }
            return UserDefaults.standard.object(forKey: "sounds") as? Bool == false ? "none" : "chime"  // old on/off setting
        }
        set { UserDefaults.standard.set(newValue, forKey: "soundSet") }
    }
    static var current: SoundSet { all.first { $0.id == currentID } ?? all[0] }

    static func play(_ set: SoundSet, on: Bool) {
        guard let s = on ? set.on : set.off else { return }
        s.stop(); s.play()
    }
}

// MARK: - Settings window

/// Button that records a new shortcut when clicked.
final class RecorderButton: NSButton {
    var binding: Binding { didSet { title = binding.display } }
    var onRecord: ((Binding) -> String?)?   // returns an error message, or nil if accepted
    var onStart: (() -> Void)?, onEnd: (() -> Void)?
    private var monitor: Any?

    init(_ b: Binding) {
        binding = b
        super.init(frame: .zero)
        bezelStyle = .rounded; title = b.display; target = self; action = #selector(start)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func start() {
        guard monitor == nil else { return }
        onStart?()
        title = "Нажми сочетание… (Esc — отмена)"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == UInt16(kVK_Escape) && Binding.from(e).mods == 0 { self.finish(); return nil }
            if let err = self.onRecord?(Binding.from(e)) { self.title = err; NSSound.beep(); return nil }
            self.finish(); return nil
        }
    }

    func finish() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil; title = binding.display; onEnd?()
    }
}

final class SettingsController: NSWindowController, NSWindowDelegate {
    unowned let app: App
    let toggleRec: RecorderButton, talkRec: RecorderButton
    let soundPopup = NSPopUpButton()
    let note = NSTextField(wrappingLabelWithString: "")

    init(app: App) {
        self.app = app
        toggleRec = RecorderButton(app.toggleKey)
        talkRec = RecorderButton(app.talkKey)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 230), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "MicLock — настройки"
        super.init(window: w)
        w.delegate = self

        for (rec, name) in [(toggleRec, "toggle"), (talkRec, "talk")] {
            rec.onStart = { [weak self] in self?.app.hotkeys.unregisterAll(); self?.note.stringValue = "" }
            rec.onEnd = { [weak self] in self?.reregister() }
            rec.onRecord = { [weak self] b in self?.tryBind(b, name) }
        }

        for s in Sounds.all { soundPopup.addItem(withTitle: s.name); soundPopup.lastItem?.representedObject = s.id }
        soundPopup.selectItem(at: Sounds.all.firstIndex { $0.id == Sounds.currentID } ?? 0)
        soundPopup.target = self; soundPopup.action = #selector(soundChanged)
        let preview = NSButton(title: "▶︎ Послушать", target: self, action: #selector(previewSound))

        let reset = NSButton(title: "Сбросить клавиши", target: self, action: #selector(resetKeys))
        note.textColor = .secondaryLabelColor; note.font = .systemFont(ofSize: 11)
        note.stringValue = "Нажми на кнопку и затем нужное сочетание. Нужен ⌃, ⌥ или ⌘ (или клавиша F1–F20)."

        let soundRow = NSStackView(views: [soundPopup, preview])
        let grid = NSGridView(views: [
            [label("Вкл/выкл микрофон:"), toggleRec],
            [label("Рация (держать):"), talkRec],
            [label("Звук:"), soundRow],
            [NSGridCell.emptyContentView, reset],
        ])
        grid.rowSpacing = 12; grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        let stack = NSStackView(views: [grid, note])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        note.preferredMaxLayoutWidth = 380
        w.contentView = stack
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func label(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func tryBind(_ b: Binding, _ name: String) -> String? {
        guard b.isUsable else { return "Добавь ⌃, ⌥ или ⌘ — или Esc для отмены" }
        let other = name == "toggle" ? app.talkKey : app.toggleKey
        if b == other { return "Уже занято другим действием — выбери другое" }
        // Check it isn't taken system-wide: try registering it on a throwaway id.
        guard app.hotkeys.register(id: 99, b, { _ in }) else { return "\(b.display) занято системой или другой программой" }
        app.hotkeys.unregister(99)
        if name == "toggle" { app.toggleKey = b; toggleRec.binding = b } else { app.talkKey = b; talkRec.binding = b }
        return nil
    }

    private func reregister() {
        let failed = app.registerHotkeys()
        note.stringValue = failed.isEmpty ? "Сохранено." : "Не удалось занять: \(failed.joined(separator: ", "))"
    }

    @objc private func resetKeys() {
        app.toggleKey = .defaultToggle; app.talkKey = .defaultTalk
        toggleRec.binding = app.toggleKey; talkRec.binding = app.talkKey
        reregister()
    }
    @objc private func soundChanged() {
        if let id = soundPopup.selectedItem?.representedObject as? String { Sounds.currentID = id }
        previewSound()
    }
    @objc private func previewSound() {
        let s = Sounds.current
        Sounds.play(s, on: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { Sounds.play(s, on: false) }
    }

    func windowWillClose(_ n: Notification) {
        toggleRec.finish(); talkRec.finish()
    }
}

// MARK: - App

enum Mode: String { case open, blocked }

final class App: NSObject, NSApplicationDelegate {
    let blocker = Blocker()
    let hotkeys = HotKeys()
    var item: NSStatusItem!
    var settings: SettingsController?
    var talking = false
    var unblockable: [InputDevice] = []
    var mode: Mode = Mode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .blocked {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode"); talking = false; apply(sound: true) }
    }
    var toggleKey = Binding.load("toggle", .defaultToggle) { didSet { toggleKey.save("toggle"); buildMenu() } }
    var talkKey = Binding.load("talk", .defaultTalk) { didSet { talkKey.save("talk"); buildMenu() } }
    var micLive: Bool { mode == .open || talking }

    /// Registers both shortcuts; returns the ones that could not be taken.
    @discardableResult
    func registerHotkeys() -> [String] {
        var failed: [String] = []
        let ok1 = hotkeys.register(id: 1, toggleKey) { [weak self] down in        // mic on / off
            guard let s = self, down else { return }
            s.mode = s.mode == .open ? .blocked : .open
        }
        if !ok1 { failed.append(toggleKey.display) }
        let ok2 = hotkeys.register(id: 2, talkKey) { [weak self] down in          // hold: radio, talk while held
            guard let s = self, s.mode == .blocked, s.talking != down else { return }
            s.talking = down; s.apply(sound: true)
        }
        if !ok2 { failed.append(talkKey.display) }
        return failed
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let failed = registerHotkeys()
        if !failed.isEmpty { NSLog("MicLock: hotkeys taken: \(failed)") }

        // New mic plugged in / devices changed -> re-apply immediately
        var a = Audio.addr(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in
            self?.apply(sound: false)
        }
        // Enforce: if any app (Zoom, Discord…) raises the gain back, push it down again
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let s = self, !s.micLive else { return }
            s.unblockable = s.blocker.blockAll()
        }
        apply(sound: false)
    }

    func applicationWillTerminate(_ n: Notification) { blocker.unblockAll() }   // never leave you muted after quit

    func apply(sound: Bool) {
        if micLive { blocker.unblockAll(); unblockable = [] } else { unblockable = blocker.blockAll() }
        if sound { Sounds.play(Sounds.current, on: micLive) }
        let name = micLive ? "mic.fill" : "mic.slash.fill"
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        if micLive {
            img?.isTemplate = true; item.button?.image = img        // white in the menu bar, like system icons
        } else {
            item.button?.image = img?.withSymbolConfiguration(.init(paletteColors: [.systemRed]))
        }
        buildMenu()
    }

    func buildMenu() {
        guard let item else { return }
        let m = NSMenu()
        let status = talking ? "📻 Рация — говоришь"
            : (micLive ? "🟢 Микрофон ВКЛЮЧЁН" : "🔒 Микрофоны выключены · рация: держи \(talkKey.display)")
        m.addItem(withTitle: status, action: nil, keyEquivalent: "")
        m.addItem(.separator())
        for (title, md) in [("Микрофон включён", Mode.open), ("Микрофоны выключены", .blocked)] {
            let i = NSMenuItem(title: "\(title)   \(toggleKey.display)", action: #selector(pick(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = md.rawValue; i.state = mode == md ? .on : .off
            m.addItem(i)
        }
        m.addItem(.separator())
        m.addItem(withTitle: "Устройства ввода:", action: nil, keyEquivalent: "")
        for d in Audio.inputDevices() {
            let bad = unblockable.contains { $0.uid == d.uid }
            let st = bad ? "⚠️ нельзя заглушить (нет регулятора у драйвера)" : (blocker.isSilent(d) ? "заглушен" : "активен")
            let i = NSMenuItem(title: "   \(d.name) — \(st)", action: nil, keyEquivalent: ""); i.isEnabled = false
            m.addItem(i)
        }
        m.addItem(.separator())
        let prefs = NSMenuItem(title: "Настройки…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self; m.addItem(prefs)
        let login = NSMenuItem(title: "Запускать при входе", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off; m.addItem(login)
        m.addItem(.separator())
        let q = NSMenuItem(title: "Выйти (микрофоны вернутся)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        m.addItem(q)
        item.menu = m
    }

    /// Opening the app again (Finder, Spotlight, `open`) brings up the settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings(); return false
    }

    @objc func pick(_ s: NSMenuItem) { if let r = s.representedObject as? String, let md = Mode(rawValue: r) { mode = md } }
    @objc func openSettings() {
        if settings == nil { settings = SettingsController(app: self) }
        settings?.show()
    }
    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        do { if svc.status == .enabled { try svc.unregister() } else { try svc.register() } } catch { NSSound.beep() }
        buildMenu()
    }
}

if CommandLine.arguments.contains("--login-on") || CommandLine.arguments.contains("--login-off") {
    let svc = SMAppService.mainApp
    do {
        if CommandLine.arguments.contains("--login-on") { try svc.register() } else { try svc.unregister() }
        print("login item status: \(svc.status.rawValue)")   // 1 = enabled, 2 = requires approval
        exit(0)
    } catch { print("error: \(error)"); exit(1) }
}
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
// kill / logout / Ctrl-C -> restore mics before exiting
var sigSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler { NSApp.terminate(nil) }
    src.resume(); sigSources.append(src)
}
app.run()
