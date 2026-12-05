// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// BackgroundKeepAlive.swift
// Easy DSH
//
// The Flutter method channel that keeps the Easy DSH app running while it is
// in the background. Channel name: `easy_dsh/background`; the Dart side of the
// contract is lib/src/background/background_run_platform.dart.
//
// The opt-in belongs to the whole app, not to one connection or one local DSH,
// and it starts no server. Its job is to keep this process, and with it the
// tunnel, the Harness WebView and any local DSH, alive.
//
// Why silent audio: whatever Easy DSH is doing runs inside this process (a
// local DSH runs on the iSH kernel, a static library, see ios/Runner/Ish), so
// keeping it alive means keeping the process alive. iOS suspends an app that
// holds no active background mode, and an app that is neither a VoIP nor a
// navigation client has only the `audio` mode left. A buffer of zeros scheduled
// on an AVAudioEngine keeps the audio unit rendering, which is what iOS accepts
// as "audio is running". The stream is inaudible and mixes with anything the
// user is already playing (`.mixWithOthers`), and it starts only after the
// explicit opt-in in Settings; `deactivate` stops it immediately.
//
// Review limits: App Store Review Guideline 2.5.4 rejects silent audio played
// only to keep an app alive. This app is distributed outside the App Store (see
// README), and the capability is user-facing and off by default. Keep the
// Dart-side opt-in the authority: never start audio at launch, and never start
// it without an `activate` call.
//
// What does not survive: when iOS terminates the app (memory pressure, the user
// swiping it away, a crash) the keep-alive dies with the process and anything
// it was holding stops. There is deliberately no state restoration; the next
// launch picks up the app's own state as usual.
//
// Threading: Flutter delivers method calls on the platform (main) thread, audio
// session notifications are observed on `.main`, and the background task's
// expiration handler is invoked on the main thread. Every mutable field below
// is main-thread only, so no locks are needed.

import AVFoundation
import Flutter
import UIKit

final class BackgroundKeepAlive {
  /// The channel name shared with Dart. Never rename one side alone.
  private static let channelName = "easy_dsh/background"

  /// A UserDefaults copy of the Dart-side opt-in. The Dart file store stays the
  /// authority (it survives upgrades and is cleared with the app's data); this
  /// mirror only tells a future launch what the previous run requested.
  private static let enabledKey = "easy_dsh.background.enabled"

  /// The one instance, retained for the life of the engine. A method channel is
  /// only reachable while something owns it, so this is what keeps the handler
  /// alive after `register(with:)` returns.
  private static var shared: BackgroundKeepAlive?

  private var channel: FlutterMethodChannel?

  /// The engine and its looping player. Both are nil when the keep-alive is
  /// not running; keeping strong references is what makes them run at all.
  private var engine: AVAudioEngine?
  private var player: AVAudioPlayerNode?

  /// Whether the user asked for the keep-alive, so audio should run whenever
  /// the system permits. Survives interruptions and media-services resets,
  /// which is why it cannot live in the engine; cleared only by `deactivate`.
  private var keepAliveRequested = false

  /// Set between `.began` and `.ended`: the session belongs to someone else for
  /// now, so no reset or stale notification may try to restart audio.
  private var audioInterrupted = false

  /// The short "please wind down" assertion iOS grants on the way to the
  /// background. `.invalid` when none is held.
  private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

  private var audioObservers: [NSObjectProtocol] = []

  /// Registers the channel on the engine's messenger. Call once, after the
  /// Flutter engine exists, from `AppDelegate.didInitializeImplicitFlutterEngine`
  /// next to `ISHBridge.register(with:)`.
  static func register(with messenger: FlutterBinaryMessenger) {
    guard shared == nil else { return }
    let handler = BackgroundKeepAlive()
    handler.configure(messenger: messenger)
    shared = handler
  }

