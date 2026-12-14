# Settings read by dmgbuild on the release runner.
format = "UDZO"
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
icon = defines["icon"]
background = defines["background"]
window_rect = ((180, 160), (600, 320))
default_view = "icon-view"
show_toolbar = show_status_bar = show_sidebar = False
icon_size = 104
text_size = 14
icon_locations = {"BellSchedule.app": (145, 156), "Applications": (455, 156)}
