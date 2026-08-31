/// Lightweight persistence for the user's language choices.
///
/// The owner's (your) language is chosen on first launch and remembered so the
/// app always opens in it; the other side defaults to Thai and is remembered
/// across launches too.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'entitlements/entitlements.dart';
import 'i18n/i18n.dart';

class AppPrefs {
  AppPrefs(this._prefs);

  static const String _kMyLang = 'my_lang';
  static const String _kTheirLang = 'their_lang';
  static const String _kNativeLang = 'native_lang';
  static const String _kGender = 'owner_gender';
  static const String _kGoogleKey = 'google_api_key';
  static const String _kGeminiKey = 'gemini_api_key';
  static const String _kDeepgramKey = 'deepgram_api_key';
  static const String _kLicenseKey = 'license_key';
  static const String _kFreePicks = 'free_picks';
  static const String _kPurchased = 'purchased_langs';
  static const String _kSubscribed = 'subscribed';
  static const String _kSeminarPass = 'seminar_pass_day';
  static const String _kStudentName = 'student_name';
  static const String _kVolumeBoost = 'volume_boost';
  static const String _kListenEarbudMic = 'listen_earbud_mic';
  static const String _kListenLangs = 'listen_langs';
  static const String _kThemeMode = 'theme_mode';
  static const String _kHubProfile = 'hub_profile';
  static const String _kThaiScript = 'thai_script';
  static const String _kCensor = 'censor';
  static const String _kSaveGallery = 'save_photos_gallery';

  /// Appearance: 'light' | 'dark' (Settings only offers these two). A stored
  /// 'system' value from before that toggle dropped the option is still
  /// honored (falls back to OS brightness — see main.dart) until the user
  /// picks one explicitly. Reactive so the app root can rebuild on change.
  late final ValueNotifier<String> themeMode =
      ValueNotifier<String>(_prefs.getString(_kThemeMode) ?? 'system');
  Future<void> setThemeMode(String m) async {
    themeMode.value = m;
    await _prefs.setString(_kThemeMode, m);
  }

  /// Home-hub workspace profile (see hub_profiles.dart) — filters which function
  /// tiles show. Default 'full'. Reactive so the hub rebuilds on change.
  late final ValueNotifier<String> hubProfile =
      ValueNotifier<String>(_prefs.getString(_kHubProfile) ?? 'full');
  Future<void> setHubProfile(String p) async {
    hubProfile.value = p;
    await _prefs.setString(_kHubProfile, p);
  }

  /// Thai letter style: 'looped' (มีหัว — traditional/scholastic, the DEFAULT,
  /// what official signage uses) | 'modern' (loopless/geometric). Applies to all
  /// Thai text app-wide; reactive so the app root rebuilds the theme on change.
  late final ValueNotifier<String> thaiScript =
      ValueNotifier<String>(_prefs.getString(_kThaiScript) ?? 'looped');
  Future<void> setThaiScript(String s) async {
    thaiScript.value = s;
    await _prefs.setString(_kThaiScript, s);
  }

  /// The bundled font family for the current Thai style.
  String get thaiFontFamily =>
      thaiScript.value == 'modern' ? 'NotoSansThai' : 'NotoSansThaiLooped';

  /// Censor strong language in the LIVE conversation modes (Quick Chat, Phone
  /// Link, Seminar) so you don't say something offensive by accident. ON by
  /// default; turn OFF to speak/hear every word (Learn, Message, and the Camera
  /// are always uncensored — you're reading, not broadcasting). Reactive.
  late final ValueNotifier<bool> censor =
      ValueNotifier<bool>(_prefs.getBool(_kCensor) ?? true);
  Future<void> setCensor(bool v) async {
    censor.value = v;
    await _prefs.setBool(_kCensor, v);
  }

  /// Copy every Camera capture into the DEVICE photo gallery (album "Kalam").
  /// ON by default (the long-standing behavior), but now disclosed and
  /// switchable — writing a photographed sign, menu or document to the camera
  /// roll is a side effect a user should be able to decline. Turning it off
  /// does NOT affect Saved → Photos inside the app, which stays available.
  late final ValueNotifier<bool> savePhotosToGallery =
      ValueNotifier<bool>(_prefs.getBool(_kSaveGallery) ?? true);
  Future<void> setSavePhotosToGallery(bool v) async {
    savePhotosToGallery.value = v;
    await _prefs.setBool(_kSaveGallery, v);
  }

  /// Default for the OTHER side until the user changes it.
  static const String defaultTheirLang = 'th';

  final SharedPreferences _prefs;

  static Future<AppPrefs> load() async =>
      AppPrefs(await SharedPreferences.getInstance());

  /// True once the owner has picked their language (first-run complete).
  bool get hasOwnerLang => _prefs.containsKey(_kMyLang);

  String? get myLang => _prefs.getString(_kMyLang);
  String get theirLang => _prefs.getString(_kTheirLang) ?? defaultTheirLang;

