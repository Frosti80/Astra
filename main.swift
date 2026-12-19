import Cocoa
import IOKit.ps
import Metal
import QuartzCore
import ServiceManagement

typealias Vec = SIMD4<Float>
typealias Point = SIMD2<Float>
struct Flight {
  // Previous peak includes the derivative of the old lateral bend.
  static let peak = 1.86 / Float(76) * hypot(sqrt(pow(Float(76) * 1.52, 2) - 52 * 52) + 32, 52)
  var age: Float = 0
  var samples = [Vec]()
  let fast: Bool
  var duration: Float { Float(samples.count - 1) }

  init(
    start: Point, velocity: Point, dock: Point, fast: Bool, ticks: Int, gravity: Float = 1,
    resistance: Float = 1
  ) {
    self.fast = fast
    var p = start
    var v = velocity
    // Integrate in quarter ticks once per launch, independent of display FPS.
    for i in 0...ticks {
      samples.append(Vec(p.x, p.y, v.x, v.y))
      if i == ticks { break }
      for _ in 0..<4 {
        let r = dock - p
        let pull = r / max(30, hypot(r.x, r.y))
        let g = pull * (fast ? Float(0.034) : 0.019) + Point(0, 0.008)
        let drag: Float = fast ? 0.029 + 0.006 * hypot(v.x, v.y) : 0.022
        let change = (g * gravity - v * drag * resistance) * 0.25
        p += (v + change * 0.5) * 0.25
        v += change
      }
    }
  }

  func sample(_ t: Float) -> Vec {
    let u = min(duration, max(0, t))
    let i = min(Int(u), samples.count - 2)
    return samples[i] + (samples[i + 1] - samples[i]) * (u - Float(i))
  }

  static func spawn(_ layout: Panorama, fast: Bool, prefs: Preferences) -> Flight {
    let main = layout.slices[0]
    let dock = Point(Float(main.midX), Float(main.maxY) - 5)
    let screens = layout.slices
    if fast {
      // Reject internal boundaries and launch inward from outside the sky.
      for _ in 0..<64 {
        let s = screens.randomElement()!
        let side = Int.random(in: -1...1)
        let top = side == 0
        let x =
          top ? s.minX + s.width * .random(in: 0.1...0.9) : (side < 0 ? s.minX - 0.5 : s.maxX + 0.5)
        let y = top ? s.minY - 0.5 : s.minY + s.height * .random(in: 0.06...0.46)
        if screens.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) { continue }
        let angle: Float = top ? .random(in: 0.76...1.25) : .random(in: 0.06...0.32)
        let sign: Float = top ? (x < s.midX ? 1 : -1) : -Float(side)
        let speed = peak * (Int.random(in: 0...3) == 0 ? 2 : .random(in: 1.28...2))
        return Flight(
          start: Point(Float(x), Float(y)),
          velocity: Point(sign * cos(angle), sin(angle)) * speed * prefs[1],
          dock: dock, fast: true, ticks: 110, gravity: prefs[2], resistance: prefs[5])
      }
    }
    let s = screens.randomElement()!
    let x = s.minX + s.width * .random(in: 0.08...0.92)
    let y = s.minY + s.height * .random(in: 0.06...0.62)
    let v = Point((x < s.midX ? 1 : -1) * Float.random(in: 0.65...2), Float.random(in: 0.22...0.85))
    return Flight(
      start: Point(Float(x), Float(y)), velocity: v * prefs[1], dock: dock, fast: false,
      ticks: Int.random(in: 86...120), gravity: prefs[2], resistance: prefs[5])
  }
}

final class Scene {
  let device: MTLDevice
  let queue: MTLCommandQueue
  let pipeline: MTLComputePipelineState
  let texture: MTLTexture
  var layout: Panorama? {
    didSet {
      flights.removeAll()
      next = time
      untilFast = 0
    }
  }
  var prefs = Preferences()
  var time: Double = 0
  var next: Double = 1.8
  var untilFast = 0
  var flights = [Flight]()

