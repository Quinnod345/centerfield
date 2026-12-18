"""Read the original Aachen AIR 1.4 archive for the offline room check.

Requires NumPy and SciPy. Nothing in this archive ships with CenterField.
The archive is the only source of input and is verified before parsing.
"""
import hashlib
import io
import re
import sys
from collections import defaultdict
from pathlib import Path
from zipfile import ZipFile

import numpy as np
from scipy.io import loadmat


def prepare(source, folder):
    checksum = hashlib.sha256()
    with source.open("rb") as handle:
        for block in iter(lambda: handle.read(1048576), b""):
            checksum.update(block)
    if checksum.hexdigest() != "4baa3a0ea31dc72647ff61f53b0bf0b962876de31b6b0569ebc504987898aa02":
        raise ValueError("Expected Aachen AIR 1.4 from RWTH Aachen University.")
    groups = defaultdict(list)
    with ZipFile(source) as archive:
        for name in sorted(archive.namelist()):
            m = re.fullmatch(r"AIR_1_4/air_binaural_([a-z_]+)_(\d)_(\d)_(\d+)(?:_(\d+)(?:_\d+)?)?\.mat", name)
            if m:
                space, channel, head, position, angle = m.groups()
                groups[space, channel, head, angle].append((int(position), name))

        folder.mkdir()
        trials = []
        count = 0
        for (space, _, _, _), positions in groups.items():
            if len(positions) < 3:
                continue
            indices = []
            for _, name in sorted(positions):
                info = loadmat(io.BytesIO(archive.read(name)), simplify_cells=True)
                impulse = info["h_air"]
                if info["air_info"]["fs"] != 48000 or impulse.ndim != 1 or not np.isfinite(impulse).all():
                    raise ValueError("Expected a finite, mono 48 kHz response.")
                # The dry sweep leaves a 720 ms recording window for a wired output.
                impulse[:34560].astype("<f4").tofile(folder / f"{count}.f32")
                indices.append(count)
                count += 1
            for triple in zip(indices, indices[1:], indices[2:]):
                trials.append(" ".join([space, *map(str, triple)]))
    if len(groups) != 52 or count != 160 or len(trials) != 72:
        raise ValueError("Unexpected number of measured configurations.")
    (folder / "trials.txt").write_text("\n".join(trials) + "\n")


if __name__ == "__main__":
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))
