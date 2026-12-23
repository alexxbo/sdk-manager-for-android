#!/usr/bin/env python3
"""Writes Sources/AndroidManagerCore/DeviceTable.swift from Google's command-line tools 24.0.

    JAVA_HOME=<JDK 17> scripts/device-table.py <sdk>

<sdk> is only read: it needs cmdline-tools/latest, the emulator and a system image. avdmanager runs from a copy of the
tools inside a temporary SDK that holds that image's description alone, and writes its AVDs into a temporary folder.

The checksums of each frame come from Google's repository, at the commit the app downloads from.
"""
import hashlib, io, os, pathlib, shutil, subprocess, sys, tarfile, tempfile, urllib.request, zipfile
import xml.etree.ElementTree as ET

TOOLS_VERSION = "24.0"
FRAMES_COMMIT = "48a8e307793de4fe65f374f42bb9546def546f82"
FRAMES_URL = f"https://android.googlesource.com/platform/tools/adt/idea/+archive/{FRAMES_COMMIT}/artwork/resources/device-art-resources/"
# The order the form shows them in. The XML's own deprecation marks do not match avdmanager's list, so the ids are named.
FAMILIES = {
    "phone": "pixel_10 pixel_10_pro pixel_10_pro_xl pixel_10a pixel_9 pixel_9_pro pixel_9_pro_xl pixel_9a pixel_8 "
             "pixel_8_pro pixel_8a pixel_7 pixel_7_pro pixel_7a pixel_6 pixel_6_pro pixel_6a pixel_5 pixel_4 pixel_4_xl "
             "pixel_4a medium_phone small_phone resizable",
    "tablet": "pixel_tablet medium_tablet small_tablet",
    "foldable": "pixel_10_pro_fold pixel_9_pro_fold pixel_fold foldable_4_3 foldable_1_1",
}
def definitions(jar):
    out = {}
    with zipfile.ZipFile(jar) as z:
        for name in ("devices", "nexus"):
            root = ET.parse(io.BytesIO(z.read(f"com/android/sdklib/devices/{name}.xml"))).getroot()
            ns = {"d": root.tag[1:].split("}")[0]}
            for d in root.findall("d:device", ns):
                def text(path, d=d):
                    e = d.find(path, ns)
                    return e.text.strip() if e is not None and e.text else ""
                state = next(s.get("name") for s in d.findall("d:state", ns) if s.get("default") == "true")
                screen = "d:hardware/d:screen/"
                out[text("d:id")] = dict(
                    name=text("d:name").replace(" (Experimental)", "").replace(" inner display", ""),
                    diagonal=float(text(screen + "d:diagonal-length")),
                    width=int(text(screen + "d:dimensions/d:x-dimension")),
                    height=int(text(screen + "d:dimensions/d:y-dimension")),
                    api=text("d:software/d:api-level").split("-")[0],
                    skin=text("d:hardware/d:skin"),
                    orientation=state.lower())
    return out


def frame(skin):
    """Every file of the skin's folder with its SHA-256, and their total size. The archive is only read, never unpacked."""
    with urllib.request.urlopen(f"{FRAMES_URL}{skin}.tar.gz", timeout=60) as r:
        data = r.read()
    hashes, size = {}, 0
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as t:
        for m in t.getmembers():
            if m.isdir():
                continue
            if not m.isfile():
                sys.exit(f"{skin}: {m.name} is not a plain file")
            content = t.extractfile(m).read()
            hashes[m.name] = hashlib.sha256(content).hexdigest()
            size += len(content)
    return hashes, size


def ini(path):
    return dict(line.split("=", 1) for line in path.read_text().splitlines() if "=" in line)


def normalized(value):
    # avdmanager writes "2G" and "228M" where the Android CLI writes plain megabytes.
    number, unit = value.replace(" ", "").removesuffix("B")[:-1], value.replace(" ", "").removesuffix("B")[-1:]
    if number.isdigit() and unit in ("M", "G"):
        return str(int(number) * (1024 if unit == "G" else 1))
    return value


