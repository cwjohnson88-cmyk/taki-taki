import time
import ctranslate2, transformers

model_dir = "models/m2m100-418M-int8"
tok = transformers.AutoTokenizer.from_pretrained("facebook/m2m100_418M")
tr = ctranslate2.Translator(model_dir, device="cpu", compute_type="int8")

TESTS = [
    ("en", "th", "I'm allergic to peanuts."),
    ("en", "th", "Where is the nearest hospital?"),
    ("en", "th", "Can I pay with a credit card?"),
    ("en", "es", "I'm allergic to peanuts."),
    ("en", "es", "Could you make it less spicy, please?"),
    ("en", "ru", "Where is the nearest hospital?"),
    ("en", "fr", "Can I pay with a credit card?"),
    ("en", "ja", "This food is delicious."),
    ("en", "vi", "How much does this cost?"),
    ("th", "en", "ผมแพ้ถั่วลิสงครับ"),
    ("es", "en", "¿Dónde está la estación de tren?"),
]

# warm-up
tok.src_lang = "en"
_ = tr.translate_batch([tok.convert_ids_to_tokens(tok.encode("Hello"))],
                       target_prefix=[[tok.lang_code_to_token["es"]]])

for src, dst, text in TESTS:
    tok.src_lang = src
    toks = tok.convert_ids_to_tokens(tok.encode(text))
    t0 = time.perf_counter()
    res = tr.translate_batch([toks], target_prefix=[[tok.lang_code_to_token[dst]]],
                             beam_size=4)
    ms = (time.perf_counter() - t0) * 1000
    out_toks = res[0].hypotheses[0][1:]  # drop lang token
    out = tok.decode(tok.convert_tokens_to_ids(out_toks), skip_special_tokens=True)
    print(f"{src}->{dst}  {ms:6.0f}ms  {text!r} => {out!r}")
