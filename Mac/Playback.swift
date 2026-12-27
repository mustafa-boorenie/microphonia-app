import AppKit
import CoreAudio

// Only modify the actual device that supplied the original mute state.
@MainActor final class Playback {
  private var device: AudioDeviceID?
  private var lease = QuietLease()
  private var silencing = false
  private var pausing = false
  private let players = PlayerControl()
  private(set) var warning = ""

  private func currentOutput() -> AudioDeviceID? {
    var property = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout.size(ofValue: id))
    guard
      AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id) == noErr,
      id != kAudioObjectUnknown
    else { return nil }
    return id
  }
  private static func muteAddress() -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyMute,
      mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
  }
  // Some outputs, such as HDMI displays, have no mute control.
  private static func canMute(_ id: AudioDeviceID) -> Bool {
    var property = muteAddress()
    var settable: DarwinBoolean = false
    return AudioObjectHasProperty(id, &property)
      && AudioObjectIsPropertySettable(id, &property, &settable) == noErr && settable.boolValue
  }
  private static func muted(_ id: AudioDeviceID) -> Bool? {
    var property = muteAddress()
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout.size(ofValue: value))
    guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr else {
      return nil
    }
    return value != 0
  }
  private static func set(_ id: AudioDeviceID, _ mute: Bool) -> Bool {
    var property = muteAddress()
    var value: UInt32 = mute ? 1 : 0
    return AudioObjectSetPropertyData(
      id, &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
  }
  func begin() {
    warning = ""
    silencing = UserDefaults.standard.object(forKey: "quietOutput") as? Bool ?? true
    pausing = UserDefaults.standard.object(forKey: "pausePlayers") as? Bool ?? true
    refresh()
    if pausing { players.pause() }
  }
  func refresh() {
    guard silencing else { return }
    let next = currentOutput()
    guard next != device else {
      if let next, Self.muted(next) == false { _ = lease.end(stillMuted: false) }
      return
    }
    restore()
    device = next
    guard let next, Self.canMute(next) else { return }
    let muted = Self.muted(next)
    if muted != true && !lease.begin(alreadyMuted: false, mute: { Self.set(next, true) }) {
      warning = "could not mute this audio output."
    }
  }
  private func restore() {
    if let device, lease.end(stillMuted: Self.muted(device) == true), !Self.set(device, false) {
      warning = "check mac output mute in control center."
    }
    device = nil
  }
  func prepare() {
    if UserDefaults.standard.object(forKey: "pausePlayers") as? Bool ?? true { players.prepare() }
  }
  func flushOnExit() { players.flushOnExit() }
  func end() {
    silencing = false
    restore()
    if pausing {
      players.resume()
      pausing = false
    }
  }
}

// Pauses and resumes whatever macOS reports as Now Playing: browsers, TV, Music and others.
// MediaRemote answers only Apple-signed processes, so it is reached through osascript. One
// helper stays running: launching it for each dictation delays the pause noticeably.
private final class PlayerControl {
  // Reads "pause" and "resume" lines. Closing its input resumes anything paused and ends it.
  private static let script = """
    function run() {
      $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
      ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]);
      const now = $.NSClassFromString('MRNowPlayingRequest');
      const input = $.NSFileHandle.fileHandleWithStandardInput;
      let paused = null;
      const current = () => {
        const path = now.localNowPlayingPlayerPath;
        return path.isNil() ? null : ObjC.unwrap(path.client.bundleIdentifier);
      };
      const resume = () => {
        if (paused && !now.localIsPlaying && current() == paused)
          $.MRMediaRemoteSendCommand(0, $());
        paused = null;
      };
      for (;;) {
        const data = input.availableData;
        if (data.length == 0) break;
        const text = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
        for (const line of ObjC.unwrap(text).split('\\n')) {
          if (line == 'resume') resume();
          if (line != 'pause' || paused || !now.localIsPlaying) continue;
          paused = current();
          if (!paused) continue;
          $.MRMediaRemoteSendCommand(1, $());
          // A quick release must not read the old state and leave the player paused.
          for (let i = 0; i < 20 && now.localIsPlaying; i++) delay(0.025);
        }
      }
      resume();
    }
    """
  private var process: Process?
  private var input: FileHandle?

  func prepare() {
    guard process?.isRunning != true else { return }
    let helper = Process()
    let pipe = Pipe()
    helper.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    helper.arguments = ["-l", "JavaScript", "-e", Self.script]
    helper.standardInput = pipe
    helper.standardOutput = FileHandle.nullDevice
    helper.standardError = FileHandle.nullDevice
    do { try helper.run() } catch { return }
    // A helper that died must not take the app down with SIGPIPE on the next write.
    _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    process = helper
    input = pipe.fileHandleForWriting
  }
  private func send(_ command: String) {
    try? input?.write(contentsOf: Data((command + "\n").utf8))
  }
  func pause() {
    prepare()
    send("pause")
  }
  func resume() { send("resume") }
  func flushOnExit() {
    try? input?.close()
    input = nil
  }
}
