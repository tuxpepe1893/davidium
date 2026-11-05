# Davidium app icon

Chromium's three blue segments surround a white eagle with an open pale-blue beak.
The eagle is original, editable vector artwork. Its centered silhouette, flat
fills and blue-and-white palette match the surrounding Chromium artwork.
The open beak and single blue eye stay distinct without heavy outlines. All exports have transparent corners.

![Platform and small-size preview](preview.png)

## Files

| Platform | Asset |
| --- | --- |
| Universal | `source/davidium.svg`, `universal/davidium-{size}.png` (16–1024 px) |
| macOS | `macos/davidium.icns`, `macos/davidium.iconset/`, `macos/davidium.png`, `macos/davidium.svg` |
| Windows | `windows/davidium.ico` (16, 20, 24, 32, 40, 48, 64, 128, 256 px) |
| GNOME and KDE | `linux/hicolor/{size}x{size}/apps/davidium.png`, `linux/hicolor/scalable/apps/davidium.svg` |

macOS uses the same emblem inset into a navy rounded-square plate. Windows and
Linux use the circular emblem directly. GNOME and KDE share the hicolor icon
theme, so they use the same installed files.

## Regenerate or verify

Install Python 3, Pillow (`python3 -m pip install Pillow`), and librsvg
(`brew install librsvg` on macOS, or your distribution's librsvg tools package).
From the repository root:

```sh
python3 utils/generate_app_icons.py
python3 utils/generate_app_icons.py --verify
```

The generator runs locally without an image-generation service or network calls.
It rasterizes the SVG separately at each PNG/ICO size and produces the ICNS,
macOS iconset and preview. It is a deterministic vector drawing, with no AI
image-generation prompt. Design brief: “Chromium's blue three-part emblem with
a white eagle in profile, pale-blue beak open in a fierce cry; centered, flat and unoutlined; clear at small sizes.”

## Packaging

This repository contains the ungoogled-chromium patch/tooling layer, rather than
a Chromium source tree or desktop packaging project. These are ready-to-use
assets; adding them does not itself change an existing browser binary.

- **macOS:** include `davidium.icns` in the application bundle's
  `Contents/Resources` and use `davidium.icns` for `CFBundleIconFile` in
  `Contents/Info.plist` before signing. Asset-catalog-based builds can import the
  supplied iconset. Chromium versions with compiled `Assets.car` or Icon Composer
  assets also need their build's catalog regenerated; replacing an ICNS alone
  does not replace those catalogs.
- **Windows:** use `windows/davidium.ico` as the executable and installer icon
  resource. In an unpacked Chromium source tree, the executable's usual input is
  `chrome/app/theme/chromium/win/chromium.ico`.
- **GNOME/KDE:** merge the contents of `linux/hicolor/` into
  `$prefix/share/icons/hicolor/` (or `~/.local/share/icons/hicolor/` for a user
  installation). Set `Icon=davidium` in the browser's `.desktop` entry. Keep the
  packaging project's existing launcher command and application identifiers.
- **Chromium UI resources:** use the matching universal PNG sizes for the
  source tree's `chrome/app/theme/chromium/product_logo_*.png` and
  `default_{100,200,300}_percent/chromium/product_logo_*.png` inputs, accounting
  for the scale factor (e.g. the 200% `product_logo_16.png` takes the 32 px PNG).
  Use the master SVG for `chrome/app/theme/chromium/product_logo.svg`.

No browser rebuild or installed-system icon-cache qualification was performed.
The included verification checks SVG parsing, PNG dimensions/transparency,
all nine ICO frame sizes, and decoding of every ICNS representation.

## Attribution

The blue ring geometry and palette derive from the Chromium Authors'
[product_logo.svg](https://chromium.googlesource.com/chromium/src/+/main/chrome/app/theme/chromium/product_logo.svg).
See [NOTICE](NOTICE) and [LICENSE.chromium](LICENSE.chromium).
