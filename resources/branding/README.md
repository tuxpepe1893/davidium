# Davidium app icon

Chromium's three blue segments surround a white eagle with an open pale-blue beak.
The eagle is original, editable vector artwork. Its centered silhouette, flat
fills and blue-and-white palette match the surrounding Chromium artwork.
The open beak and single blue eye stay distinct without heavy outlines. All exports have transparent corners.

![Platform and small-size preview](preview.png)

## Files

| Platform | Asset |
| --- | --- |
| Source | `source/davidium.svg` |
| Linux (GNOME, KDE, window icons) | `linux/hicolor/{size}x{size}/apps/davidium.png` (16–1024 px), `linux/hicolor/scalable/apps/davidium.svg` |

davidium is built for Linux only. GNOME and KDE share the hicolor icon theme,
so they use the same installed files.

## Regenerate or verify

Install Python 3, Pillow (`python3 -m pip install Pillow`), and librsvg
(your distribution's librsvg tools package).
From the repository root:

```sh
python3 utils/generate_app_icons.py
python3 utils/generate_app_icons.py --verify
```

The generator runs locally without an image-generation service or network calls.
It rasterizes the SVG separately at each PNG size and produces the preview. It is a deterministic vector drawing, with no AI
image-generation prompt. Design brief: “Chromium's blue three-part emblem with
a white eagle in profile, pale-blue beak open in a fierce cry; centered, flat and unoutlined; clear at small sizes.”

## Packaging

The Linux build uses these files itself. `docker/build/apply_branding.py`, which `docker/build/build.sh` runs after the patches, copies the `linux/hicolor` PNG sizes over Chromium's `product_logo_<size>.png` files in the source tree. `build.sh` also puts `linux/hicolor` into `share/icons` of the build output, and the Flatpak installs those icons under its own application ID. The notes below are for anyone who packages them another way.

- **GNOME/KDE:** merge the contents of `linux/hicolor/` into
  `$prefix/share/icons/hicolor/` (or `~/.local/share/icons/hicolor/` for a user
  installation). Set `Icon=davidium` in the browser's `.desktop` entry. Keep the
  packaging project's existing launcher command and application identifiers.
- **Chromium UI resources:** use the matching `linux/hicolor` PNG sizes for the
  source tree's `chrome/app/theme/chromium/product_logo_*.png` and
  `default_{100,200,300}_percent/chromium/product_logo_*.png` inputs, accounting
  for the scale factor (e.g. the 200% `product_logo_16.png` takes the 32 px PNG).
  Use the master SVG for `chrome/app/theme/chromium/product_logo.svg`.

The included verification checks SVG parsing and PNG dimensions and
transparency. It does not check how an icon looks in an installed system.

## Attribution

The blue ring geometry and palette derive from the Chromium Authors'
[product_logo.svg](https://chromium.googlesource.com/chromium/src/+/main/chrome/app/theme/chromium/product_logo.svg).
See [NOTICE](NOTICE) and [LICENSE.chromium](LICENSE.chromium).
