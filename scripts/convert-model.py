"""Convert the original Marian weights once; the app never imports Python."""
from pathlib import Path
import shutil
from ctranslate2.converters import MarianConverter

root = Path(__file__).resolve().parent.parent
source = root / "build/sources/opus-fr-en"
destination = root / "build/model"
if not (destination / "model.bin").exists():
    weights = next(source.rglob("*.npz"))
    vocabularies = list(source.rglob("*.yml"))
    # OPUS uses a shared source/target vocabulary for this model.
    vocabulary = next(path for path in vocabularies if "vocab" in path.name)
    MarianConverter(str(weights), [str(vocabulary), str(vocabulary)]).convert(
        str(destination), quantization="int8", force=True
    )
for name in ("source.spm", "target.spm"):
    shutil.copy2(next(source.rglob(name)), destination / name)
print(f"Bundled model ready: {destination}")
