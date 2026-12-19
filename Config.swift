import Foundation

struct ConfigIssue: LocalizedError {
  let detail: String
  init(_ detail: String) { self.detail = detail }
  var errorDescription: String? { "Astra config.json — " + detail }
}

extension Preferences {
  static let folder = FileManager.default.urls(
    for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
      "Astra", isDirectory: true)
  static let file = folder.appendingPathComponent("config.json")
  static func prepare() throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: file.path) {
      try FileManager.default.copyItem(
        at: Bundle.main.resourceURL!.appendingPathComponent("config.example.json"), to: file)
    }
  }
  static func parse(_ data: Data) throws -> Preferences {
    let raw: Any
    do { raw = try JSONSerialization.jsonObject(with: data) } catch {
      throw ConfigIssue(
        (error as NSError).userInfo["NSDebugDescription"] as? String ?? "Invalid JSON")
    }
    guard var fields = raw as? [String: Any] else { throw ConfigIssue("Expected a JSON object") }
    func number(_ key: String, _ min: Float = 0, _ max: Float = 2) throws -> Float {
      guard let raw = fields.removeValue(forKey: key) else { return 1 }
      guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
        (min...max).contains(n.floatValue)
      else { throw ConfigIssue("\(key) must be a number from \(min) to \(max)") }
      return n.floatValue
    }
    func choice(_ key: String, _ options: [String], _ values: [Float]) throws -> Float {
      guard let raw = fields.removeValue(forKey: key) else { return values[0] }
      guard let s = raw as? String, let index = options.firstIndex(of: s.lowercased()) else {
        throw ConfigIssue("\(key) accepts " + options.joined(separator: ", "))
      }
      return values[index]
    }
    func color(_ key: String) throws -> Int {
      guard let raw = fields.removeValue(forKey: key) else { return -1 }
      if (raw as? String)?.lowercased() == "original" { return -1 }
      guard let s = raw as? String, s.count == 7, s.first == "#",
        s.dropFirst().allSatisfy({ $0.isHexDigit }), let c = Int(s.dropFirst(), radix: 16)
      else { throw ConfigIssue("\(key) accepts original or #RRGGBB") }
      return c
    }
    var p = Preferences(nil)
    for i in [1, 2, 3, 4, 5, 6, 7] {
      p.values[i] = Int(
        (try number(Self.fields[i], Float(Self.minimum[i]) / 100, Float(Self.maximum[i]) / 100)
          * 100).rounded())
    }
    p.values[8] = try color("starColor")
    p.values[9] = try color("galaxyColor")
    p.values[0] = Int(try choice("entryFrequency", ["medium", "low", "high"], [100, 50, 200]))
    p.values[10] = Int(try choice("gas", Self.gases + ["original"], [0, 1, 2, 3, 4, 0]))
    if let value = fields.removeValue(forKey: "realisticStars") {
      guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
        throw ConfigIssue("realisticStars must be true or false")
      }
      p.values[11] = flag.boolValue ? 1 : 0
    }
    if let key = fields.keys.sorted().first { throw ConfigIssue("Unknown setting " + key) }
    return p
  }
  static let fields = [
    "entryFrequency", "entrySpeed", "gravity", "galaxyBrightness", "starTwinkle", "airResistance",
    "starBrightness", "starDensity", "starColor", "galaxyColor", "gas",
  ]
  static let gases = ["nitrogen-rich-air", "neon", "argon", "hydrogen", "oxygen"]
  func json() throws -> Data {
    var dict: [String: Any] = [:]
    for i in 1...7 { dict[Self.fields[i]] = Double(values[i]) / 100 }
    for i in 8...9 {
      dict[Self.fields[i]] = values[i] < 0 ? "original" : String(format: "#%06X", values[i])
    }
    dict["entryFrequency"] = values[0] == 50 ? "Low" : (values[0] == 200 ? "High" : "Medium")
    dict["realisticStars"] = values[11] == 1
    dict["gas"] = Self.gases[values[10]]
    return try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
  }
}
