//    ByteChat
//    Copyright (C) 2026 Saurabh Kumar Yadav
//
//    This program is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.
//
//    This program is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.
//
//    You should have received a copy of the GNU General Public License
//    along with this program.  If not, see <https://www.gnu.org/licenses/>.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';
import 'pixel_kit.dart';

void pixelToast(BuildContext context, String message, {bool danger = false}) {
  final p = context.pal;
  final color = danger ? p.danger : p.accent;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        shape: RoundedRectangleBorder(
          borderRadius: context.shape.corners,
          side: BorderSide(color: color, width: AppTheme.frame),
        ),
        content: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              danger ? '!!' : '>',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: color),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
}

Future<T?> pixelDialog<T>(
  BuildContext context, {
  required String title,
  required Widget content,
  required List<Widget> actions,
  bool dismissible = true,
  Color? accent,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierColor: Colors.black.withValues(alpha: 0.82),
    builder: (context) {
      final p = context.pal;
      final color = accent ?? p.accent;
      return AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: context.shape.corners,
          side: BorderSide(color: color, width: AppTheme.frame),
        ),
        titlePadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        title: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: color, width: 1)),
          ),
          child: Text(
            title.toUpperCase(),
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(color: color),
          ),
        ),
        content: content,
        actions: actions.isEmpty
            ? null
            : [
                Row(
                  children:
                      actions
                          .expand(
                            (a) => [
                              Expanded(child: a),
                              const SizedBox(width: 10),
                            ],
                          )
                          .toList()
                        ..removeLast(),
                ),
              ],
      );
    },
  );
}

Future<bool> pixelConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'confirm',
  String cancelLabel = 'cancel',
  bool danger = false,
}) async {
  final result = await pixelDialog<bool>(
    context,
    title: title,
    accent: danger ? context.pal.danger : null,
    content: Text(message, style: Theme.of(context).textTheme.bodyMedium),
    actions: [
      PixelButton(
        label: cancelLabel,
        kind: PixelButtonKind.ghost,
        compact: true,
        onPressed: () => Navigator.of(context).pop(false),
      ),
      PixelButton(
        label: confirmLabel,
        kind: danger ? PixelButtonKind.danger : PixelButtonKind.primary,
        compact: true,
        onPressed: () => Navigator.of(context).pop(true),
      ),
    ],
  );
  return result ?? false;
}

/// A vertical list of choices. Returns the chosen index, or null.
///
/// `pixelConfirm` puts two buttons side by side, which stops working the
/// moment there are three of them or the labels get long.
Future<int?> pixelChoice(
  BuildContext context, {
  required String title,
  String? message,
  required List<({String label, String? icon, bool danger})> options,
  String cancelLabel = 'cancel',
}) {
  return pixelDialog<int>(
    context,
    title: title,
    content: Builder(
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (message != null) ...[
            Text(message, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 18),
          ],
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            PixelButton(
              label: options[i].label,
              icon: options[i].icon,
              kind: options[i].danger
                  ? PixelButtonKind.danger
                  : PixelButtonKind.primary,
              compact: true,
              onPressed: () => Navigator.of(context).pop(i),
            ),
          ],
          const SizedBox(height: 10),
          PixelButton(
            label: cancelLabel,
            kind: PixelButtonKind.ghost,
            compact: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    ),
    actions: const [],
  );
}

Future<String?> pixelPrompt(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String? hint,
  String? helper,
  String? prefixText,
  String? Function(String?)? validator,
  TextCapitalization textCapitalization = TextCapitalization.none,
  String confirmLabel = 'save',
}) {
  return pixelDialog<String>(
    context,
    title: title,
    content: _PromptField(
      label: label,
      initial: initial,
      hint: hint,
      helper: helper,
      prefixText: prefixText,
      validator: validator,
      textCapitalization: textCapitalization,
      confirmLabel: confirmLabel,
    ),
    actions: const [],
  );
}

class _PromptField extends StatefulWidget {
  const _PromptField({
    required this.label,
    required this.initial,
    required this.confirmLabel,
    this.hint,
    this.helper,
    this.prefixText,
    this.validator,
    this.textCapitalization = TextCapitalization.none,
  });

  final String label;
  final String initial;
  final String confirmLabel;
  final String? hint;
  final String? helper;
  final String? prefixText;
  final String? Function(String?)? validator;
  final TextCapitalization textCapitalization;

  @override
  State<_PromptField> createState() => _PromptFieldState();
}

class _PromptFieldState extends State<_PromptField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState?.validate() ?? false) {
      Navigator.of(context).pop(_controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PixelField(
            controller: _controller,
            label: widget.label,
            hint: widget.hint,
            helper: widget.helper,
            prefixText: widget.prefixText,
            validator: widget.validator,
            autofocus: true,
            autocorrect: widget.textCapitalization != TextCapitalization.none,
            textCapitalization: widget.textCapitalization,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: PixelButton(
                  label: 'cancel',
                  kind: PixelButtonKind.ghost,
                  compact: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PixelButton(
                  label: widget.confirmLabel,
                  compact: true,
                  onPressed: _submit,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One line in a [pixelMenu].
class PixelMenuItem<T> {
  const PixelMenuItem({
    required this.value,
    required this.label,
    required this.icon,
    this.detail,
    this.danger = false,
  });

  final T value;
  final String label;
  final String icon;

  /// A second line, for saying what an action will actually do.
  final String? detail;
  final bool danger;
}

/// The sheet behind a long press or an overflow button.
///
/// A sheet rather than a dialog: these menus hang off something the user
/// just touched near the bottom of the screen, and a centred dialog pulls
/// the eye away from it. It also leaves room for a row of actions without
/// the cramped two-across layout [pixelConfirm] uses.
Future<T?> pixelMenu<T>(
  BuildContext context, {
  required List<PixelMenuItem<T>> items,
  String? title,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (context) {
      final p = context.pal;
      final text = Theme.of(context).textTheme;
      return SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: context.shape.corners,
            border: Border.all(color: p.accent, width: AppTheme.frame),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: p.border)),
                  ),
                  child: Text(
                    title.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall?.copyWith(color: p.accent),
                  ),
                ),
              // By position, not by value: two items that happen to be equal
              // consts would otherwise both draw as the last row.
              for (var i = 0; i < items.length; i++)
                _MenuRow<T>(item: items[i], last: i == items.length - 1),
            ],
          ),
        ),
      );
    },
  );
}

class _MenuRow<T> extends StatelessWidget {
  const _MenuRow({required this.item, required this.last});

  final PixelMenuItem<T> item;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final text = Theme.of(context).textTheme;
    final color = item.danger ? p.danger : p.ink;

    return DecoratedBox(
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: p.border)),
      ),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).pop(item.value);
        },
        highlightColor: p.surfaceAlt,
        splashColor: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            children: [
              PixelIcon(item.icon, size: 16, color: color),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.label.toUpperCase(),
                      style: text.titleSmall?.copyWith(color: color),
                    ),
                    if (item.detail != null) ...[
                      const SizedBox(height: 3),
                      Text(item.detail!, style: text.bodySmall),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
