import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// Colors for code, made from the app theme's own colors, so code looks at
/// home in every theme. Each color is moved toward the text color until it
/// reads well on the theme's background.
Map<String, TextStyle> syntaxTheme(Tokens t) {
  final th = t.theme;
  final ink = t.dark ? Colors.white : Colors.black;
  Color c(Color base) => readable(base, t.tx, ink, [th.background, th.surface]);
  final keyword = TextStyle(color: c(th.magenta));
  final string = TextStyle(color: c(th.green));
  final number = TextStyle(color: c(th.yellow));
  final function = TextStyle(color: c(th.blue));
  final type = TextStyle(color: c(th.cyan));
  final name = TextStyle(color: c(th.red));
  final quiet = TextStyle(color: t.t2);
  final comment = TextStyle(color: t.t3, fontStyle: FontStyle.italic);
  return {
    'root': TextStyle(color: t.tx),
    'comment': comment,
    'quote': comment,
    'keyword': keyword,
    'doctag': keyword,
    'meta-keyword': keyword,
    'template-tag': keyword,
    'selector-tag': keyword,
    'variable.language_': keyword,
    'string': string,
    'regexp': string,
    'meta-string': string,
    'addition': string,
    'char.escape_': number,
    'number': number,
    'literal': number,
    'symbol': number,
    'bullet': number,
    'link': number,
    'title': function,
    'title.function_': function,
    'section': function,
    'selector-id': function,
    'selector-class': function,
    'type': type,
    'built_in': type,
    'title.class_': type,
    'title.class_.inherited__': type,
    'class': type,
    'attr': name,
    'attribute': name,
    'variable': name,
    'template-variable': name,
    'name': name,
    'tag': quiet,
    'selector-attr': name,
    'selector-pseudo': name,
    'deletion': name,
    'meta': quiet,
    'operator': quiet,
    'punctuation': quiet,
    'subst': TextStyle(color: t.tx),
    'emphasis': const TextStyle(fontStyle: FontStyle.italic),
    'strong': const TextStyle(fontWeight: FontWeight.w700),
  };
}
