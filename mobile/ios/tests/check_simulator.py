"""Verify a fresh simulator session and collect only its synthetic previews."""

import json
from pathlib import Path
import plistlib
import shutil
import struct
import sys
import wave
from zipfile import ZipFile


def verify(root, output):
    info = plistlib.loads((root / "result.plist").read_bytes())
    assert info["voice"] == "yamato" and info["seconds"] > 0
    folder = root / info["folder"]
    assert folder.parent == root and folder.name.startswith("run-")
    data = (folder / "voice.safetensors").read_bytes()
    size = struct.unpack_from("<Q", data)[0]
    header = json.loads(data[8:8 + size])
    assert header["__metadata__"]["voice"] == "yamato"
    assert any("lora_B" in key for key in header) and len(data) > 8 + size
    with ZipFile(folder / "chibi-voice.zip") as archive:
        assert archive.testzip() is None
        assert set(archive.namelist()) == {"config.json", "model.safetensors", "LICENSE"}
        assert archive.getinfo("model.safetensors").file_size > 0
    previews = [folder / name for name in ("before.wav", "after.wav")]
    pcm = []
    for path in previews:
        with wave.open(str(path)) as audio:
            assert audio.getparams()[:3] == (1, 2, 24000)
            pcm.append(audio.readframes(audio.getnframes()))
            assert any(pcm[-1])
    assert pcm[0] != pcm[1]
    output.mkdir(exist_ok=True)
    for path in previews:
        shutil.copyfile(path, output / path.name)
    report = {"voice": info["voice"], "seconds": info["seconds"], "adapter_bytes": len(data)}
    print(report)
    (output / "result.json").write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    verify(Path(sys.argv[1]), Path(sys.argv[2]))
