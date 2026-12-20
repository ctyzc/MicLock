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

// MARK: - Hotkeys (Carbon: no Accessibility permission needed, gives press + release)

final class HotKeys {
    static var handlers: [UInt32: (Bool) -> Void] = [:]
    private var refs: [EventHotKeyRef] = []

    init() {
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, ev, _ in
            var hk = EventHotKeyID()
            GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let down = GetEventKind(ev) == UInt32(kEventHotKeyPressed)
            HotKeys.handlers[hk.id]?(down)
            return noErr
        }, 2, &types, nil, nil)
    }

    func register(id: UInt32, key: Int, mods: Int, _ h: @escaping (Bool) -> Void) {
        HotKeys.handlers[id] = h
        var ref: EventHotKeyRef?
        let err = RegisterEventHotKey(UInt32(key), UInt32(mods), EventHotKeyID(signature: OSType(0x4D49434C), id: id),
                            GetApplicationEventTarget(), 0, &ref)
        if err != noErr { NSLog("MicLock: hotkey \(id) register failed: \(err)") }
        if let r = ref { refs.append(r) }
    }
}

// MARK: - Sounds (synthesized two-note blips: rising = on, falling = off)

enum Chime {
    static let on  = make([659.25, 987.77])   // E5 -> B5
    static let off = make([987.77, 659.25])   // B5 -> E5

    static func make(_ notes: [Double]) -> NSSound {
        let rate = 44100.0, noteLen = 0.085, step = 0.07
        let total = Int(rate * (step * Double(notes.count - 1) + noteLen + 0.02))
        var buf = [Double](repeating: 0, count: total)
        for (i, f) in notes.enumerated() {
            let start = Int(rate * step * Double(i))
            for n in 0..<Int(rate * noteLen) where start + n < total {
                let t = Double(n) / rate
                let env = min(1, t / 0.004) * exp(-t * 38)              // soft click-free attack, quick decay
                let wave = sin(2 * .pi * f * t) + 0.25 * sin(4 * .pi * f * t)
                buf[start + n] += 0.32 * env * wave
            }
        }
        var pcm = Data()
        for x in buf { var v = Int16(max(-1, min(1, x)) * 32767).littleEndian; pcm.append(Data(bytes: &v, count: 2)) }
        func u32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }
        func u16(_ v: UInt16) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 2) }
        var wav = Data("RIFF".utf8); wav += u32(UInt32(36 + pcm.count)); wav += Data("WAVEfmt ".utf8)
        wav += u32(16) + u16(1) + u16(1) + u32(44100) + u32(88200) + u16(2) + u16(16)
        wav += Data("data".utf8) + u32(UInt32(pcm.count)) + pcm
        return NSSound(data: wav)!
    }
}

// MARK: - App

enum Mode: String { case open, blocked }

final class App: NSObject, NSApplicationDelegate {
    let blocker = Blocker()
    let hotkeys = HotKeys()
    var item: NSStatusItem!
    var talking = false
    var unblockable: [InputDevice] = []
    var mode: Mode = Mode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .blocked {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode"); talking = false; apply(sound: true) }
    }
    var sounds: Bool {
        get { UserDefaults.standard.object(forKey: "sounds") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sounds") }
    }
    var micLive: Bool { mode == .open || talking }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let opt = optionKey
        hotkeys.register(id: 1, key: kVK_ANSI_M, mods: opt) { [weak self] down in   // ⌥M  mic on / off
            guard let s = self, down else { return }
            s.mode = s.mode == .open ? .blocked : .open
        }
        hotkeys.register(id: 2, key: kVK_ANSI_R, mods: opt) { [weak self] down in   // hold ⌥R  radio: talk while held
            guard let s = self, s.mode == .blocked, s.talking != down else { return }
            s.talking = down; s.apply(sound: true)
        }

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
        if sound && sounds { (micLive ? Chime.on : Chime.off).stop(); (micLive ? Chime.on : Chime.off).play() }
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
        let m = NSMenu()
        let status = talking ? "📻 Рация — говоришь" : (micLive ? "🟢 Микрофон ВКЛЮЧЁН" : "🔒 Микрофоны выключены · рация: держи ⌥R")
        m.addItem(withTitle: status, action: nil, keyEquivalent: "")
        m.addItem(.separator())
        for (title, md, key) in [("Микрофон включён", Mode.open, "⌥M"), ("Микрофоны выключены", .blocked, "⌥M")] {
            let i = NSMenuItem(title: "\(title)   \(key)", action: #selector(pick(_:)), keyEquivalent: "")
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
        let snd = NSMenuItem(title: "Звуки переключения", action: #selector(toggleSounds), keyEquivalent: "")
        snd.target = self; snd.state = sounds ? .on : .off; m.addItem(snd)
        let login = NSMenuItem(title: "Запускать при входе", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off; m.addItem(login)
        m.addItem(.separator())
        let q = NSMenuItem(title: "Выйти (микрофоны вернутся)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        m.addItem(q)
        item.menu = m
    }

    @objc func pick(_ s: NSMenuItem) { if let r = s.representedObject as? String, let md = Mode(rawValue: r) { mode = md } }
    @objc func toggleSounds() { sounds.toggle(); buildMenu() }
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
