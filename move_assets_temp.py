import pathlib
import shutil

root = pathlib.Path(__file__).resolve().parent
for app in ("Android", "Windows"):
    images = root / app / "assets" / "images"
    gifs = root / app / "assets" / "gifs"
    sounds = root / app / "assets" / "sounds"
    gifs.mkdir(parents=True, exist_ok=True)
    sounds.mkdir(parents=True, exist_ok=True)
    for gif in sorted(images.glob("*.gif")):
        shutil.move(str(gif), str(gifs / gif.name))
    theme = root / app / "lib" / "core" / "theme.dart"
    text = theme.read_text(encoding="utf-8")
    text = text.replace("assets/images/", "assets/gifs/")
    text = text.replace("assets/gifs/logo.png", "assets/images/logo.png")
    text = text.replace(
        "assets/gifs/Security-Shield.png", "assets/images/Security-Shield.png"
    )
    text = text.replace(
        "assets/gifs/Security-Alert.png", "assets/images/Security-Alert.png"
    )
    theme.write_text(text, encoding="utf-8")
    pubspec = root / app / "pubspec.yaml"
    text = pubspec.read_text(encoding="utf-8")
    if "assets/gifs/" not in text:
        text = text.replace(
            "    - assets/images/\n", "    - assets/images/\n    - assets/gifs/\n"
        )
    pubspec.write_text(text, encoding="utf-8")
    print(
        app,
        "gifs",
        len(list(gifs.glob("*.gif"))),
        "images",
        len(list(images.glob("*"))),
        "sounds",
        len(list(sounds.glob("*"))),
    )
