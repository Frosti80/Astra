import Cocoa
import Metal
import QuartzCore

struct Preferences {
  static let names = [
    "Meteor Frequency", "Entry Speed", "Gravity", "Galaxy Brightness", "Twinkle Strength",
    "Air Resistance", "Star Brightness", "Star Density",
  ]
  static let keys = [
    "frequency", "speed", "gravity", "galaxy", "twinkle", "drag", "stars", "density", "starColor",
    "galaxyColor", "gas", "realisticStars",
  ]
  static let minimum = [50, 50, 0, 0, 0, 0, 0, 0, -1, -1, 0, 0]
  static let maximum = [200, 150, 200, 200, 300, 200, 250, 250, 0xffffff, 0xffffff, 4, 1]
  var values = [100, 100, 100, 100, 100, 100, 100, 100, -1, -1, 0, 1]
  func tint(_ index: Int) -> Vec {
    let c = values[index]
    return Vec(
      Float((c >> 16) & 255) / 255, Float((c >> 8) & 255) / 255, Float(c & 255) / 255, c < 0 ? 0 : 1
    )
  }
  init(_ store: UserDefaults? = .standard) {
    for (i, key) in Self.keys.enumerated() {
      if let value = store?.object(forKey: key) as? Int {
        values[i] = min(Self.maximum[i], max(Self.minimum[i], value))
      }
    }
  }
  subscript(_ i: Int) -> Float { Float(values[i]) / 100 }
}

