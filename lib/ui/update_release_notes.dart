import 'package:flutter/material.dart';

/// The official release body is untrusted text. Format the subset used by
/// MoonRoad release notes without interpreting HTML or activating links.
class UpdateReleaseNotes extends StatelessWidget {
  const UpdateReleaseNotes({super.key, required this.notes});

  final String notes;

  @override
  Widget build(BuildContext context) {
    final spans = <TextSpan>[];
    final lines = notes.split(RegExp(r'\r?\n'));
    final heading = RegExp(r'^#{1,6}\s+(.+)$');
    final bullet = RegExp(r'^\s*[-*+]\s+(.+)$');
    final inline = RegExp(r'\*\*([^*\n]+)\*\*|`([^`\n]+)`');
    List<TextSpan> inlineSpans(String text) {
      final parts = <TextSpan>[];
      var last = 0;
      for (final match in inline.allMatches(text)) {
        if (match.start > last) {
          parts.add(TextSpan(text: text.substring(last, match.start)));
        }
        parts.add(TextSpan(
          text: match.group(1) ?? match.group(2),
          style: match.group(1) != null
              ? const TextStyle(fontWeight: FontWeight.w600)
              : const TextStyle(fontFamily: 'monospace'),
        ));
        last = match.end;
      }
      if (last < text.length) parts.add(TextSpan(text: text.substring(last)));
      return parts;
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final title = heading.firstMatch(line.trim());
      final item = bullet.firstMatch(line);
      if (title != null) {
        spans.add(TextSpan(
          style: const TextStyle(fontWeight: FontWeight.w600),
          children: inlineSpans(title.group(1)!),
        ));
      } else if (item != null) {
        spans.add(const TextSpan(text: '• '));
        spans.addAll(inlineSpans(item.group(1)!));
      } else if (!RegExp(r'^\s*(?:-{3,}|\*{3,}|_{3,})\s*$').hasMatch(line)) {
        spans.addAll(inlineSpans(line));
      }
      if (i < lines.length - 1) spans.add(const TextSpan(text: '\n'));
    }
    return SelectableText.rich(TextSpan(children: spans));
  }
}