  /// The user's HOME language — the app always reopens in this regardless of any
  /// in-session swaps. Set on first run and in Settings ("I speak").
  String? get nativeLang => _prefs.getString(_kNativeLang);

  /// Bumps whenever the home language changes so the app root re-renders the
  /// whole UI in the new language immediately (no restart). See main.dart.
  late final ValueNotifier<String> uiLang =
      ValueNotifier<String>(nativeLang ?? myLang ?? 'en');

  /// Set the HOME language: persist it, reload the UI string bundle, and notify
  /// so every screen re-renders in the new language right away.
  Future<void> setNativeLang(String code) async {
    await _prefs.setString(_kNativeLang, code);
    await I18n.load(code); // swap the active UI-string overlay
    uiLang.value = code; // trigger the app-wide rebuild (main.dart listens)
  }

  /// 'male' | 'female' — the speaker's gender, used to voice their turns
  /// correctly (gendered pronouns/particles, e.g. Thai ครับ/ค่ะ; gendered
  /// agreement in Spanish/French/etc.) — not specific to any one language.
  String get ownerGender => _prefs.getString(_kGender) ?? 'male';
  Future<void> setOwnerGender(String g) => _prefs.setString(_kGender, g);

  // --------------------------------------------------------- cloud API keys
  //
  // ENFORCEMENT POINT. The spec's hard rule is that offline tiers **never call
  // a cloud engine, even when connected** — that is what makes them cost ~zero
  // to serve. Roughly 25 call sites decide "use the cloud?" by asking whether a
  // key is non-empty, so rather than thread an entitlement check through every
  // one of them (where a single miss silently bills the operator), the KEY
  // ITSELF comes back empty when the user has no cloud entitlement. Every
  // existing `.isNotEmpty` check then does the right thing for free, and a new
  // call site cannot forget the rule because there is nothing to remember.
  //
  // Settings must show the real key so a user can see/edit what they typed —
  // that is what the `…Raw` getters are for. Use `…Raw` ONLY for display and
  // validation, never to make a network call.

  /// True when cloud engines may be used at all: the monthly pass on mobile,
  /// a valid licence on Desktop Pro (checked separately at those call sites).
  bool get cloudEntitled =>
      unlockEverythingForTesting || entitlements.subscribed;

  /// Google Cloud key AS USED BY ADAPTERS — '' when the user has no cloud
  /// entitlement, which every adapter already reads as "stay offline".
  String get googleApiKey => cloudEntitled ? googleApiKeyRaw : '';

  /// The stored key, regardless of entitlement. Settings/validation only.
  String get googleApiKeyRaw => _prefs.getString(_kGoogleKey) ?? '';
  Future<void> setGoogleApiKey(String k) =>
      _prefs.setString(_kGoogleKey, k.trim());

  /// Gemini API key — enables gender-aware LLM translation. On-device only.
  String get geminiApiKey => cloudEntitled ? geminiApiKeyRaw : '';
  String get geminiApiKeyRaw => _prefs.getString(_kGeminiKey) ?? '';
  Future<void> setGeminiApiKey(String k) =>
      _prefs.setString(_kGeminiKey, k.trim());

  /// Deepgram API key — the PREMIUM cloud STT engine (Desktop Pro accuracy
  /// path). '' = fall back to the offline/device recognizer. On-device only.
  String get deepgramApiKey => cloudEntitled ? deepgramApiKeyRaw : '';
  String get deepgramApiKeyRaw => _prefs.getString(_kDeepgramKey) ?? '';
  Future<void> setDeepgramApiKey(String k) =>
      _prefs.setString(_kDeepgramKey, k.trim());

  // ---------------------------------------------------------------- packs
  // See lib/entitlements/entitlements.dart for the commercial model.

  /// Creator / developer switch. True = every language and the online/AI path
  /// are open. Public store builds must pass `--dart-define=OWNER_UNLOCK=false`.
  /// Personal phone/desktop builds leave this on (or pass OWNER_UNLOCK=true).
  static const bool unlockEverythingForTesting =
      bool.fromEnvironment('OWNER_UNLOCK', defaultValue: true);

  /// The free languages the user chose (capped at [Entitlements.freeChoices]).
  Set<String> get freePicks =>
      (_prefs.getStringList(_kFreePicks) ?? const <String>[]).toSet();

  /// Claim a free slot. No-op when the language is already owned or no slots
  /// remain — the cap is enforced HERE so no caller can hand out extras.
  ///
  /// Deliberately checked against [realEntitlements], NOT [entitlements]: under
  /// the tester switch the effective set claims to own every language, so using
  /// it here would make every claim a silent no-op — the first-run picker would
  /// appear to work while storing nothing, and the bug would only surface as
  /// "all my free languages vanished" on the day the switch is flipped off.
  Future<bool> claimFreeLanguage(String code) async {
    final Entitlements e = realEntitlements;
    if (e.owns(code) || e.freeSlotsLeft <= 0) return false;
    await _prefs.setStringList(_kFreePicks, <String>[...freePicks, code]);
    return true;
  }

