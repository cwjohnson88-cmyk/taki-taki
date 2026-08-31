/// The one place anything can be bought.
///
/// Exists because locked languages are deliberately INERT everywhere else —
/// greyed and un-tappable in every picker — which left a user with no route to
/// buy one. See docs/prd/pricing-and-gating.md.
///
/// Three products, deliberately not a ladder:
///   • a language, $3.69 one-time  — yours forever, works offline
///   • the monthly pass            — online/AI for languages you ALREADY own
///   • a seminar day pass          — one day of unlimited hosting
///
/// Prices come from the STORE, never from this file: the console is the source
/// of truth in every currency, and a hardcoded price becomes a lie the moment
/// it changes there.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../entitlements/entitlements.dart';
import '../i18n/i18n.dart';
import '../languages.dart';
import '../taki.dart';
import '../ui/pack_download.dart';
import '../ui/taki_ui.dart';
import 'billing.dart';

class StoreScreen extends StatefulWidget {
  const StoreScreen({super.key, required this.prefs, required this.billing});

  final AppPrefs prefs;
  final Billing billing;

  @override
  State<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends State<StoreScreen> {
  static final Color _c = takiFn('flashcards').base;

  Map<String, StoreProduct> _products = <String, StoreProduct>{};
  bool _loading = true;
  String? _busyId; // product currently being purchased
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  Future<void> _loadProducts() async {
    final Set<String> ids = <String>{
      ProductIds.monthlyPass,
      ProductIds.seminarDay,
      for (final AppLanguage l in kSupportedLanguages)
        ProductIds.language(l.code),
    };
    List<StoreProduct> found = <StoreProduct>[];
    try {
      found = await widget.billing.products(ids);
    } catch (_) {
      // Store unreachable — show the screen with prices blank rather than an
      // error page. The user may just want to see what exists.
    }
    if (!mounted) return;
    setState(() {
      _products = <String, StoreProduct>{
        for (final StoreProduct p in found) p.id: p
      };
      _loading = false;
    });
  }

  String _priceOf(String id) => _products[id]?.price ?? '';

  Future<void> _buy(String productId, {String? langCode}) async {
    if (_busyId != null) return;
    setState(() => _busyId = productId);
    PurchaseResult r;
    try {
      r = await widget.billing.buy(productId);
    } catch (e) {
      r = PurchaseResult.failed('$e');
    }
    if (!mounted) return;
    setState(() => _busyId = null);

    if (r.cancelled) return; // user backed out; say nothing
    if (!r.succeeded) {
      _toast(tr('store_failed'));
      return;
    }
    // Record what was bought BEFORE fetching anything: a failed download must
    // never cost the user something they just paid for.
    if (langCode != null) {
      await widget.prefs.addPurchasedLanguage(langCode);
    } else if (productId == ProductIds.monthlyPass) {
      await widget.prefs.setSubscribed(true);
    }
    if (!mounted) return;
    setState(() {}); // reflect new ownership
    if (langCode != null && mounted) {
      await ensurePackWithUi(context, langCode, ask: false);
    }
  }

  Future<void> _restore() async {
    final List<String> owned = await widget.billing.restore();
    for (final String id in owned) {
      if (id == ProductIds.monthlyPass) {
        await widget.prefs.setSubscribed(true);
      } else if (id.startsWith(ProductIds.languagePrefix)) {
        await widget.prefs
            .addPurchasedLanguage(id.substring(ProductIds.languagePrefix.length));
      }
    }
    if (!mounted) return;
    setState(() {});
    _toast(owned.isEmpty ? tr('store_nothingToRestore') : tr('store_restored'));
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final Entitlements ent = widget.prefs.realEntitlements;
    final String q = _query.trim().toLowerCase();
    final List<AppLanguage> langs = kSupportedLanguages
        .where((AppLanguage l) => !ent.owns(l.code))
        .where((AppLanguage l) =>
            q.isEmpty ||
            languageLabel(l.code).toLowerCase().contains(q) ||
            l.nativeName.toLowerCase().contains(q))
        .toList()
      ..sort((AppLanguage a, AppLanguage b) => languageLabel(a.code)
          .toLowerCase()
          .compareTo(languageLabel(b.code).toLowerCase()));

    return TakiFrame(
      color: _c,
      title: tr('store_title'),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: _c))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: <Widget>[
                if (!ent.subscribed) _passCard(),
                _seminarCard(),
                const SizedBox(height: 18),
                Text(tr('store_languages'),
                    style: TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: T.text)),
                const SizedBox(height: 4),
                Text(
                  ent.freeSlotsLeft > 0
                      ? trv('store_freeLeft',
                          <String, String>{'n': '${ent.freeSlotsLeft}'})
                      : tr('store_langBlurb'),
                  style: TextStyle(fontSize: 13, color: T.subtext),
                ),
                const SizedBox(height: 10),
                TextField(
                  onChanged: (String v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: tr('picker_search'),
                    prefixIcon: Icon(Icons.search_rounded, color: T.subtext),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(T.rCard),
                      borderSide: BorderSide(color: T.border),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                for (final AppLanguage l in langs) _langRow(l, ent),
                const SizedBox(height: 20),
                Center(
                  child: TextButton(
                    onPressed: _restore,
                    // Apple REQUIRES a visible restore control for
                    // non-consumables; review rejects builds without one.
                    child: Text(tr('store_restore'),
                        style: TextStyle(color: T.subtext)),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _card({
    required String title,
    required String body,
    required String cta,
    required String productId,
    required IconData icon,
  }) {
    final bool busy = _busyId == productId;
    final String price = _priceOf(productId);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, color: _c, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title,
                    style: TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: T.text)),
              ),
              if (price.isNotEmpty)
                Text(price,
                    style: TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _c)),
            ],
          ),
          const SizedBox(height: 8),
          Text(body,
              style: TextStyle(fontSize: 13.5, height: 1.45, color: T.subtext)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _c),
              onPressed: busy ? null : () => _buy(productId),
              child: Text(busy ? tr('store_working') : cta,
                  style: const TextStyle(
                      fontFamily: 'Sora', fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _passCard() => _card(
        icon: Icons.auto_awesome_rounded,
        title: tr('store_passTitle'),
        body: tr('store_passBody'),
        cta: tr('store_passCta'),
        productId: ProductIds.monthlyPass,
      );

  Widget _seminarCard() => _card(
        icon: Icons.groups_rounded,
        title: tr('store_seminarTitle'),
        body: tr('store_seminarBody'),
        cta: tr('store_seminarCta'),
        productId: ProductIds.seminarDay,
      );

  Widget _langRow(AppLanguage l, Entitlements ent) {
    final String pid = ProductIds.language(l.code);
    final bool free = ent.freeSlotsLeft > 0;
    final bool busy = _busyId == pid;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: busy
              ? null
              : () async {
                  // A remaining free slot costs nothing — claim it rather than
                  // sending the user to a payment sheet for something free.
                  if (free) {
                    if (await widget.prefs.claimFreeLanguage(l.code)) {
                      if (!mounted) return;
                      setState(() {});
                      await ensurePackWithUi(context, l.code, ask: false);
                    }
                    return;
                  }
                  await _buy(pid, langCode: l.code);
                },
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: T.border),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(languageLabel(l.code),
                          style: TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: T.text)),
                      if (l.nativeName != languageLabel(l.code))
                        Text(l.nativeName,
                            style: TextStyle(fontSize: 13, color: T.subtext)),
                    ],
                  ),
                ),
                if (busy)
                  const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Text(free ? tr('store_free') : _priceOf(pid),
                      style: TextStyle(
                          fontFamily: 'Sora',
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: _c)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
