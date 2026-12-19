#include <cstdio>
#pragma once
#include "json.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

namespace astra {
using std::max;
using std::min;
struct Vec {
  float x = 0, y = 0, z = 0, w = 0;
};
using Frame = std::array<Vec, 241>;
struct Rect {
  int x, y, w, h;
  bool contains(float a, float b) const {
    return a >= x && a < x + w && b >= y && b < y + h;
  }
};
struct Config {
  float speed = 1, gravity = 1, drag = 1, frequency = 1;
  Vec effects{0, 0, 1, 1}, stars{1, 1, 0, 1}, starTint, galaxyTint;
  static Config parse(const nlohmann::json &j) {
    if (!j.is_object())
      throw std::runtime_error("Expected a JSON object");
    Config c;
    auto number = [&](const char *k, float high, float low = 0.f) {
      float f = j.value(k, 1.f);
      if (f < low || f > high)
        throw std::runtime_error(std::string(k) +
                                 " is outside its supported range");
      return f;
    };
    auto key = [&](const char *k, const char *def) {
      auto s = j.value(k, std::string(def));
      for (char &v : s)
        v = char(std::tolower((unsigned char)v));
      return s;
    };
    auto tint = [&](const char *k) -> Vec {
      auto s = key(k, "original");
      if (s == "original")
        return {};
      if (s.size() != 7 || s[0] != '#' ||
          s.find_first_not_of("0123456789abcdef", 1) != std::string::npos)
        throw std::runtime_error(std::string(k) +
                                 " requires #RRGGBB or original");
      int rgb = std::stoi(s.substr(1), nullptr, 16);
      return {(rgb >> 16) / 255.f, ((rgb >> 8) & 255) / 255.f,
              (rgb & 255) / 255.f, 1};
    };
    c.speed = number("entrySpeed", 1.5f, .5f);
    c.gravity = number("gravity", 2);
    c.drag = number("airResistance", 2);
    auto rate = key("entryFrequency", "medium");
    if (rate == "high")
      c.frequency = 2;
    else if (rate == "low")
      c.frequency = .5f;
    else if (rate != "medium")
      throw std::runtime_error("Invalid entryFrequency");
    c.effects = {0, 0, number("galaxyBrightness", 2), number("starTwinkle", 3)};
    std::vector<std::string> gases = {"nitrogen-rich-air", "neon", "argon",
                                      "hydrogen", "oxygen"};
    auto gas = key("gas", "nitrogen-rich-air");
    auto it = std::find(gases.begin(), gases.end(),
                        gas == "original" ? gases.front() : gas);
    if (it == gases.end())
      throw std::runtime_error("Invalid gas");
    c.stars = {number("starBrightness", 2.5), number("starDensity", 2.5),
               float(it - gases.begin()),
               float(j.value("realisticStars", true))};
    c.starTint = tint("starColor");
    c.galaxyTint = tint("galaxyColor");
    return c;
  }
};
static float &slider(Config &c, int i) {
  float *v[] = {&c.speed,   &c.drag,      &c.gravity,  &c.stars.x,
                &c.stars.y, &c.effects.w, &c.effects.z};
  return *v[i];
}
inline nlohmann::json encode(Config c) {
  auto hex = [](Vec v) -> std::string {
    if (!v.w)
      return "original";
    char buf[8];
    std::snprintf(
        buf, sizeof(buf), "#%02X%02X%02X", unsigned(std::lround(v.x * 255)),
        unsigned(std::lround(v.y * 255)), unsigned(std::lround(v.z * 255)));
    return buf;
  };
  const char *gases[] = {"nitrogen-rich-air", "neon", "argon", "hydrogen",
                         "oxygen"};
  nlohmann::json j = {{"starColor", hex(c.starTint)},
                      {"galaxyColor", hex(c.galaxyTint)},
                      {"gas", gases[int(c.stars.z)]},
                      {"entryFrequency", c.frequency == 1  ? "Medium"
                                         : c.frequency < 1 ? "Low"
                                                           : "High"},
                      {"realisticStars", bool(c.stars.w)}};
  const char *fields[] = {"entrySpeed",      "airResistance", "gravity",
                          "starBrightness",  "starDensity",   "starTwinkle",
                          "galaxyBrightness"};
  for (int i = 0; i < 7; i++)
    j[fields[i]] = round(slider(c, i) * 100) / 100.;
  return j;
}
struct Flight {
  bool fast;
  float age = 0;
  int duration;
  std::array<Vec, 121> samples{};
  Flight(Vec v, Vec dock, bool rapid, int length, const Config &c)
      : fast(rapid), duration(length) {
    for (int i = 0; i <= length; i++) {
      samples[i] = v;
      for (int step = 0; step < 4; step++) {
        float dx = dock.x - v.x, dy = dock.y - v.y;
        float pull = (fast ? .034f : .019f) / max(30.f, std::hypot(dx, dy));
        float drag =
            c.drag * (fast ? .029f + .006f * std::hypot(v.z, v.w) : .022f);
        float ax = (dx * pull * c.gravity - v.z * drag) * .25f;
        float ay = ((dy * pull + .008f) * c.gravity - v.w * drag) * .25f;
        v.x += (v.z + .5f * ax) * .25f;
        v.y += (v.w + .5f * ay) * .25f;
        v.z += ax;
        v.w += ay;
      }
    }
  }
  void pack(Vec *out) const {
    Vec b{1000, 1000, -1000, -1000};
    out[1] = {age, float(duration), float(fast), fast ? 1.08f : .85f};
    for (int k = 0; k <= 44; k++) {
      float t = std::clamp(age - k, 0.f, float(duration));
      int i = min(int(t), duration - 1);
      Vec a = samples[i], z = samples[i + 1];
      float f = t - i;
      Vec v{a.x + (z.x - a.x) * f, a.y + (z.y - a.y) * f, a.z + (z.z - a.z) * f,
            a.w + (z.w - a.w) * f};
      out[k + 2] = v;
      b = {min(b.x, v.x - 14), min(b.y, v.y - 14), max(b.z, v.x + 14),
           max(b.w, v.y + 14)};
    }
    out[0] = b;
  }
};
struct Scene {
  Config cfg;
  int width = 0, height = 0, untilFast = 0;
  Vec anchor{}, dock{};
  std::vector<Rect> slices;
  std::vector<Flight> flights;
  std::mt19937 rng{std::random_device{}()};
  float time = 0, next = 0;
  float rnd(float a, float b) {
    return std::uniform_real_distribution<float>(a, b)(rng);
  }
  void layout(const std::vector<Rect> &monitors) {
    // Primary first. Windows virtual desktop coordinates grow downward.
    Rect top = monitors.at(0);
    int left = top.x, right = top.x + top.w, up = top.y, bottom = top.y + top.h;
    size_t chosen = 0;
    for (size_t i = 0; i < monitors.size(); i++) {
      auto r = monitors[i];
      left = min(left, r.x);
      right = max(right, r.x + r.w);
      up = min(up, r.y);
      bottom = max(bottom, r.y + r.h);
      if (r.y < top.y || (r.y == top.y && r.x + r.w > top.x + top.w)) {
        top = r;
        chosen = i;
      }
    }
    int W = right - left, H = bottom - up;
    float scale = 512.f / max(W, H);
    if (monitors.size() == 1)
      scale = min(scale, max(340.f / W, 210.f / H));
    auto grid = [&](int n) { return int(std::round(n * scale)); };
    width = grid(W);
    height = grid(H);
    slices.clear();
    for (auto r : monitors) {
      int x = grid(r.x - left), y = grid(r.y - up);
      slices.push_back({x, y, max(1, grid(r.x + r.w - left) - x),
                        max(1, grid(r.y + r.h - up) - y)});
    }
    auto s = slices[chosen], m = slices.front();
    float ratio = float(top.w) / top.h;
    float w = std::clamp(std::round(210 * ratio), 340.f, 512.f);
    anchor = {s.x + std::ceil(s.w * .5f), s.y + std::ceil(s.h * .5f), w / s.w,
              min(512.f, std::round(w / ratio)) / s.h};
    dock = {m.x + m.w * .5f, float(m.y + m.h - 5)};
    flights.clear();
    next = time;
  }
  void spawn() {
    bool fast = untilFast == 0;
    untilFast = fast ? int(1 + rng() % 3) : untilFast - 1;
    if (fast)
      for (int i = 0; i < 64; i++) {
        auto s = slices[rng() % slices.size()];
        int side = int(rng() % 3) - 1;
        float x = side ? (side < 0 ? s.x - .5f : s.x + s.w + .5f)
                       : s.x + s.w * rnd(.1f, .9f);
        float y = side ? s.y + s.h * rnd(.06f, .46f) : s.y - .5f;
        if (std::any_of(slices.begin(), slices.end(),
                        [&](Rect r) { return r.contains(x, y); }))
          continue;
        float angle = side ? rnd(.06f, .32f) : rnd(.76f, 1.25f);
        float speed = 3.544104f * (rng() % 4 ? rnd(1.28f, 2) : 2) * cfg.speed;
        int sign = side ? -side : (x < s.x + s.w * .5f ? 1 : -1);
        flights.emplace_back(
            Vec{x, y, sign * std::cos(angle) * speed, std::sin(angle) * speed},
            dock, true, 110, cfg);
        return;
      }
    auto s = slices[rng() % slices.size()];
    float x = rnd(.08f, .92f);
    flights.emplace_back(Vec{s.x + s.w * x, s.y + s.h * rnd(.06f, .62f),
                             (x < .5f ? 1 : -1) * rnd(.65f, 2) * cfg.speed,
                             rnd(.22f, .85f) * cfg.speed},
                         dock, false, 86 + rng() % 35, cfg);
  }
  Frame tick(float dt) {
    time += dt;
    for (auto &f : flights)
      f.age += dt * 25;
    flights.erase(
        std::remove_if(flights.begin(), flights.end(),
                       [](auto &f) { return f.age >= f.duration + 44; }),
        flights.end());
    if (time >= next && flights.size() < 5) {
      spawn();
      next = time + rnd(3.3f, 5.1f) / cfg.frequency;
    }
    Frame out{};
    out[0] = {float(width), float(height), time, float(flights.size())};
    out[1] = cfg.effects;
    out[2] = anchor;
    out[3] = cfg.stars;
    out[4] = cfg.starTint;
    out[5] = cfg.galaxyTint;
    for (size_t i = 0; i < flights.size(); i++)
      flights[i].pack(out.data() + 6 + 47 * i);
    return out;
  }
};
} // namespace astra