  init() throws {
    guard let gpu = MTLCreateSystemDefaultDevice(), let commands = gpu.makeCommandQueue() else {
      throw NSError(domain: "Metal unavailable", code: 1)
    }
    device = gpu
    queue = commands
    let folder = Bundle.main.resourceURL!
    let code = try String(contentsOf: folder.appendingPathComponent("Sky.metal"), encoding: .utf8)
    let library = try gpu.makeLibrary(source: code, options: nil)
    pipeline = try gpu.makeComputePipelineState(function: library.makeFunction(name: "drawSky")!)
    let desc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .rgba8Unorm, width: 512, height: 632, mipmapped: false)
    desc.usage = .shaderRead
    let bytes = try Data(contentsOf: folder.appendingPathComponent("Sky.rgba"))
    guard bytes.count == 512 * 632 * 4, let sky = gpu.makeTexture(descriptor: desc) else {
      throw NSError(domain: "Sky texture unavailable", code: 2)
    }
    bytes.withUnsafeBytes {
      sky.replace(
        region: MTLRegionMake2D(0, 0, 512, 632), mipmapLevel: 0, withBytes: $0.baseAddress!,
        bytesPerRow: 2048)
    }
    texture = sky
  }

  func advance(_ dt: Double) {
    time += dt
    for i in flights.indices { flights[i].age += Float(dt * 25) }
    flights.removeAll { $0.age >= $0.duration + 44 }
    if time >= next && prefs[0] > 0 && flights.count < 5 {
      let world = layout ?? Panorama([CGRect(x: 0, y: 0, width: 340, height: 220)])
      let fast = untilFast == 0
      untilFast = fast ? Int.random(in: 1...3) : untilFast - 1
      flights.append(Flight.spawn(world, fast: fast, prefs: prefs))
      next = time + Double.random(in: 3.3...5.1) / Double(prefs[0])
    }
  }

  func render(_ target: MTLTexture, origin: CGPoint = .zero, drawable: CAMetalDrawable? = nil)
    -> MTLCommandBuffer
  {
    let cb = queue.makeCommandBuffer()!
    let encoder = cb.makeComputeCommandEncoder()!
    let w = Float(layout?.size.width ?? CGFloat(target.width))
    let h = Float(layout?.size.height ?? CGFloat(target.height))
    var params = [
      Vec(w, h, Float(time), Float(flights.count)),
      Vec(Float(origin.x), Float(origin.y), prefs[3], prefs[4]),
      layout?.anchor ?? Vec(floor(w / 2), floor(h / 2), 1, 1),
      Vec(prefs[6], prefs[7], Float(prefs.values[10]), Float(prefs.values[11])), prefs.tint(8),
      prefs.tint(9),
    ]
    // Each flight supplies a conservative bounding box and 45 trail points.
    for flight in flights {
      let index = params.count
      params.append(.zero)
      params.append(
        Vec(flight.age, flight.duration, flight.fast ? 1 : 0, flight.fast ? 1.08 : 0.85))
      var bounds = Vec(1000, 1000, -1000, -1000)
      for lag in 0...44 {
        let point = flight.sample(flight.age - Float(lag))
        params.append(point)
        bounds = Vec(
          min(bounds.x, point.x), min(bounds.y, point.y), max(bounds.z, point.x),
          max(bounds.w, point.y))
      }
      params[index] = bounds + Vec(-14, -14, 14, 14)
    }
    encoder.setComputePipelineState(pipeline)
    encoder.setTexture(texture, index: 0)
    encoder.setTexture(target, index: 1)
    params.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
    encoder.dispatchThreads(
      MTLSize(width: target.width, height: target.height, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    encoder.endEncoding()
    if let drawable { cb.present(drawable) }
    cb.commit()
    return cb
  }
}

// Round shared edges once in desktop coordinates. AppKit's Y axis points up.
struct Panorama {
  let slices: [CGRect]
  let size: CGSize
  let anchor: Vec
  init(_ frames: [CGRect]) {
    let bounds = frames.reduce(CGRect.null) { $0.union($1) }
    let scale =
      frames.count > 1
      ? 512 / max(bounds.width, bounds.height)
      : min(
        512 / max(bounds.width, bounds.height),
        max(340 / bounds.width, 210 / bounds.height))
    size = CGSize(width: round(bounds.width * scale), height: round(bounds.height * scale))
    slices = frames.map { f in
      let x = round((f.minX - bounds.minX) * scale)
      let y = round((bounds.maxY - f.maxY) * scale)
      return CGRect(
        x: x, y: y, width: max(1, round((f.maxX - bounds.minX) * scale) - x),
        height: max(1, round((bounds.maxY - f.minY) * scale) - y))
    }
    // Highest top edge wins. For a level row choose the rightmost display.
    let index = frames.indices.max { i, j in
      let a = frames[i]
      let b = frames[j]
      return a.maxY == b.maxY ? a.maxX < b.maxX : a.maxY < b.maxY
    }!
    let tile = slices[index]
    let ratio = frames[index].width / frames[index].height
    let nativeWidth = min(512, max(340, round(210 * ratio)))
    let nativeHeight = min(512, round(nativeWidth / ratio))
    anchor = Vec(
      Float(ceil(tile.midX)), Float(ceil(tile.midY)),
      Float(nativeWidth / tile.width), Float(nativeHeight / tile.height))
  }
}

func setStill() throws -> [URL] {
  let screens = NSScreen.screens
  guard !screens.isEmpty else { throw CocoaError(.featureUnsupported) }
  let scene = try Scene()
  if FileManager.default.fileExists(atPath: Preferences.file.path) {
    scene.prefs = try Preferences.parse(Data(contentsOf: Preferences.file))
  }
  let layout = Panorama(screens.map { $0.frame })
  scene.layout = layout
  scene.flights.removeAll()
  return try zip(screens, layout.slices).map { screen, slice in
    try autoreleasepool { try writeStill(scene, screen, slice) }
  }
}

func writeStill(_ scene: Scene, _ screen: NSScreen, _ slice: CGRect) throws -> URL {
  let size = slice.size
  let w = Int(size.width)
  let h = Int(size.height)
  let desc = MTLTextureDescriptor.texture2DDescriptor(
    pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
  desc.usage = .shaderWrite
  desc.storageMode = .shared
  guard let texture = scene.device.makeTexture(descriptor: desc) else {
    throw CocoaError(.featureUnsupported)
  }
  let cmd = scene.render(texture, origin: slice.origin)
  cmd.waitUntilCompleted()
  if let error = cmd.error { throw error }
  var pixels = [UInt32](repeating: 0, count: w * h)
  texture.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
  let bounds = screen.convertRectToBacking(screen.frame)
  let width = Int(bounds.width)
  let height = Int(bounds.height)
  guard
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: width * 4, bitsPerPixel: 32),
    let data = bitmap.bitmapData
  else { throw CocoaError(.fileWriteUnknown) }
  let output = UnsafeMutableRawPointer(data).assumingMemoryBound(to: UInt32.self)
  for y in 0..<height {
    let row = (2 * y + 1) * h / (2 * height) * w
    for x in 0..<width { output[y * width + x] = pixels[row + (2 * x + 1) * w / (2 * width)] }
  }
  guard let png = bitmap.representation(using: .png, properties: [:]) else {
    throw CocoaError(.fileWriteUnknown)
  }
  let folder = try FileManager.default.url(
    for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
  ).appendingPathComponent("Astra", isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let file = folder.appendingPathComponent(
    "Astra-Anchored-\(Int(slice.minX))-\(Int(slice.minY))-\(width)x\(height).png")
  try png.write(to: file, options: .atomic)
  try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [:])
  return file
}

final class Desktop: NSWindow {
  var exposed: Bool { isVisible && occlusionState.contains(.visible) }
  var draws = 0
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  let surface = CAMetalLayer()
  let slice: CGRect
  init(screen: NSScreen, scene: Scene, slice: CGRect) {
    self.slice = slice
    let frame = screen.frame
    super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    setFrame(frame, display: false)
    level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
    collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .canJoinAllApplications]
    hidesOnDeactivate = false
    ignoresMouseEvents = true
    hasShadow = false
    isOpaque = true
    backgroundColor = .black
    isReleasedWhenClosed = false
    let view = contentView!
    view.wantsLayer = true
    surface.device = scene.device
    surface.framebufferOnly = false
    surface.maximumDrawableCount = 2
    surface.magnificationFilter = .nearest
    surface.frame = view.bounds
    surface.drawableSize = slice.size
    view.layer!.addSublayer(surface)
    orderFrontRegardless()
  }
  func paint(_ scene: Scene) {
    if let frame = surface.nextDrawable() {
      _ = scene.render(frame.texture, origin: slice.origin, drawable: frame)
      draws += 1
    }
  }
}