final class Settings: NSObject, NSWindowDelegate {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 480, height: 650),
    styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
  let preview: Scene
  let layer = CAMetalLayer()
  var timer: Timer?
  let frequency = NSSegmentedControl(
    labels: ["Low", "Medium", "High"], trackingMode: .selectOne, target: nil, action: nil)
  let realistic = NSButton(checkboxWithTitle: "Realistic Stars", target: nil, action: nil)
  let gas = NSPopUpButton()
  var wells = [NSColorWell]()
  var sliders = [NSSlider]()
  var labels = [NSTextField]()
  weak var owner: Agent?
  let store: UserDefaults
  init(_ owner: Agent, store: UserDefaults = .standard) throws {
    self.store = store
    self.owner = owner
    preview = try Scene()
    super.init()
    window.title = "Astra Settings"
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.center()
    let root = window.contentView!
    let sky = NSView(frame: NSRect(x: 20, y: 472, width: 440, height: 158))
    layer.device = preview.device
    layer.framebufferOnly = false
    layer.magnificationFilter = .nearest
    layer.cornerRadius = 12
    layer.masksToBounds = true
    sky.wantsLayer = true
    sky.layer = layer
    root.addSubview(sky)
    preview.layout = Panorama([CGRect(x: 0, y: 0, width: 440, height: 158)])
    layer.drawableSize = preview.layout!.size
    func label(_ text: String, _ rect: NSRect) -> NSTextField {
      let field = NSTextField(labelWithString: text)
      field.frame = rect
      root.addSubview(field)
      return field
    }
    let hint = label(
      "Changes save automatically. New meteors use the updated physics.",
      NSRect(x: 22, y: 442, width: 440, height: 20))
    hint.font = .systemFont(ofSize: 12)
    hint.textColor = .secondaryLabelColor
    for i in 0...1 {
      let x = 22 + i * 223
      let title = i == 0 ? "Star Color" : "Galaxy Color"
      _ = label(title, NSRect(x: x, y: 406, width: 106, height: 22))
      let well = NSColorWell(frame: NSRect(x: x + 111, y: 402, width: 84, height: 30))
      well.tag = 8 + i
      well.target = self
      well.action = #selector(tint(_:))
      well.setAccessibilityLabel(title)
      wells.append(well)
      root.addSubview(well)
    }
    _ = label("Trail Palette", NSRect(x: 22, y: 364, width: 142, height: 22))
    gas.addItems(withTitles: [
      "Nitrogen-Rich Air · Blue–Violet", "Neon · Orange", "Argon · Lavender", "Hydrogen · Pink",
      "Oxygen · Green",
    ])
    gas.frame = NSRect(x: 164, y: 361, width: 290, height: 28)
    gas.toolTip =
      "Colors inspired by gas emissions. Fast meteors start white and cool into the selected palette."
    gas.target = self
    gas.action = #selector(selection)
    root.addSubview(gas)
    _ = label("Meteor Frequency", NSRect(x: 22, y: 326, width: 142, height: 22))
    frequency.frame = NSRect(x: 164, y: 323, width: 290, height: 28)
    frequency.target = self
    frequency.action = #selector(selection)
    root.addSubview(frequency)
    for (row, i) in [1, 5, 2, 6, 7, 4, 3].enumerated() {
      let name = Preferences.names[i]
      let y = CGFloat(288 - row * 36)
      _ = label(name, NSRect(x: 22, y: y, width: 145, height: 21))
      let slider = NSSlider(
        value: 100, minValue: Double(Preferences.minimum[i]),
        maxValue: Double(Preferences.maximum[i]), target: self, action: #selector(edit(_:)))
      slider.tag = i
      slider.frame = NSRect(x: 164, y: y, width: 234, height: 24)
      slider.setAccessibilityLabel(name)
      slider.isContinuous = true
      root.addSubview(slider)
      sliders.append(slider)
      let value = label("", NSRect(x: 398, y: y, width: 60, height: 21))
      value.alignment = .right
      value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
      labels.append(value)
    }
    realistic.frame = NSRect(x: 180, y: 22, width: 168, height: 24)
    realistic.target = self
    realistic.action = #selector(selection)
    realistic.toolTip = "Mix the star color with blue, white, yellow and rare red stars."
    root.addSubview(realistic)
    let reset = NSButton(title: "Restore Defaults", target: self, action: #selector(restore))
    reset.frame = NSRect(x: 14, y: 16, width: 152, height: 34)
    root.addSubview(reset)
    let done = NSButton(title: "Done", target: window, action: #selector(NSWindow.performClose(_:)))
    done.frame = NSRect(x: 370, y: 16, width: 96, height: 34)
    done.keyEquivalent = "\r"
    root.addSubview(done)
    sync()
  }
  func sync() {
    guard let owner else { return }
    preview.prefs = owner.scene.prefs
    frequency.selectedSegment = [50, 100, 200].firstIndex(of: preview.prefs.values[0]) ?? 1
    realistic.state = preview.prefs.values[11] == 1 ? .on : .off
    gas.selectItem(at: preview.prefs.values[10])
    for well in wells {
      let v = preview.prefs.tint(well.tag)
      well.color =
        v.w == 0
        ? (well.tag == 8 ? .systemIndigo : .systemPurple)
        : NSColor(srgbRed: CGFloat(v.x), green: CGFloat(v.y), blue: CGFloat(v.z), alpha: 1)
    }
    for i in sliders.indices {
      let value = preview.prefs.values[sliders[i].tag]
      sliders[i].integerValue = value
      labels[i].stringValue = "\(value)%"
    }
  }
  func apply(_ prefs: Preferences) {
    guard let owner else { return }
    owner.saveConfig(prefs)
    for (i, key) in Preferences.keys.enumerated() {
      store.set(prefs.values[i], forKey: key)
    }
    for scene in [owner.scene!, preview] {
      let changed = scene.prefs.values[0] != prefs.values[0]
      scene.prefs = prefs

      if changed { scene.next = scene.time }
    }
    sync()
    if owner.timer == nil {
      for window in owner.desktops where window.exposed { window.paint(owner.scene) }
    }
    owner.refresh()
  }
  @objc func selection() {
    var p = preview.prefs
    p.values[0] = [50, 100, 200][frequency.selectedSegment]
    p.values[11] = realistic.state == .on ? 1 : 0
    p.values[10] = gas.indexOfSelectedItem
    apply(p)
  }
  @objc func tint(_ well: NSColorWell) {
    guard let c = well.color.usingColorSpace(.sRGB) else { return }
    var p = preview.prefs
    p.values[well.tag] =
      Int(round(c.redComponent * 255)) * 65536 + Int(round(c.greenComponent * 255)) * 256
      + Int(round(c.blueComponent * 255))
    apply(p)
  }
  @objc func edit(_ slider: NSSlider) {
    var settings = preview.prefs
    settings.values[slider.tag] = Int((slider.doubleValue / 5).rounded()) * 5
    apply(settings)
  }
  @objc func restore() { apply(Preferences(nil)) }
  func show() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    guard timer == nil else { return }
    let clock = Timer(timeInterval: 1.0 / 16, repeats: true) { [weak self] _ in
      guard let self, self.window.occlusionState.contains(.visible),
        let frame = self.layer.nextDrawable()
      else { return }
      self.preview.advance(1.0 / 16)
      _ = self.preview.render(frame.texture, drawable: frame)
    }
    RunLoop.main.add(clock, forMode: .common)
    timer = clock
  }
  func windowWillClose(_ notification: Notification) {
    timer?.invalidate()
    timer = nil
    owner?.settings = nil
    for well in wells { well.deactivate() }
  }
}
