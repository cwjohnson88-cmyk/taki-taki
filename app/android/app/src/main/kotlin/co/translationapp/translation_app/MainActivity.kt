package co.translationapp.translation_app

import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val channel = "taki/segment"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Split continuous text (Thai/Japanese/Chinese) into WORDS.
                    // ICU's dictionary-based word BreakIterator (bundled with
                    // Thai + CJK dictionaries) does the real word-breaking; returns
                    // only word tokens (whitespace/punctuation-only spans dropped).
                    "words" -> {
                        val text = call.argument<String>("text") ?: ""
                        val lang = call.argument<String>("lang") ?: "und"
                        result.success(segmentWords(text, lang))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun segmentWords(text: String, lang: String): List<String> {
        if (text.isEmpty()) return emptyList()
        val locale = Locale.forLanguageTag(lang)
        // android.icu (API 24+) has the CJK word dictionaries; java.text does not
        // segment Japanese/Chinese well, so prefer ICU and fall back only below 24.
        val bounds =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) icuBounds(text, locale)
            else javaBounds(text, locale)
        val words = ArrayList<String>()
        for (i in 0 until bounds.size - 1) {
            val piece = text.substring(bounds[i], bounds[i + 1])
            if (piece.any { !it.isWhitespace() }) words.add(piece)
        }
        return words
    }

    private fun icuBounds(text: String, locale: Locale): List<Int> {
        val it = android.icu.text.BreakIterator.getWordInstance(locale)
        it.setText(text)
        val b = ArrayList<Int>()
        var p = it.first()
        while (p != android.icu.text.BreakIterator.DONE) {
            b.add(p); p = it.next()
        }
        return b
    }

    private fun javaBounds(text: String, locale: Locale): List<Int> {
        val it = java.text.BreakIterator.getWordInstance(locale)
        it.setText(text)
        val b = ArrayList<Int>()
        var p = it.first()
        while (p != java.text.BreakIterator.DONE) {
            b.add(p); p = it.next()
        }
        return b
    }
}
