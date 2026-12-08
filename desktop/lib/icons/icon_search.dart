import 'package:flutter/services.dart';

import 'material_icons.g.dart';

/// A Material icon in its four styles; code points are 0 where a style is missing.
class MaterialIcon {
  const MaterialIcon(this.name, this.regular, this.outlined, this.rounded, this.sharp);

  final String name;
  final int regular, outlined, rounded, sharp;

  int style(IconStyle s) => switch (s) {
        IconStyle.regular => regular,
        IconStyle.outlined => outlined,
        IconStyle.rounded => rounded,
        IconStyle.sharp => sharp,
      };
}

enum IconStyle {
  regular('一般'),
  outlined('外框'),
  rounded('圓角'),
  sharp('銳角');

  const IconStyle(this.label);

  final String label;
}

/// Searches the Material icons in English (their names) and Traditional Chinese (a dictionary
/// of the words in their names, assets/icon_words_zh.txt).
///
/// A Chinese query is split into the longest dictionary terms it contains, so "新增購物車"
/// finds add_shopping_cart; every part must match one of the icon's words.
class IconIndex {
  IconIndex(this.zh) {
    for (final terms in zh.values) {
      for (final t in terms) {
        _terms.add(t);
        if (t.length > _longest) _longest = t.length;
      }
    }
    for (final icon in materialIcons) {
      _byCodePoint[icon.regular] = icon;
      for (final s in IconStyle.values) {
        final cp = icon.style(s);
        if (cp != 0) _byCodePoint.putIfAbsent(cp, () => icon);
      }
    }
  }

  static Future<IconIndex> load() async =>
      IconIndex(parse(await rootBundle.loadString('assets/icon_words_zh.txt')));

  /// "word term term" lines; # starts a comment.
  static Map<String, List<String>> parse(String text) => {
        for (final line in text.split('\n'))
          if (line.trim().isNotEmpty && !line.startsWith('#'))
            line.trim().split(RegExp(r'\s+')).first: line.trim().split(RegExp(r'\s+')).skip(1).toList(),
      };

  final Map<String, List<String>> zh;
  final _terms = <String>{};
  var _longest = 1;
  final _byCodePoint = <int, MaterialIcon>{};

  MaterialIcon? byCodePoint(int cp) => _byCodePoint[cp];

  /// The Chinese terms for an icon's name, for display.
  String describe(MaterialIcon icon) =>
      [for (final w in icon.name.split('_')) ...?zh[w]?.take(1)].join(' ');

  List<MaterialIcon> search(String query) {
    final parts = <_Part>[];
    for (final word in query.trim().toLowerCase().split(RegExp(r'[\s_]+'))) {
      if (word.isEmpty) continue;
      if (RegExp(r'^[\x00-\x7F]+$').hasMatch(word)) {
        parts.add(_Part(word, english: true));
      } else {
        parts.addAll(segment(word).map((s) => _Part(s, english: false)));
      }
    }
    if (parts.isEmpty) return materialIcons;

    final scored = <(int, MaterialIcon)>[];
    for (final icon in materialIcons) {
      final words = icon.name.split('_');
      var score = words.length;
      var ok = true;
      for (final p in parts) {
        final i = p.english ? _matchEnglish(words, p.text) : _matchChinese(words, p.text);
        if (i < 0) {
          ok = false;
          break;
        }
        score += i;
      }
      if (ok) scored.add((score, icon));
    }
    scored.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2.name.compareTo(b.$2.name));
    return [for (final (_, icon) in scored) icon];
  }

  /// Splits Chinese text into the longest known terms; unknown characters stand alone.
  List<String> segment(String text) {
    final out = <String>[];
    var i = 0;
    while (i < text.length) {
      var n = _longest < text.length - i ? _longest : text.length - i;
      while (n > 1 && !_terms.contains(text.substring(i, i + n))) {
        n--;
      }
      out.add(text.substring(i, i + n));
      i += n;
    }
    return out;
  }

  // Match scores, lower is better: earlier words in the name, whole words, and a word's first
  // (main) Chinese term rank higher. -1: no match.

  int _matchEnglish(List<String> words, String q) {
    for (var i = 0; i < words.length; i++) {
      if (words[i].startsWith(q)) return i * 10 + (words[i] == q ? 0 : 5);
    }
    return words.join('_').contains(q) ? words.length * 10 + 5 : -1;
  }

  int _matchChinese(List<String> words, String q) {
    var best = -1;
    for (var i = 0; i < words.length; i++) {
      final terms = zh[words[i]] ?? const [];
      for (var j = 0; j < terms.length; j++) {
        if (!terms[j].contains(q)) continue;
        final score = i * 10 + j + (terms[j] == q ? 0 : 5);
        if (best < 0 || score < best) best = score;
      }
    }
    return best;
  }
}

class _Part {
  _Part(this.text, {required this.english});

  final String text;
  final bool english;
}
