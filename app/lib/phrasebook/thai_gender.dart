/// Thai is gender-marked: the first-person pronoun and the polite sentence-final
/// particle differ by SPEAKER gender. Getting this right is a headline feature —
/// general MT routinely gets it wrong.
///
///   "I / me"      male ผม (pǒm)      female ฉัน (chán)
///   particle      male ครับ (kráp)   female ค่ะ (kâ, statements) / คะ (ká, questions)
///
/// We store the MALE form as canonical and derive the female form from it (with
/// an optional explicit override for phrases where the swap isn't a clean
/// substitution — a native verifier can supply that).
library;

enum Gender { male, female }

Gender genderFromString(String? s) =>
    (s != null && s.toLowerCase().startsWith('f')) ? Gender.female : Gender.male;

String genderToString(Gender g) => g == Gender.male ? 'male' : 'female';

/// Render the Thai for [gender] from the canonical male [maleThai]. [isQuestion]
/// selects the female particle (คะ for questions, ค่ะ for statements).
String genderizeThai(String maleThai, Gender gender, {required bool isQuestion}) {
  if (gender == Gender.male) return maleThai;
  String s = maleThai.replaceAll('ผม', 'ฉัน');
  s = s.replaceAll('ครับ', isQuestion ? 'คะ' : 'ค่ะ');
  return s;
}

/// Same idea for the romanization (display aid only).
String genderizeRoman(String maleRoman, Gender gender, {required bool isQuestion}) {
  if (gender == Gender.male) return maleRoman;
  String s = maleRoman.replaceAll('pǒm', 'chán');
  s = s.replaceAll('kráp', isQuestion ? 'ká' : 'kâ');
  return s;
}

/// Detect the SPEAKER's gender from a Thai utterance by their own gender
/// markers — used to figure out who the owner is talking to. Returns null when
/// no marker is present (people often drop them). Particles are checked before
/// pronouns (stronger signal); manual override should take precedence upstream.
Gender? detectThaiGender(String thai) {
  if (thai.contains('ค่ะ') || thai.contains('คะ')) return Gender.female;
  if (thai.contains('ครับ') || thai.contains('คับ')) return Gender.male;
  if (thai.contains('ดิฉัน') || thai.contains('ฉัน') || thai.contains('หนู')) {
    return Gender.female;
  }
  if (thai.contains('กระผม') || thai.contains('ผม')) return Gender.male;
  return null;
}
