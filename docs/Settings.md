# Settings

[Back to Astra](../README.md) · [Browse example skies](Gallery.md)

Choose **Settings** from the sparkles menu. The preview has its own sky. Colors change immediately, while physics changes apply to new meteors. The galaxy stays on the highest display, choosing the rightmost one when their top edges align. Gravity pulls toward the bottom center of the main display.

Settings are saved to `~/Library/Application Support/Astra/config.json`. To edit manually choose **Open Configuration File**, save the file, then choose **Reload Configuration**. Invalid edits leave the running scene unchanged. See [config.example.json](../config.example.json) for the defaults.

After changing a theme or rearranging screens, choose **Set Static Wallpaper on All Displays** again to refresh the fallback images. Use System Settings → Wallpaper to select a different background later.

| Field | Values |
|---|---|
| starColor, galaxyColor | "original" or a quoted hex color like "#BA91FF" |
| gas | nitrogen-rich-air, neon, argon, hydrogen, oxygen (artistic meteor palettes) |
| entryFrequency | Low, Medium, High |
| entrySpeed | 0.5–1.5 |
| airResistance, gravity, galaxyBrightness | 0–2 |
| starBrightness, starDensity | 0–2.5 |
| starTwinkle | 0–3 |

Numeric settings are multipliers. 1 preserves the original behavior. New trajectories use updated physics at launch.

Realistic Stars is enabled by default. Set `realisticStars` to false for uniform theme colors. The mixed palette targets 51% theme, 22% blue, 18% white, 6% yellow and 3% red. Foreground density falls over the bright spiral. The last 120 texture rows store intensity, hue variation, core and density masks.

The Nitrogen-Rich Air trail palette draws on [blue and purple nitrogen emissions](https://clasp.engin.umich.edu/aurora/art-and-science/). The white entry flash and cooling sequence are stylized. Older files using `"gas": "original"` still load.