  /// Languages bought one-time. Offline use only unless [subscribed].
  Set<String> get purchasedLangs =>
      (_prefs.getStringList(_kPurchased) ?? const <String>[]).toSet();

  Future<void> addPurchasedLanguage(String code) => _prefs
      .setStringList(_kPurchased, <String>{...purchasedLangs, code}.toList());

  /// The day (`yyyy-mm-dd`) a seminar host pass was bought for, or ''.
  ///
  /// Hosting is a DAY pass, unlimited talking, deliberately separate from the
  /// monthly subscription — hosting is hours of continuous recognition serving a
  /// whole room, which cannot live inside a single person's monthly price.
  /// Stored as the date rather than an expiry timestamp so a host who buys at
  /// 9am gets the whole day, not 24 hours ending mid-afternoon tomorrow.
  String get seminarPassDay => _prefs.getString(_kSeminarPass) ?? '';
  Future<void> setSeminarPassDay(String yyyymmdd) =>
      _prefs.setString(_kSeminarPass, yyyymmdd);

  /// Is hosting paid for on [day]? Desktop Pro is exempt: it is a
  /// bring-your-own-key licence, so a school's hosting runs on their own cloud
  /// account and costs us nothing.
  bool canHostSeminar(String day, {bool isDesktopLicensed = false}) =>
      unlockEverythingForTesting ||
      isDesktopLicensed ||
      (seminarPassDay.isNotEmpty && seminarPassDay == day);

  /// Monthly pass: switches the online/AI path on for OWNED languages.
  ///
  /// This mirrors the store's entitlement; it is not the source of truth. Any
  /// real build must re-validate against Play/App Store billing on launch,
  /// because a value that only lives in local prefs is trivially editable.
  bool get subscribed => _prefs.getBool(_kSubscribed) ?? false;
  Future<void> setSubscribed(bool v) => _prefs.setBool(_kSubscribed, v);

  /// What the user has ACTUALLY bought and claimed, ignoring the tester switch.
  ///
  /// Use this for anything that WRITES entitlement state or shows the user what
  /// they own (the store screen, "2 free languages left"). Using the effective
  /// set for those would make a tester build report ownership of all 37.
  Entitlements get realEntitlements => Entitlements(
        nativeLang: nativeLang ?? myLang,
        freePicks: freePicks,
        purchased: purchasedLangs,
        subscribed: subscribed,
      );

  /// The single place that answers "what may this user do RIGHT NOW?" — the
  /// real set, or everything while [unlockEverythingForTesting] is on. Gate
  /// features on this.
  Entitlements get entitlements => unlockEverythingForTesting
      ? const Entitlements.everything()
      : realEntitlements;

  /// Desktop Pro license key (offline-verified). '' = unlicensed. On-device only.
  String get licenseKey => _prefs.getString(_kLicenseKey) ?? '';
  Future<void> setLicenseKey(String k) =>
      _prefs.setString(_kLicenseKey, k.trim());

  /// The student's display name in the Classroom Broadcast Hub (shown in the
  /// teacher's roster). Remembered across sessions.
  String get studentName => _prefs.getString(_kStudentName) ?? '';
  Future<void> setStudentName(String n) =>
      _prefs.setString(_kStudentName, n.trim());

  /// Spoken-output volume boost (software gain on cloud TTS): 1.0 = normal, up to
  /// ~2.5x for hard-of-hearing users, noisy places, or quiet Bluetooth routes.
  double get volumeBoost => _prefs.getDouble(_kVolumeBoost) ?? 1.0;
  Future<void> setVolumeBoost(double v) =>
      _prefs.setDouble(_kVolumeBoost, v.clamp(1.0, 3.0));

  /// Listen mic source: false (default) = phone's built-in mic (earbuds stay in
  /// loud A2DP output); true = earbud mic (phone can be pocketed, quieter SCO).
  bool get listenEarbudMic => _prefs.getBool(_kListenEarbudMic) ?? false;
  Future<void> setListenEarbudMic(bool v) =>
      _prefs.setBool(_kListenEarbudMic, v);

  /// Listen: the languages the user expects to hear (for reliable auto-detect).
  /// Empty = "Any language" (broad best-effort detection). When set, detection
  /// is constrained to just these — far more accurate than guessing among many.
  List<String> get listenLangs =>
      _prefs.getStringList(_kListenLangs) ?? const <String>[];
  Future<void> setListenLangs(List<String> codes) =>
      _prefs.setStringList(_kListenLangs, codes);

  Future<void> setMyLang(String code) => _prefs.setString(_kMyLang, code);
  Future<void> setTheirLang(String code) => _prefs.setString(_kTheirLang, code);

  Future<void> setLanguages(String my, String their) async {
    await _prefs.setString(_kMyLang, my);
    await _prefs.setString(_kTheirLang, their);
  }
}
