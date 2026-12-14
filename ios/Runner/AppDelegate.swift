import AVFoundation
import AudioToolbox
import CoreAudioKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// Audio Unit instruments for the keys (lib/audio/keys/plugin_host.dart).
  private var pluginHost: QsPluginHost?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = self.registrar(forPlugin: "QsPluginHost") {
      pluginHost = QsPluginHost(messenger: registrar.messenger())
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

// MARK: - Audio Unit instruments for the keys (MethodChannel "qsounds/plugins")
//
// Lists the instrument Audio Units installed (AUv3 and AUv2), loads them into an AVAudioEngine,
// plays them from the keyboard (raw MIDI), sets their volume, recalls factory presets and opens
// their own screen. The app's other audio (SoLoud) plays alongside on the same output.

final class QsPluginHost {
  private let engine = AVAudioEngine()
  private var units: [Int: AVAudioUnit] = [:]
  private var mixers: [Int: AVAudioMixerNode] = [:]
  private var next = 1

  init(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "qsounds/plugins", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "list": result(self.list())
      case "load": self.load(id: args["id"] as? String ?? "", result: result)
      case "unload": self.unload(args["handle"] as? Int ?? 0); result(nil)
      case "midi":
        self.midi(args["handle"] as? Int ?? 0, UInt8(truncatingIfNeeded: args["status"] as? Int ?? 0),
                  UInt8(truncatingIfNeeded: args["d1"] as? Int ?? 0), UInt8(truncatingIfNeeded: args["d2"] as? Int ?? 0))
        result(nil)
      case "allOff":
        let h = args["handle"] as? Int ?? 0
        self.midi(h, 0xB0, 64, 0)
        self.midi(h, 0xB0, 123, 0)
        result(nil)
      case "volume":
        self.mixers[args["handle"] as? Int ?? 0]?.outputVolume = Float(args["value"] as? Double ?? 0.8)
        result(nil)
      case "presets":
        let names = self.units[args["handle"] as? Int ?? 0]?.auAudioUnit.factoryPresets?.map { $0.name } ?? []
        result(names)
      case "preset":
        if let au = self.units[args["handle"] as? Int ?? 0]?.auAudioUnit, let presets = au.factoryPresets {
          let i = args["index"] as? Int ?? 0
          if i >= 0 && i < presets.count { au.currentPreset = presets[i] }
        }
        result(nil)
      case "editor": self.showEditor(args["handle"] as? Int ?? 0, result: result)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func list() -> [[String: Any]] {
    var desc = AudioComponentDescription()
    desc.componentType = kAudioUnitType_MusicDevice
    let comps = AVAudioUnitComponentManager.shared().components(matching: desc)
    return comps.map { c in
      let d = c.audioComponentDescription
      return [
        "format": "au",
        "id": "\(d.componentType)-\(d.componentSubType)-\(d.componentManufacturer)",
        "name": c.name,
        "vendor": c.manufacturerName,
        "kind": "instrument",
        "path": "",
      ]
    }
  }

  private func description(from id: String) -> AudioComponentDescription? {
    let p = id.split(separator: "-").compactMap { UInt32($0) }
    guard p.count == 3 else { return nil }
    var d = AudioComponentDescription()
    d.componentType = p[0]
    d.componentSubType = p[1]
    d.componentManufacturer = p[2]
    return d
  }

  private func load(id: String, result: @escaping FlutterResult) {
    guard let desc = description(from: id) else {
      return result(FlutterError(code: "bad_id", message: "Unknown Audio Unit.", details: nil))
    }
    AVAudioUnit.instantiate(with: desc, options: []) { [weak self] unit, error in
      DispatchQueue.main.async {
        guard let self = self else { return }
        guard let unit = unit else {
          return result(FlutterError(code: "load_failed", message: error?.localizedDescription ?? "The Audio Unit did not start.", details: nil))
        }
        let mixer = AVAudioMixerNode()
        self.engine.attach(unit)
        self.engine.attach(mixer)
        let format = unit.outputFormat(forBus: 0)
        self.engine.connect(unit, to: mixer, format: format)
        self.engine.connect(mixer, to: self.engine.mainMixerNode, format: nil)
        mixer.outputVolume = 0.8
        if !self.engine.isRunning {
          do { try self.engine.start() } catch {
            return result(FlutterError(code: "engine", message: "The sound output could not start: \(error.localizedDescription)", details: nil))
          }
        }
        let h = self.next
        self.next += 1
        self.units[h] = unit
        self.mixers[h] = mixer
        result(["handle": h, "hasEditor": true])
      }
    }
  }

  private func unload(_ h: Int) {
    guard let unit = units.removeValue(forKey: h) else { return }
    midi(h, 0xB0, 123, 0)
    if let m = mixers.removeValue(forKey: h) {
      engine.disconnectNodeOutput(m)
      engine.detach(m)
    }
    engine.disconnectNodeOutput(unit)
    engine.detach(unit)
    closeEditor(h)
  }

  private func midi(_ h: Int, _ status: UInt8, _ d1: UInt8, _ d2: UInt8) {
    guard let unit = units[h] else { return }
    if let block = unit.auAudioUnit.scheduleMIDIEventBlock {
      var bytes: [UInt8] = [status, d1 & 0x7F, d2 & 0x7F]
      let length = (status & 0xF0) == 0xC0 || (status & 0xF0) == 0xD0 ? 2 : 3
      block(AUEventSampleTimeImmediate, 0, length, &bytes)
    } else if let inst = unit as? AVAudioUnitMIDIInstrument {
      switch status & 0xF0 {
      case 0x90 where d2 > 0: inst.startNote(d1, withVelocity: d2, onChannel: status & 0x0F)
      case 0x80, 0x90: inst.stopNote(d1, onChannel: status & 0x0F)
      case 0xB0: inst.sendController(d1, withValue: d2, onChannel: status & 0x0F)
      case 0xE0: inst.sendPitchBend(UInt16(d1) | (UInt16(d2) << 7), onChannel: status & 0x0F)
      default: break
      }
    }
  }

  // iPhone and iPad: the plug-in's own screen, presented over the app with a Done button.
  private var shown: [Int: UIViewController] = [:]

  private func showEditor(_ h: Int, result: @escaping FlutterResult) {
    guard let unit = units[h] else { return result(false) }
    unit.auAudioUnit.requestViewController { [weak self] vc in
      DispatchQueue.main.async {
        guard let self = self, let vc = vc,
              let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController else {
          return result(false)
        }
        vc.title = unit.name
        let nav = UINavigationController(rootViewController: vc)
        if #available(iOS 14.0, *) {
          vc.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in nav.dismiss(animated: true) })
        }
        nav.modalPresentationStyle = .pageSheet
        var top = root
        while let p = top.presentedViewController { top = p }
        top.present(nav, animated: true)
        self.shown[h] = nav
        result(true)
      }
    }
  }

  private func closeEditor(_ h: Int) {
    shown.removeValue(forKey: h)?.dismiss(animated: true)
  }
}
