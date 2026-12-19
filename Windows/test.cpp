#include "Scene.hpp"
#include <cassert>
#include <fstream>
#include <iostream>
using namespace astra;
int main() {
  Scene s;
  s.rng.seed(234);
  s.layout({{0, 0, 1800, 1169}, {-867, -1440, 3440, 1440}});
  assert(s.width == 512 && s.height == 388 && s.slices[0].y == s.slices[1].h &&
         s.anchor.x == 256);
  s.layout({{0, 0, 1920, 1080}, {1920, 0, 1920, 1080}});
  assert(s.anchor.x == 384 && s.slices[1].x == s.slices[0].w);
  s.layout({{0, 0, 1920, 1080}});
  assert(s.width == 373 && s.height == 210);
  Flight f({0, 30, 7.088208f, 0}, {170, 215}, true, 110, s.cfg);
  assert(std::abs(f.samples[45].x - 127.82645) < .001 &&
         std::abs(f.samples[100].y - 106.79342) < .001);
  for (auto path : {"../config.example.json", "../docs/violet.json",
                    "../docs/lagoon.json", "../docs/ember.json"}) {
    std::ifstream file(path);
    s.cfg = Config::parse(nlohmann::json::parse(file));
    s.cfg.frequency = 2;
    for (int i = 0; i < 10000; i++) {
      Frame a = s.tick(.0625f);
      assert(s.flights.size() <= 5);
      for (auto v : a)
        assert(std::isfinite(v.x + v.y + v.z + v.w));
    }
  }
  std::cout << "Layouts, physics, presets and 40,000 frames passed\n";
}
