import 'package:flutter/material.dart';
import 'package:venera_next/foundation/translations.dart';

class SubtitlePanelDialog extends StatelessWidget {
  const SubtitlePanelDialog({
    super.key,
    required this.controls,
    required this.itemCount,
    required this.itemBuilder,
    required this.actions,
  });

  final List<Widget> controls;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final height =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).vertical -
        MediaQuery.paddingOf(context).vertical;
    final compact = height < 420;
    final title = 'Chapter subtitles'.tl;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      title: compact ? null : Text(title),
      semanticLabel: title,
      contentPadding: compact ? const EdgeInsets.fromLTRB(20, 12, 20, 0) : null,
      content: SizedBox(
        width: 480,
        child: CustomScrollView(
          shrinkWrap: true,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (compact)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ...controls,
                ],
              ),
            ),
            SliverList.builder(itemCount: itemCount, itemBuilder: itemBuilder),
          ],
        ),
      ),
      actionsPadding: compact ? const EdgeInsets.fromLTRB(12, 0, 12, 8) : null,
      actions: actions,
    );
  }
}
