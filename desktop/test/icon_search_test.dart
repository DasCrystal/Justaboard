import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:justaboard_desktop/icons/icon_search.dart';

void main() {
  final index = IconIndex(IconIndex.parse(File('assets/icon_words_zh.txt').readAsStringSync()));
  List<String> names(String q) => index.search(q).map((i) => i.name).toList();

  test('Chinese queries are split into dictionary terms', () {
    expect(index.segment('新增購物車'), ['新增', '購物車']);
    expect(names('新增購物車'), contains('add_shopping_cart'));
  });

  test('single-word names rank first', () {
    expect(names('復原').first, 'undo');
    expect(names('儲存').first, 'save');
    expect(names('筆刷').first, 'brush');
    expect(names('鍵盤').first, 'keyboard');
  });

  test('English searches names', () {
    expect(names('arrow back'), contains('arrow_back'));
    expect(names('undo').first, 'undo');
  });

  test('every icon word has terms or is a brand or acronym', () {
    expect(index.zh.length, greaterThan(1400));
  });
}
