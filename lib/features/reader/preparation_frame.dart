import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/foundation/translations.dart';

/// Keeps an explicit exit available before a reader viewport is ready.
class ReaderPreparationFrame extends StatelessWidget {
  const ReaderPreparationFrame({
    super.key,
    required this.onBack,
    this.title = '',
    this.child,
  });

  final VoidCallback onBack;
  final String title;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): onBack},
    child: Focus(
      autofocus: true,
      child: Column(
        children: [
          Appbar(
            title: Text(title),
            leading: Tooltip(
              message: 'Back'.tl,
              child: IconButton(
                key: const ValueKey('reader-preparation-back'),
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
              ),
            ),
          ),
          Expanded(
            child: child == null
                ? const Center(
                    child: SizedBox.square(
                      dimension: 32,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: child,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    ),
  );
}