  private func configure(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        // The singleton lives as long as the engine; this merely keeps the
        // handler safe against a teardown race instead of trapping.
        result(
          FlutterError(
            code: "background_failed",
            message: "the background keep-alive is not available",
            details: nil))
        return
      }
      self.handle(call, result: result)
    }
    self.channel = channel
    observeAudioSession()
  }

  // MARK: - Method channel

  /// Dispatches one call from Dart. Methods return the values the shared
  /// `BackgroundRunPlatform` contract expects; failures that the user can act on
  /// travel as a `FlutterError` with a stable code, never as a crash.
  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "status":
      result(status)
    case "requestNotifications", "requestBatteryExemption":
      // Notifications and battery exemptions are Android concepts. iOS needs
      // neither for the silent-audio keep-alive, so the shared controller sees
      // them as already granted and shows no Android-only prompts.
      result(true)
    case "openBatterySettings":
      // There is no iOS settings page for this; the Dart UI only offers the
      // button on Android. `false` means "nothing was opened".
      result(false)
    case "activate":
      // `title`/`body` belong to the shared Dart contract (the Android
      // foreground service shows them); iOS has no notification here. They are
      // deliberately not parsed so a missing argument cannot turn a working
      // keep-alive into a failure.
      activate(result: result)
    case "deactivate":
      deactivate()
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// No OS permission exists on iOS: the user's in-app opt-in is the whole
  /// authority. Every capability flag the shared Dart status model asks about
  /// is therefore true; `authorized` means "the user allows it in Easy DSH".
  private var status: [String: Any] {
    return [
      "supported": true,
      "authorized": true,
      "notificationsGranted": true,
      "batteryUnrestricted": true,
    ]
  }

  // MARK: - Opt-in

  /// Starts the silent keep-alive and mirrors the opt-in to UserDefaults.
  ///
  /// A failure is reported as `FlutterError("background_failed", …)` and leaves
  /// no audio session behind, so the app simply keeps running while it is in the
  /// foreground. The Dart side treats that code as a real failure and keeps the
  /// option off.
  private func activate(result: @escaping FlutterResult) {
    audioInterrupted = false
    do {
      try startSilentAudio()
    } catch {
      stopSilentAudio(deactivateSession: true)
      endBackgroundTask()
      result(
        FlutterError(
          code: "background_failed",
          message: "silent audio failed to start: \(error.localizedDescription)",
          details: nil))
      return
    }
    keepAliveRequested = true
    UserDefaults.standard.set(true, forKey: Self.enabledKey)
    beginBackgroundTask()
    result(true)
  }

  /// Stops the keep-alive: the user turned the option off. The channel and its
  /// observers stay registered so the option can be turned back on; the
  /// `audio` background mode in Info.plist is static and harmless while idle.
  private func deactivate() {
    keepAliveRequested = false
    audioInterrupted = false
    stopSilentAudio(deactivateSession: true)
    endBackgroundTask()
    UserDefaults.standard.set(false, forKey: Self.enabledKey)
  }

  // MARK: - Silent audio

  /// Builds and starts the loop of zeros. Throws, leaving no engine and no
  /// active session behind, when the session or the engine cannot start.
  private func startSilentAudio() throws {
    guard engine == nil else { return }

    let session = AVAudioSession.sharedInstance()
    do {
      // `.playback` is the category that is allowed to keep rendering in the
      // background. `.mixWithOthers` means our silent stream never pauses the
      // music the user is listening to while the option is on.
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)

      let engine = AVAudioEngine()
      let player = AVAudioPlayerNode()
      guard let format = AVAudioFormat(
        standardFormatWithSampleRate: 44100, channels: 1),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)
      else {
        throw NSError(
          domain: "EasyDSHBackground",
          code: 1,
          userInfo: [NSLocalizedDescriptionKey: "the audio format is unavailable"])
      }
      // One second of mono zeros, looped forever. The buffer's memory is not
      // guaranteed to be silent, so write it explicitly: anything else would be
      // audible.
      buffer.frameLength = buffer.frameCapacity
      guard let samples = buffer.floatChannelData?[0] else {
        throw NSError(
          domain: "EasyDSHBackground",
          code: 2,
          userInfo: [NSLocalizedDescriptionKey: "the audio buffer has no storage"])
      }
      samples.initialize(repeating: 0, count: Int(buffer.frameCapacity))

      engine.attach(player)
      engine.connect(player, to: engine.mainMixerNode, format: format)
      player.scheduleBuffer(buffer, at: nil, options: .loops)
      try engine.start()
      player.play()

      self.engine = engine
      self.player = player
    } catch {
      // Give the session back: a failed start must not leave other apps'
      // audio under a session that renders nothing.
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      throw error
    }
  }

  /// Stops the loop and drops the engine. `deactivateSession` is false while the
  /// session is interrupted or being reset: the system owns it at those points
  /// and a `setActive(false)` there can race the system.
  private func stopSilentAudio(deactivateSession: Bool) {
    player?.stop()
    engine?.stop()
    player = nil
    engine = nil
    if deactivateSession {
      try? AVAudioSession.sharedInstance().setActive(
        false, options: .notifyOthersOnDeactivation)
    }
  }

  // MARK: - Audio session interruptions

  private func observeAudioSession() {
    let center = NotificationCenter.default
    audioObservers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] notification in
        self?.handleInterruption(notification)
      })
    audioObservers.append(
      center.addObserver(
        forName: AVAudioSession.mediaServicesWereLostNotification, object: nil, queue: .main
      ) { [weak self] _ in
        self?.handleMediaServicesWereLost()
      })
    audioObservers.append(
      center.addObserver(
        forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
      ) { [weak self] _ in
        self?.handleMediaServicesWereReset()
      })
  }

  /// A phone call, Siri, or another exclusive audio client pauses our stream.
  /// The OS has already stopped it, so just remember the state and let `.ended`
  /// rebuild; the user's opt-in stays remembered across the gap.
  private func handleInterruption(_ notification: Notification) {
    let rawType =
      (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
    guard let rawType = rawType,
      let type = AVAudioSession.InterruptionType(rawValue: rawType)
    else {
      return
    }
    switch type {
    case .began:
      audioInterrupted = true
      stopSilentAudio(deactivateSession: false)
    case .ended:
      // The interruption options only advise whether resuming is appropriate.
      // The keep-alive should come back whenever the user still wants it, and a
      // silent `.mixWithOthers` stream is safe to rebuild unconditionally.
      audioInterrupted = false
      restartSilentAudioIfNeeded()
    @unknown default:
      break
    }
  }

  /// The audio server is going away; every session and engine object is now
  /// invalid. Drop ours silently and wait for `...WereReset` to build new ones.
  private func handleMediaServicesWereLost() {
    audioInterrupted = true
    stopSilentAudio(deactivateSession: false)
  }

  /// A reset invalidates everything held before it, so the keep-alive must
  /// rebuild here rather than wait for an `activate` that will not come while
  /// the app is backgrounded. This is why the requested state is a boolean,
  /// not a reference to the engine.
  private func handleMediaServicesWereReset() {
    audioInterrupted = false
    stopSilentAudio(deactivateSession: false)
    restartSilentAudioIfNeeded()
  }

  /// Rebuilds the silent stream after an interruption or a media-services
  /// reset. A failure is swallowed on purpose: the opt-in stays remembered, a
  /// later interruption end or reset can still succeed, and the channel has no
  /// event to report this transient state to Dart.
  private func restartSilentAudioIfNeeded() {
    guard keepAliveRequested, !audioInterrupted, engine == nil else { return }
    do {
      try startSilentAudio()
    } catch {
      // startSilentAudio already returned the session and left no engine.
    }
  }

  // MARK: - Background task

  /// Asks for the short extra runtime iOS gives every app on the way to the
  /// background. This is not the keep-alive (the audio loop is); it is the
  /// cushion that lets the app survive a few seconds on devices where
  /// the audio session is refused, instead of being frozen immediately.
  ///
  /// One assertion at a time, and `endBackgroundTask()` is idempotent, so
  /// repeated `activate`/`deactivate` cycles cannot leak identifiers.
  private func beginBackgroundTask() {
    guard backgroundTask == .invalid else { return }
    backgroundTask = UIApplication.shared.beginBackgroundTask(
      withName: "EasyDSHBackground"
    ) { [weak self] in
      // Called on the main thread when the grace window runs out. The audio
      // keep-alive, if it is running, is what keeps the app alive from here.
      self?.endBackgroundTask()
    }
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    let task = backgroundTask
    backgroundTask = .invalid
    UIApplication.shared.endBackgroundTask(task)
  }
}
