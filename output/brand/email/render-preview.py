"""Render synthetic, offline email previews. No mail or network calls."""
from pathlib import Path
import html
import json
import re

ROOT = Path(__file__).resolve().parent
DEST = ROOT / "preview"
VALUES = {
    "recipient_name": "Sample Recipient",
    "organization_name": "Sample Manufacturing Organization",
    "inviter_name": "Sample Administrator",
    "role_label": "Manufacturer",
    "action_url": "https://example.invalid/preview-not-a-real-token",
    "invite_validity_days": "7",
    "confirm_validity_days": "3",
    "username": "sample.user",
    "pin": "SAMPLE-NOT-A-REAL-PIN",
    "download_url": "https://thamanidawa.com/download-app",
    "batch_number": "SAMPLE-BATCH-001",
    "gtin": "00000000000000",
    "incident_reference": "SAMPLE-RECALL-001",
}
PATTERN = re.compile(r"\{\{([a-z_]+)\}\}")
ASSETS = {
    "https://doop.design/a/jaa7qEhadK.png": "../assets/thamani-logo.png",
    "https://doop.design/a/ba11ZJS4RY.svg": "../assets/app-store.svg",
    "https://doop.design/a/anyjWrZgvZ.png": "../assets/google-play.png",
}

def render(text, html_document=False):
    def replace(match):
        value = VALUES[match.group(1)]
        return html.escape(value, quote=True) if html_document else value
    result = PATTERN.sub(replace, text)
    if "{{" in result or "}}" in result:
        raise ValueError("Unresolved template placeholder")
    return result


def main():
    DEST.mkdir(exist_ok=True)
    count = 0
    for source in sorted(ROOT.glob("*.html")):
        result = render(source.read_text(encoding="utf-8"), True)
        for remote, local in ASSETS.items():
            result = result.replace(remote, local)
        (DEST / source.name).write_text(result, encoding="utf-8", newline="\n")
        source_text = source.with_suffix(".txt")
        (DEST / source_text.name).write_text(render(source_text.read_text(encoding="utf-8")), encoding="utf-8", newline="\n")
        count += 1
    subjects = json.loads((ROOT / "subjects.json").read_text(encoding="utf-8"))
    for item in subjects:
        item["subject"] = render(item["subject"])
    (DEST / "subjects.json").write_text(json.dumps(subjects, indent=2) + "\n", encoding="utf-8")
    print(f"Rendered {count} synthetic HTML/plain-text pairs under {DEST}")

if __name__ == "__main__":
    main()
