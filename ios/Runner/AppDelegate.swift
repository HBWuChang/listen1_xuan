import AVFoundation
import Flutter
import ObjectiveC
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AudioSessionGuard.shared.install()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "listen1_xuan/audio_session_guard",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "setEnabled" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let enabled = (call.arguments as? [String: Any])?["enabled"] as? Bool ?? false
      AudioSessionGuard.shared.setEnabled(enabled)
      result(nil)
    }
  }
}

/// media_kit 使用的 libmpv（audiounit 输出）有两个会永久夺走 Now Playing 的行为：
/// 1. 重建音频输出时把 AVAudioSession 设成 `playback + mixWithOthers + moviePlayback`；
/// 2. 换曲（stop + loadfile）销毁音频输出时调用
///    `setActive:NO`（通常还带 NotifyOthersOnDeactivation），
///    系统据此通知其它播放器恢复播放，并把「Active Now Playing App」让给它们
///    （典型是 Apple Music），之后即使我们恢复播放也不会自动收回，
///    于是控制中心 / 锁屏 / StandBy 一直显示别的应用。
///
/// 这里在播放期间（由 Dart 侧开关控制）：
/// - 拦截 deactivate 调用，保持会话 active，其它播放器不会被唤醒；
/// - 用定时器把会话类别压回「不混音的 playback」。
/// 暂停后关闭守护，恢复正常让出会话的行为。
final class AudioSessionGuard {
  static let shared = AudioSessionGuard()

  private var enabled = false
  private var timer: Timer?
  private static var installed = false

  func install() {
    guard !AudioSessionGuard.installed else { return }
    AudioSessionGuard.installed = true
    AVAudioSession.swizzleSetActive()
  }

  var blocksDeactivation: Bool { enabled }

  func setEnabled(_ enabled: Bool) {
    self.enabled = enabled
    timer?.invalidate()
    timer = nil
    guard enabled else { return }
    enforceSession()
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      self?.enforceSession()
    }
  }

  private func enforceSession() {
    guard enabled else { return }
    let session = AVAudioSession.sharedInstance()
    if session.category != .playback
      || session.mode != .default
      || session.categoryOptions.contains(.mixWithOthers) {
      try? session.setCategory(.playback, mode: .default, options: [])
    }
    try? session.setActive(true)
  }
}

extension AVAudioSession {
  fileprivate static func swizzleSetActive() {
    swap(NSSelectorFromString("setActive:error:"),
         #selector(AVAudioSession.guard_setActive(_:error:)))
    swap(NSSelectorFromString("setActive:withOptions:error:"),
         #selector(AVAudioSession.guard_setActive(_:withOptions:error:)))
  }

  private static func swap(_ original: Selector, _ replacement: Selector) {
    guard let m1 = class_getInstanceMethod(AVAudioSession.self, original),
          let m2 = class_getInstanceMethod(AVAudioSession.self, replacement) else { return }
    method_exchangeImplementations(m1, m2)
  }

  @objc fileprivate func guard_setActive(_ active: Bool, error: NSErrorPointer) -> Bool {
    if !active && AudioSessionGuard.shared.blocksDeactivation { return true }
    return guard_setActive(active, error: error)
  }

  @objc fileprivate func guard_setActive(
    _ active: Bool,
    withOptions options: AVAudioSession.SetActiveOptions,
    error: NSErrorPointer
  ) -> Bool {
    if !active && AudioSessionGuard.shared.blocksDeactivation { return true }
    return guard_setActive(active, withOptions: options, error: error)
  }
}
