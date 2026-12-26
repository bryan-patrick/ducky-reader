"""Build a compact, exact French → short English match table. Build use only."""
import gzip
import hashlib
import json
import re
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "build/downloads/french-word-matches.jsonl.gz"
DESTINATION = ROOT / "build/word-matches.json"
SOURCE_SHA256 = "224fce45865bad43c4f43f11d0f6fc84e044ffda8407c549609639cfc7d38cc7"


def key(word):
    return unicodedata.normalize("NFC", word).lower().replace("’", "'")


def build():
    if not SOURCE.exists():
        raise SystemExit("Word-match source is missing; run the initial build with internet access.")
    if hashlib.sha256(SOURCE.read_bytes()).hexdigest() != SOURCE_SHA256:
        raise SystemExit("French word data differs from the pinned source snapshot.")
    stamp = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
    marker = DESTINATION.with_suffix(".source")
    if DESTINATION.exists() and marker.exists() and marker.read_text() == stamp:
        return
    entries = {}
    references = {}
    allowed = {"noun", "verb", "adj", "adv", "pron", "det", "article", "prep", "conj", "intj", "num"}
    with gzip.open(SOURCE, "rt", encoding="utf-8") as stream:
        for line in stream:
            entry = json.loads(line)
            word = key(entry.get("word", ""))
            if entry.get("lang_code") != "fr" or entry.get("pos") not in allowed:
                continue
            if not word or " " in word or len(word) > 80:
                continue
            for sense in entry.get("senses", []):
                if "misspelling" in sense.get("tags", []):
                    continue
                links = sense.get("form_of", []) or sense.get("alt_of", [])
                if links:
                    references.setdefault(word, key(links[0]["word"]))
                    continue
                glosses = sense.get("glosses", [])
                if not glosses:
                    continue
                meaning = glosses[-1]
                for _ in range(3):
                    meaning = re.sub(r"\([^()]*\)", "", meaning)
                meaning = re.sub(r"\s+", " ", meaning).strip()
                meaning = meaning.split(";", 1)[0].split(",", 1)[0].strip().rstrip(".")
                if not meaning or len(meaning) > 80 or "definition" in meaning.lower():
                    continue
                if meaning.lower().startswith(("alternative form", "plural of", "inflection of", "misspelling of")):
                    continue
                entries.setdefault(word, meaning)
    # Resolve actual recorded inflections; never guess a spelling or a lemma.
    def resolve(word, seen):
        if word in entries:
            return entries[word]
        if word in seen or len(seen) >= 6 or word not in references:
            return None
        return resolve(references[word], seen | {word})
    for word in references:
        meaning = resolve(word, set())
        if meaning:
            entries.setdefault(word, meaning)
    DESTINATION.write_text(json.dumps(entries, ensure_ascii=False, sort_keys=True, separators=(",", ":")), encoding="utf-8")
    marker.write_text(stamp)


if __name__ == "__main__":
    build()
