"""Quick offline-model quality probe: run travel sentences through OPUS-MT
(English->Thai via opus-mt-en-mul with a >>tha<< token, and Thai->English via
opus-mt-th-en) using the HF inference router. Round-trips EN->TH->EN so we can
read how well meaning survives, since we don't read Thai.

This is a PROXY for what an on-device OPUS-MT adapter would produce (same models),
to decide whether it's worth integrating vs. ML Kit. Not a production path.
"""
import json
import os
import urllib.request

TOKEN = os.environ["HF_TOKEN"]
ROUTER = "https://router.huggingface.co/hf-inference/models/"


def translate(model: str, text: str) -> str:
    req = urllib.request.Request(
        ROUTER + model,
        data=json.dumps({"inputs": text}).encode("utf-8"),
        headers={
            "Authorization": f"Bearer {TOKEN}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        out = json.loads(r.read().decode("utf-8"))
    if isinstance(out, list) and out and "translation_text" in out[0]:
        return out[0]["translation_text"]
    return f"<unexpected: {out}>"


SENTENCES = [
    "This is a very good restaurant, can I see a menu?",
    "Where is the train station?",
    "How much does this cost?",
    "I am allergic to peanuts.",
    "Can you help me? I am lost.",
    "What time does the pharmacy close?",
]

lines = []
for s in SENTENCES:
    th = translate("Helsinki-NLP/opus-mt-en-mul", ">>tha<< " + s)
    back = translate("Helsinki-NLP/opus-mt-th-en", th)
    lines.append(f"EN  : {s}")
    lines.append(f"TH  : {th}")
    lines.append(f"back: {back}")
    lines.append("-" * 70)

with open("tools/opus_results.txt", "w", encoding="utf-8") as f:
    f.write("\n".join(lines))
print("wrote tools/opus_results.txt")
