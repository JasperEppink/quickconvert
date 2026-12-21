# The DMG window, for dmgbuild (build.sh makes build/dmg-template.dmg with it):
#   dmgbuild -s dmg-settings.py -D app=<QuickConvert.app> -D size=<size, e.g. 120M>
#            -D background=<background.png> QuickConvert <out.dmg>
# sign-and-pack.sh later makes it writable, swaps in the signed app and compresses it again.
# The places match make-dmg-background.swift, which draws the arrow between them.
import os.path

app = defines["app"]  # noqa: F821 (dmgbuild provides `defines`)
name = os.path.basename(app)

format = "UDZO"
size = defines["size"]  # noqa: F821
shrink = False  # keep the room: the signed app is a little larger
files = [app]
symlinks = {"Applications": "/Applications"}
background = defines["background"]  # noqa: F821; background@2x.png next to it is used too

window_rect = ((200, 200), (560, 340))
default_view = "icon-view"
icon_size = 128
text_size = 13
icon_locations = {name: (150, 150), "Applications": (410, 150)}

show_status_bar = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_tab_view = False
