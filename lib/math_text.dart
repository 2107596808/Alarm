import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

final _math = RegExp(
  r'(?<!\\)\$\$([\s\S]+?)(?<!\\)\$\$|\\\[([\s\S]+?)\\\]|\\\(([^\n]+?)\\\)|(?<![\\$])\$([^$\n]+?)(?<!\\)\$(?!\$)',
);
final _escapedSubscript = RegExp(r'\\_(?=\s*\{)');

Iterable<InlineSpan> mathTextSpans(String source, TextStyle? style) sync* {
  var offset = 0;
  for (final match in _math.allMatches(source)) {
    final tex = (match[1] ?? match[2] ?? match[3] ?? match[4]!).trim();
    if (tex.isEmpty || tex.length > 2000) continue;
    if (offset < match.start) {
      yield TextSpan(text: source.substring(offset, match.start));
    }
    yield WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Math.tex(
          tex.replaceAll(_escapedSubscript, '_'),
          mathStyle: match[1] != null || match[2] != null
              ? MathStyle.display
              : MathStyle.text,
          textStyle: style,
          onErrorFallback: (_) => Text(match[0]!, style: style),
        ),
      ),
    );
    offset = match.end;
  }
  if (offset < source.length) yield TextSpan(text: source.substring(offset));
}

class MathText extends StatelessWidget {
  const MathText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final spans = mathTextSpans(text, style).toList();
    if (!spans.any((span) => span is WidgetSpan)) {
      return Text(text, style: style);
    }
    return Text.rich(TextSpan(children: spans), style: style);
  }
}
