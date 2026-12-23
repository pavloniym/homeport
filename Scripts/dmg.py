import os

app = os.path.abspath("dist/Homeport.app")
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/Homeport.icns")
background = os.path.join(defines["work"], "install.png")
format = "UDZO"
filesystem = "HFS+"
window_rect = ((190, 160), (600, 398))
icon_locations = {"Homeport.app": (150, 272), "Applications": (450, 272)}
icon_size = 108
text_size = 14
