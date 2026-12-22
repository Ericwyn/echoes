#!/usr/bin/env python3
"""Render the Linux launcher icon without changing the full-size tray icon."""

from pathlib import Path

import gi

gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf

ASSETS = Path(__file__).resolve().parent.parent / "assets"
SIZE = 192  # Match the hicolor directory in package_linux_deb.sh.
INSET = 6  # 2 px per side in a 64 px dock slot.


def main():
    side = SIZE - 2 * INSET
    artwork = GdkPixbuf.Pixbuf.new_from_file_at_size(str(ASSETS / "echo_icon.svg"), side, side)
    canvas = GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB, True, 8, SIZE, SIZE)
    canvas.fill(0)
    artwork.copy_area(0, 0, side, side, canvas, INSET, INSET)
    canvas.savev(str(ASSETS / "linux_app_icon.png"), "png", [], [])


if __name__ == "__main__":
    main()