final class Agent: NSObject, NSApplicationDelegate, NSMenuDelegate {
  var scene: Scene!
  var settings: Settings?
  var desktops: [Desktop] = []
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let menu = NSMenu()
  var timer: Timer?
  var previous = 0.0
  var paused = false
  var sleeping = false
  var locked = false
  var inactive = false
  var fps = 16
  var batterySaver = UserDefaults.standard.bool(forKey: "battery")
  var battery = false
  var frames = 0
  var reason: String {
    if paused { return "Paused" }
    if sleeping || locked || inactive { return "Display inactive" }
    if ProcessInfo.processInfo.isLowPowerModeEnabled { return "Low Power Mode" }
    if batterySaver && battery { return "On battery" }
    if !desktops.contains(where: { $0.exposed }) { return "Desktop covered" }
    return ""
  }
  func applicationDidFinishLaunching(_ note: Notification) {
    do { scene = try Scene() } catch {
      fail(error)
      NSApp.terminate(nil)
      return
    }
    item.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Astra")
    item.button?.toolTip = "Astra"
    menu.delegate = self
    item.menu = menu

    if !CommandLine.arguments.contains("--smoke") {
      do {
        try Preferences.prepare()
        configEnabled = true
        reloadConfig()
      } catch { fail(error) }
    }
    let saved = UserDefaults.standard.integer(forKey: "fps")
    if [12, 16, 20, 24].contains(saved) { fps = saved }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(refresh), name: NSWorkspace.activeSpaceDidChangeNotification,
      object: nil)
    let nc = NotificationCenter.default
    nc.addObserver(
      self, selector: #selector(refresh), name: NSWindow.didChangeOcclusionStateNotification,
      object: nil)
    nc.addObserver(
      self, selector: #selector(rebuild), name: NSApplication.didChangeScreenParametersNotification,
      object: nil)
    nc.addObserver(
      self, selector: #selector(refresh), name: .NSProcessInfoPowerStateDidChange, object: nil)
    for event in [
      NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
      NSWorkspace.sessionDidResignActiveNotification,
      NSWorkspace.sessionDidBecomeActiveNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(signal(_:)), name: event, object: nil)
    }
    for event in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
      DistributedNotificationCenter.default().addObserver(
        self, selector: #selector(signal(_:)), name: Notification.Name(event), object: nil)
    }
    if let source = IOPSNotificationCreateRunLoopSource(
      { _ in
        (NSApp.delegate as? Agent)?.power()
      }, nil)?.takeRetainedValue()
    {
      CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }
    power()
    rebuild()
    if CommandLine.arguments.contains("--settings") { configure() }
    if CommandLine.arguments.contains("--smoke") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.toggle() }
      DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
        print("Frames before pause:", self.frames, "timer stopped:", self.timer == nil)
        self.toggle()
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
        print(
          "Total:", self.frames, "state:", self.reason, "grid:",
          self.desktops.map { ($0.frame, $0.surface.drawableSize, $0.draws, $0.exposed) },
          "app active:", NSApp.isActive)
        NSApp.terminate(nil)
      }
    }
  }
  func power() {
    if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
      battery =
        IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String
        == kIOPSBatteryPowerValue
    }
    refresh()
  }
  @objc func signal(_ note: Notification) {
    switch note.name {
    case NSWorkspace.screensDidSleepNotification: sleeping = true
    case NSWorkspace.screensDidWakeNotification: sleeping = false
    case NSWorkspace.sessionDidResignActiveNotification: inactive = true
    case NSWorkspace.sessionDidBecomeActiveNotification: inactive = false
    default: locked = note.name.rawValue == "com.apple.screenIsLocked"
    }
    refresh()
  }
  @objc func rebuild() {
    let old = desktops
    let screens = NSScreen.screens
    guard !screens.isEmpty else {
      desktops = []
      for window in old { window.orderOut(nil) }
      refresh()
      return
    }
    let layout = Panorama(screens.map { $0.frame })
    scene.layout = layout
    desktops = zip(screens, layout.slices).map { Desktop(screen: $0, scene: scene, slice: $1) }
    for window in desktops { window.paint(scene) }
    for window in old { window.orderOut(nil) }
    refresh()
  }
  @objc func refresh() {
    guard reason.isEmpty else {
      timer?.invalidate()
      timer = nil
      return
    }
    guard timer == nil else { return }
    previous = CACurrentMediaTime()
    let clock = Timer(timeInterval: 1 / Double(fps), repeats: true) { [weak self] _ in
      guard let self else { return }
      let now = CACurrentMediaTime()
      self.scene.advance(min(0.15, now - self.previous))
      self.previous = now
      for window in self.desktops where window.exposed { window.paint(self.scene) }
      self.frames += 1
    }
    clock.tolerance = 0.005
    RunLoop.main.add(clock, forMode: .common)
    timer = clock
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func add(_ title: String, _ action: Selector?, _ checked: Bool = false) -> NSMenuItem {
      let row = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      row.target = self
      row.state = checked ? .on : .off
      return row
    }
    _ = add("Astra  ·  " + (reason.isEmpty ? "Playing" : reason), nil)
    add("Settings…", #selector(configure)).keyEquivalent = ","
    _ = add(paused ? "Resume Animation" : "Pause Animation", #selector(toggle))
    menu.addItem(.separator())
    _ = add("Frame Rate", nil)
    for rate in [12, 16, 20, 24] {
      add("\(rate) fps", #selector(change(_:)), fps == rate).tag = rate
    }
    menu.addItem(.separator())
    _ = add("Pause on Battery Power", #selector(saver), batterySaver)
    _ = add("Set Static Wallpaper on All Displays", #selector(still))
    _ = add("Open at Login", #selector(login), SMAppService.mainApp.status == .enabled)
    menu.addItem(.separator())
    _ = add("Open Configuration File…", #selector(openConfig))
    _ = add("Reload Configuration", #selector(reloadConfig))
    menu.addItem(.separator())
    _ = add("Menu Bar Visibility…", #selector(menuBarHelp))
    _ = add("Quit Astra", #selector(quit))
  }
  var configEnabled = false
  var pendingSave: Timer?
  var lastData: Data?
  func saveConfig(_ prefs: Preferences) {
    guard configEnabled else { return }
    pendingSave?.invalidate()
    let task = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
      guard let self else { return }
      self.pendingSave = nil
      do {
        let data = try prefs.json()
        guard try Data(contentsOf: Preferences.file) == self.lastData else {
          throw ConfigIssue(
            "The file changed on disk. Choose Reload Configuration before editing in Settings.")
        }
        try data.write(to: Preferences.file, options: .atomic)
        self.lastData = data
      } catch { self.fail(error) }
    }
    pendingSave = task
    RunLoop.main.add(task, forMode: .common)
  }
  func applicationWillTerminate(_ notification: Notification) {
    pendingSave?.fire()
    pendingSave?.invalidate()
  }
  @objc func openConfig() {
    pendingSave?.fire()
    pendingSave?.invalidate()
    NSWorkspace.shared.open(Preferences.file)
  }
  @objc func reloadConfig() {
    pendingSave?.fire()
    pendingSave?.invalidate()
    do {
      let data = try Data(contentsOf: Preferences.file)
      let prefs = try Preferences.parse(data)
      lastData = data
      scene.prefs = prefs
      scene.next = scene.time
      settings?.sync()
      for window in desktops where window.exposed { window.paint(scene) }
    } catch { fail(error) }
  }
  @objc func menuBarHelp() {
    let alert = NSAlert()
    alert.messageText = "Show or hide Astra in macOS"
    alert.informativeText =
      "In System Settings, open Menu Bar. Under Allow in the Menu Bar, turn Astra off or on. The wallpaper keeps running when the icon is hidden. Reopen Astra to access its settings."
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Apple Guide")
    if alert.runModal() == .alertSecondButtonReturn {
      NSWorkspace.shared.open(
        URL(
          string:
            "https://support.apple.com/guide/mac-help/change-menu-bar-settings-mchlad96d366/mac")!)
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    configure()
    return false
  }
  @objc func configure() {
    do {
      if settings == nil { settings = try Settings(self) }
      settings?.show()
    } catch { fail(error) }
  }
  @objc func still() {
    do { _ = try setStill() } catch { fail(error) }
  }
  @objc func toggle() {
    paused.toggle()
    refresh()
  }
  @objc func change(_ row: NSMenuItem) {
    fps = row.tag
    UserDefaults.standard.set(fps, forKey: "fps")
    timer?.invalidate()
    timer = nil
    refresh()
  }
  @objc func saver() {
    batterySaver.toggle()
    UserDefaults.standard.set(batterySaver, forKey: "battery")
    power()
  }
  @objc func login() {
    do {
      switch SMAppService.mainApp.status {
      case .enabled: try SMAppService.mainApp.unregister()
      case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
      default: try SMAppService.mainApp.register()
      }
    } catch { fail(error) }
  }
  func fail(_ error: Error) {
    let alert = NSAlert(error: error)
    alert.runModal()
  }
  @objc func quit() { NSApp.terminate(nil) }
}

if CommandLine.arguments.contains("--check-settings") {
  _ = NSApplication.shared
  let initial = try Preferences.parse(
    Data(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("config.example.json")))
  precondition(initial.values == Preferences(nil).values)
  let legacy = try Preferences.parse(Data(#"{"gas":"original"}"#.utf8))
  precondition(legacy.values == initial.values)
  let migrated = try legacy.json()
  precondition(String(decoding: migrated, as: UTF8.self).contains("nitrogen-rich-air"))
  for invalid in [#"{"gravity":true}"#, #"{"gas":"unknown"}"#, #"{"starColor":"bad"}"#] {
    precondition((try? Preferences.parse(Data(invalid.utf8))) == nil)
  }
  let suite = "Astra.tests." + UUID().uuidString
  let store = UserDefaults(suiteName: suite)!
  defer { store.removePersistentDomain(forName: suite) }
  let agent = Agent()
  agent.scene = try Scene()
  let panel = try Settings(agent, store: store)
  panel.show()
  for slider in panel.sliders {
    slider.doubleValue = slider.maxValue
    panel.edit(slider)
  }
  panel.frequency.selectedSegment = 2
  panel.realistic.state = .off
  panel.selection()
  let classic = try Preferences.parse(panel.preview.prefs.json())
  precondition(classic.values[11] == 0)
  panel.realistic.state = .on
  panel.gas.selectItem(at: 4)
  panel.selection()
  for well in panel.wells {
    well.color = .white
    panel.tint(well)
  }
  let roundTrip = try Preferences.parse(Preferences(store).json())
  precondition(roundTrip.values == Preferences.maximum)
  for _ in 0..<1200 {
    panel.preview.advance(0.0625)
    precondition(panel.preview.flights.count <= 5)
  }
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
  panel.frequency.selectedSegment = 0
  panel.selection()
  precondition(Preferences(store).values[0] == 50)
  panel.restore()
  precondition(Preferences(store).values == Preferences(nil).values)
  panel.window.close()
  precondition(panel.timer == nil)
  print("Settings passed")
} else if CommandLine.arguments.contains("--check-span")
  || CommandLine.arguments.contains("--render-loop")
{
  _ = NSApplication.shared
  let scene = try Scene()
  func pixels(_ rect: CGRect) -> [UInt32] {
    let w = Int(rect.width)
    let h = Int(rect.height)
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
    d.storageMode = .shared
    d.usage = .shaderWrite
    let t = scene.device.makeTexture(descriptor: d)!
    let cb = scene.render(t, origin: rect.origin)
    cb.waitUntilCompleted()
    precondition(cb.status == .completed)
    var a = [UInt32](repeating: 0, count: w * h)
    t.getBytes(&a, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    return a
  }
  if let index = CommandLine.arguments.firstIndex(of: "--render-loop") {
    guard CommandLine.arguments.count > index + 1 else {
      FileHandle.standardError.write(Data("Usage: Astra --render-loop preset.json\n".utf8))
      exit(64)
    }
    let path = CommandLine.arguments[index + 1]
    scene.prefs = try Preferences.parse(Data(contentsOf: URL(fileURLWithPath: path)))
    scene.layout = Panorama([CGRect(x: 0, y: 0, width: 420, height: 210)])
    let dock = Point(210, 205)
    let launches: [(Float, Flight)] = [
      (
        0,
        Flight(
          start: Point(-1, 28), velocity: Point(6.6, 0.64), dock: dock, fast: true, ticks: 110,
          gravity: scene.prefs[2], resistance: scene.prefs[5])
      ),
      (
        87,
        Flight(
          start: Point(349, 42), velocity: Point(-1.6, 0.6), dock: dock, fast: false, ticks: 101,
          gravity: scene.prefs[2], resistance: scene.prefs[5])
      ),
      (
        163,
        Flight(
          start: Point(395, -1), velocity: Point(-4.3, 3.8), dock: dock, fast: true, ticks: 110,
          gravity: scene.prefs[2], resistance: scene.prefs[5])
      ),
    ]
    // 240 ticks at 25 Hz. Wrap each object's entire history over the loop boundary.
    for i in 0...160 {
      let tick = Float(i % 160) * 1.5 + 17
      scene.time = 2.4 * (1 - cos(Double(i % 160) * 2 * Double.pi / 160))
      scene.flights = launches.compactMap { start, flight in
        var f = flight
        f.age = (tick + 240 - start).truncatingRemainder(dividingBy: 240)
        return f.age < f.duration + 44 ? f : nil
      }
      autoreleasepool {
        let image = pixels(CGRect(origin: .zero, size: scene.layout!.size))
        image.withUnsafeBytes { FileHandle.standardOutput.write(Data($0)) }
      }
    }
    exit(0)
  }
  let probe = Flight(
    start: Point(0, 30), velocity: Point(Flight.peak * 2, 0), dock: Point(170, 215), fast: true,
    ticks: 110)
  print(
    "Peak", Flight.peak, "new", probe.samples[0], "mid", probe.samples[45], "end",
    probe.samples[100])
  precondition(probe.samples[45].w > 0 && probe.samples[100].z < probe.samples[45].z)
  scene.layout = Panorama([CGRect(x: 0, y: 0, width: 340, height: 220)])
  for age: Float in [4, 35, 75] {
    scene.flights = [probe]
    scene.flights[0].age = age
    let frame = pixels(CGRect(x: 0, y: 0, width: 340, height: 220))
    let pos = probe.sample(age)
    let rgb = frame[Int(round(pos.y)) * 340 + Int(round(pos.x))]
    print("Head", age, rgb & 255, (rgb >> 8) & 255, (rgb >> 16) & 255)
  }
  let primary = CGRect(x: 0, y: 0, width: 1800, height: 1169)
  for frames in [
    NSScreen.screens.map { $0.frame },
    [primary, CGRect(x: -2200, y: -250, width: 2200, height: 1400)],
    [primary, CGRect(x: 1800, y: 0, width: 1800, height: 1169)], [primary],
  ] {
    let layout = Panorama(frames)
    scene.layout = layout
    print(layout.size, layout.slices, layout.anchor)
    for _ in 0..<90 {
      let full = pixels(CGRect(origin: .zero, size: layout.size))
      for slice in layout.slices {
        let part = pixels(slice)
        let w = Int(slice.width)
        for row in 0..<Int(slice.height) {
          let i = (row + Int(slice.minY)) * Int(layout.size.width) + Int(slice.minX)
          precondition(part[row * w..<(row + 1) * w].elementsEqual(full[i..<i + w]))
        }
      }
      scene.advance(0.1)
    }
  }
  print("All regions matched")
} else if CommandLine.arguments.contains("--enable-login")
  || CommandLine.arguments.contains("--login-status")
{
  _ = NSApplication.shared
  let service = SMAppService.mainApp
  if CommandLine.arguments.contains("--enable-login") && service.status != .enabled {
    do { try service.register() } catch { print(error) }
  }
  print(
    "Login enabled:", service.status == .enabled, "needs approval:",
    service.status == .requiresApproval, "status:", service.status.rawValue)
} else if CommandLine.arguments.contains("--set-still") {
  _ = NSApplication.shared
  print(try setStill().map { $0.path })
} else if CommandLine.arguments.contains("--test") {
  let scene = try Scene()
  let desc = MTLTextureDescriptor.texture2DDescriptor(
    pixelFormat: .rgba8Unorm, width: 340, height: 220, mipmapped: false)
  desc.usage = .shaderWrite
  desc.storageMode = .shared
  let texture = scene.device.makeTexture(descriptor: desc)!
  var total = 0.0
  for i in 0..<240 {
    autoreleasepool {
      let cb = scene.render(texture)
      cb.waitUntilCompleted()
      precondition(cb.status == .completed)
      total += cb.gpuEndTime - cb.gpuStartTime
      if i == 0 {
        var pixels = [UInt8](repeating: 0, count: 340 * 220 * 4)
        texture.getBytes(
          &pixels, bytesPerRow: 340 * 4, from: MTLRegionMake2D(0, 0, 340, 220), mipmapLevel: 0)
        FileHandle.standardOutput.write(Data(pixels))
      }
      scene.advance(0.25)
    }
  }
  FileHandle.standardError.write(Data("Mean GPU ms: \(total*1000/240)\n".utf8))
} else {
  let app = NSApplication.shared
  let agent = Agent()
  app.delegate = agent
  app.run()
}
