import 'package:material_ui/material_ui.dart';

/// Lightweight, dependency-free Markdown renderer supporting headings, paragraphs,
/// bullets, inline bold/italic/code, and fenced code blocks with copy buttons.
class MarkdownMessageView extends StatelessWidget {
  const MarkdownMessageView({
    super.key,
    required this.text,
    required this.onCopyCode,
    this.textColor,
  });

  final String text;
  final void Function(String code) onCopyCode;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final blocks = _parseBlocks(text);
    final theme = Theme.of(context);
    final baseStyle = theme.textTheme.bodyMedium?.copyWith(
          color: textColor ?? theme.colorScheme.onSurface,
          height: 1.45,
        ) ??
        const TextStyle(fontSize: 15, height: 1.45);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _buildBlock(context, blocks[i], baseStyle),
        ],
      ],
    );
  }

  Widget _buildBlock(
    BuildContext context,
    _MdBlock block,
    TextStyle baseStyle,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (block.isCode) {
      return Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                children: [
                  Text(
                    block.language.isEmpty ? 'code' : block.language,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    tooltip: 'Copy code',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => onCopyCode(block.content),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(10),
              child: SelectableText(
                block.content,
                style: baseStyle.copyWith(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (block.headingLevel > 0) {
      final size = block.headingLevel == 1
          ? 20.0
          : (block.headingLevel == 2 ? 18.0 : 16.0);
      return SelectableText.rich(
        _inlineSpan(
          block.content,
          baseStyle.copyWith(fontSize: size, fontWeight: FontWeight.w700),
          scheme,
        ),
      );
    }

    if (block.isBullet) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8, top: 2),
            child: Text('•', style: baseStyle.copyWith(fontWeight: FontWeight.bold)),
          ),
          Expanded(
            child: SelectableText.rich(
              _inlineSpan(block.content, baseStyle, scheme),
            ),
          ),
        ],
      );
    }

    return SelectableText.rich(
      _inlineSpan(block.content, baseStyle, scheme),
    );
  }

  TextSpan _inlineSpan(String line, TextStyle base, ColorScheme scheme) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'(`[^`]+`|\*\*[^*]+\*\*|\*[^*]+\*)');
    var lastEnd = 0;
    for (final match in pattern.allMatches(line)) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: line.substring(lastEnd, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('`')) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: base.copyWith(
              fontFamily: 'monospace',
              fontSize: (base.fontSize ?? 14) - 1,
              backgroundColor:
                  scheme.surfaceContainerHighest.withValues(alpha: 0.65),
            ),
          ),
        );
      } else if (token.startsWith('**')) {
        spans.add(
          TextSpan(
            text: token.substring(2, token.length - 2),
            style: base.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: base.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      }
      lastEnd = match.end;
    }
    if (lastEnd < line.length) {
      spans.add(TextSpan(text: line.substring(lastEnd)));
    }
    return TextSpan(style: base, children: spans);
  }

  List<_MdBlock> _parseBlocks(String raw) {
    final lines = raw.split('\n');
    final blocks = <_MdBlock>[];
    var inCode = false;
    var codeLang = '';
    final codeBuf = <String>[];
    final paraBuf = <String>[];

    void flushPara() {
      if (paraBuf.isNotEmpty) {
        blocks.add(_MdBlock.paragraph(paraBuf.join('\n')));
        paraBuf.clear();
      }
    }

    for (final line in lines) {
      final trimmed = line.trimRight();
      if (trimmed.startsWith('```')) {
        if (inCode) {
          blocks.add(_MdBlock.code(codeBuf.join('\n'), codeLang));
          codeBuf.clear();
          codeLang = '';
          inCode = false;
        } else {
          flushPara();
          inCode = true;
          codeLang = trimmed.substring(3).trim();
        }
        continue;
      }
      if (inCode) {
        codeBuf.add(line);
        continue;
      }
      if (trimmed.trim().isEmpty) {
        flushPara();
        continue;
      }
      if (trimmed.startsWith('# ')) {
        flushPara();
        blocks.add(_MdBlock.heading(trimmed.substring(2).trim(), 1));
        continue;
      }
      if (trimmed.startsWith('## ')) {
        flushPara();
        blocks.add(_MdBlock.heading(trimmed.substring(3).trim(), 2));
        continue;
      }
      if (trimmed.startsWith('### ')) {
        flushPara();
        blocks.add(_MdBlock.heading(trimmed.substring(4).trim(), 3));
        continue;
      }
      if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
        flushPara();
        blocks.add(_MdBlock.bullet(trimmed.substring(2).trim()));
        continue;
      }
      paraBuf.add(trimmed);
    }

    if (inCode && codeBuf.isNotEmpty) {
      blocks.add(_MdBlock.code(codeBuf.join('\n'), codeLang));
    }
    flushPara();
    return blocks;
  }
}

class _MdBlock {
  const _MdBlock._({
    required this.content,
    this.isCode = false,
    this.language = '',
    this.headingLevel = 0,
    this.isBullet = false,
  });

  factory _MdBlock.paragraph(String content) => _MdBlock._(content: content);
  factory _MdBlock.code(String content, String language) =>
      _MdBlock._(content: content, isCode: true, language: language);
  factory _MdBlock.heading(String content, int level) =>
      _MdBlock._(content: content, headingLevel: level);
  factory _MdBlock.bullet(String content) =>
      _MdBlock._(content: content, isBullet: true);

  final String content;
  final bool isCode;
  final String language;
  final int headingLevel;
  final bool isBullet;
}
