import time
import ctranslate2, transformers

tok = transformers.AutoTokenizer.from_pretrained("jbochi/madlad400-3b-mt")
tr = ctranslate2.Translator("models/madlad400-3b-int8", device="cpu", compute_type="int8")

TESTS = [
    ("th", "I'm allergic to peanuts."),
    ("th", "Where is the nearest hospital?"),
    ("th", "Can I pay with a credit card?"),
    ("es", "I'm allergic to peanuts."),
    ("es", "Could you make it less spicy, please?"),
    ("ru", "Where is the nearest hospital?"),
    ("fr", "Can I pay with a credit card?"),
    ("ja", "This food is delicious."),
    ("vi", "How much does this cost?"),
    ("km", "The bus leaves at nine in the morning."),
    ("en", "ผมแพ้ถั่วลิสงครับ"),
    ("en", "¿Dónde está la estación de tren?"),
]

def translate(dst, text):
    toks = tok.convert_ids_to_tokens(tok.encode(f"<2{dst}> {text}"))
    t0 = time.perf_counter()
    res = tr.translate_batch([toks], beam_size=4)
    ms = (time.perf_counter() - t0) * 1000
    out = tok.decode(tok.convert_tokens_to_ids(res[0].hypotheses[0]), skip_special_tokens=True)
    return out, ms

translate("es", "Hello")  # warm-up
for dst, text in TESTS:
    out, ms = translate(dst, text)
    print(f"->{dst}  {ms:6.0f}ms  {text!r} => {out!r}")
