import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Gives a view the keyboard when it opens (Live Loops' 1–8, the kit's letter keys), while keys it
/// does not use still reach the window's shortcuts.
class QsKeys extends StatefulWidget {
  const QsKeys({super.key, required this.onKey, required this.child});

  final KeyEventResult Function(FocusNode node, KeyEvent event) onKey;
  final Widget child;

  @override
  State<QsKeys> createState() => _QsKeysState();
}

class _QsKeysState extends State<QsKeys> {
  final _node = FocusNode(debugLabel: 'view keys');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _node.requestFocus();
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _node,
        onKeyEvent: widget.onKey,
        // A click anywhere in the view gives it the keyboard back (after typing in a field).
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) {
            final f = FocusManager.instance.primaryFocus;
            if (f == null || f.context?.widget is! EditableText) _node.requestFocus();
          },
          child: widget.child,
        ),
      );
}
