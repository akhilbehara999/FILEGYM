import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';

class WorkspaceTool {
  const WorkspaceTool({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
}

TextStyle _titleStyle(BuildContext context) => Theme.of(
  context,
).textTheme.bodyMedium!.copyWith(fontSize: 15, fontWeight: FontWeight.w900);

double _longestWordWidth(
  BuildContext context,
  String title,
  TextScaler scaler,
) {
  final style = _titleStyle(context);
  var widest = 0.0;
  for (final word in title.split(RegExp(r'\s+'))) {
    final painter = TextPainter(
      text: TextSpan(text: word, style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    widest = math.max(widest, painter.width);
    painter.dispose();
  }
  return widest;
}

/// Content-sized cards avoid cutting off long labels and subtitles. Narrow
/// screens and large text settings fall back to one column rather than clipping.
class WorkspaceTools extends StatelessWidget {
  const WorkspaceTools({super.key, required this.tools});

  final List<WorkspaceTool> tools;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
        final scaler = MediaQuery.textScalerOf(context);
        final longest = tools.fold<double>(
          0,
          (width, tool) =>
              math.max(width, _longestWordWidth(context, tool.title, scaler)),
        );
        final minCardWidth = math.max(148.0 * scale, longest + 30);
        final twoColumns = constraints.maxWidth >= minCardWidth * 2 + gap;
        final cardWidth = twoColumns
            ? (constraints.maxWidth - gap) / 2
            : constraints.maxWidth;
        return SingleChildScrollView(
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final tool in tools)
                SizedBox(
                  width: cardWidth,
                  child: _WorkspaceCard(tool: tool),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _WorkspaceCard extends StatelessWidget {
  const _WorkspaceCard({required this.tool});

  final WorkspaceTool tool;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Material(
      color: theme.cardTheme.color ?? theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: tool.color.withValues(alpha: 0.4), width: 2),
      ),
      child: InkWell(
        onTap: tool.onTap,
        borderRadius: BorderRadius.circular(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 158),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    CircleAvatar(
                      radius: 21,
                      backgroundColor: tool.color.withValues(alpha: 0.12),
                      child: Icon(tool.icon, color: tool.color, size: 22),
                    ),
                    Icon(LucideIcons.arrowRight, color: tool.color, size: 16),
                  ],
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final systemScaler = MediaQuery.textScalerOf(context);
                    final wordWidth = _longestWordWidth(
                      context,
                      tool.title,
                      systemScaler,
                    );
                    final scaler = wordWidth > constraints.maxWidth
                        ? TextScaler.linear(
                            systemScaler.scale(15) /
                                15 *
                                (constraints.maxWidth - 1) /
                                wordWidth,
                          )
                        : systemScaler;
                    return Text(
                      tool.title,
                      textScaler: scaler,
                      style: _titleStyle(context).copyWith(
                        color: dark ? Colors.white : const Color(0xFF111116),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 5),
                Text(
                  tool.subtitle,
                  style: TextStyle(
                    color: dark ? Colors.white70 : const Color(0xFF565865),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