def configs(source, work, ids):
    sdk = work / "sdk"
    shutil.copytree(source / "cmdline-tools/latest", sdk / "cmdline-tools/latest", symlinks=True)
    # avdmanager takes any device with any image, whose keys are the same for all of them. It reads the image's
    # package.xml and refuses an empty system.img.
    installed = sorted(source.glob("system-images/*/*/*/package.xml"))
    if not installed:
        sys.exit(f"{source} has no system image")
    image = installed[-1].parent.relative_to(source)
    (sdk / image).mkdir(parents=True)
    shutil.copy(installed[-1], sdk / image)
    (sdk / image / "system.img").write_bytes(b"x")
    # avdmanager refuses to create anything without an emulator, whose property list supplies the defaults it writes.
    for f in ("emulator/package.xml", "emulator/lib/hardware-properties.ini"):
        (sdk / f).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(source / f, sdk / f)
    env = {**os.environ, "HOME": str(work), "ANDROID_AVD_HOME": str(work / "avd"), "ANDROID_USER_HOME": str(work / "user"),
           "ANDROID_SDK_ROOT": str(sdk), "ANDROID_HOME": str(sdk)}
    (work / "avd").mkdir()
    out = {}
    for i in ids:
        r = subprocess.run([sdk / "cmdline-tools/latest/bin/avdmanager", "create", "avd", "-n", i, "-d", i,
                        "-k", ";".join(image.parts)], input="no\n", env=env, text=True, capture_output=True)
        if r.returncode:
            sys.exit(f"avdmanager could not create {i}: {r.stderr.strip() or r.stdout.strip()}")
        out[i] = ini(work / "avd" / f"{i}.avd/config.ini")
    return out


def swift(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    source = pathlib.Path(sys.argv[1])
    tools = source / "cmdline-tools/latest"
    if f"Pkg.Revision={TOOLS_VERSION}" not in (tools / "source.properties").read_text():
        sys.exit(f"{tools} is not version {TOOLS_VERSION}")
    ids = [i for family in FAMILIES.values() for i in family.split()]
    info = definitions(tools / "lib/sdklib/tools.sdklib.jar")
    with tempfile.TemporaryDirectory() as work:
        made = configs(source, pathlib.Path(work), ids)
    # A device key is one whose value differs between these devices; the rest come from the Android CLI's own config.
    varying = sorted(k for k in set().union(*made.values())
                     if len({normalized(c.get(k, "-")) for c in made.values()}) > 1 and k not in ("avd.id", "avd.name"))
    lines = [
        f"// Generated by scripts/device-table.py from command-line tools {TOOLS_VERSION}. Do not edit.",
        "",
        "extension DeviceFrames {",
        "    /// The commit of Google's platform/tools/adt/idea that the table's frame checksums come from.",
        f"    static let commit = {swift(FRAMES_COMMIT)}",
        "}",
        "",
        "extension DeviceModel {",
        "    public static let table: [DeviceModel] = [",
    ]
    for family, names in FAMILIES.items():
        for i in names.split():
            d = info[i]
            keys = {k: normalized(made[i][k]) for k in varying if k in made[i]}
            # Android Studio starts a device in its definition's default state; avdmanager writes portrait for all.
            keys["hw.initialOrientation"] = {"port": "portrait", "land": "landscape"}.get(d["orientation"], d["orientation"])
            pairs = ", ".join(f"{swift(k)}: {swift(v)}" for k, v in sorted(keys.items()))
            skin = swift(d["skin"]) if d["skin"] else "nil"
            hashes, size = frame(d["skin"]) if d["skin"] else ({}, 0)
            files = ", ".join(f"{swift(k)}: {swift(v)}" for k, v in sorted(hashes.items())) or ":"
            lines.append(
                f"        DeviceModel(id: {swift(i)}, name: {swift(d['name'])}, family: .{family}, diagonal: {d['diagonal']}, "
                f"width: {d['width']}, height: {d['height']}, minimumAPI: {swift(d['api'])}, skin: {skin},\n"
                f"                    frameBytes: {size}, frameFiles: [{files}],\n"
                f"                    keys: [{pairs}]),")
    lines += ["    ]", "}", ""]
    target = pathlib.Path(__file__).resolve().parent.parent / "Sources/AndroidManagerCore/DeviceTable.swift"
    target.write_text("\n".join(lines))
    print(f"{len(ids)} devices, {len(varying)} device keys: {' '.join(varying)}")


if __name__ == "__main__":
    main()
