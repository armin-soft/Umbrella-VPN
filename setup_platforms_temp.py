import os
from PIL import Image
for proj in ("Linux", "MacOS"):
    for name, target in (("lib", "../Windows/lib"), ("assets", "../Windows/assets")):
        path = os.path.join(proj, name)
        if os.path.islink(path) or os.path.exists(path):
            if os.path.islink(path):
                os.unlink(path)
            else:
                continue
        os.symlink(target, path)
src = "Android/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png"
img = Image.open(src).convert("RGBA")
os.makedirs("BrowserExtension/icons", exist_ok=True)
for size in (16, 32, 48, 96, 128):
    img.resize((size, size), Image.LANCZOS).save(f"BrowserExtension/icons/icon{size}.png")
mac = "MacOS/macos/Runner/Assets.xcassets/AppIcon.appiconset"
os.makedirs(mac, exist_ok=True)
logo = Image.open("Windows/assets/images/logo.png").convert("RGBA")
for size in (16, 32, 64, 128, 256, 512, 1024):
    logo.resize((size, size), Image.LANCZOS).save(f"{mac}/app_icon_{size}.png")
print("platform links and icons ready")
