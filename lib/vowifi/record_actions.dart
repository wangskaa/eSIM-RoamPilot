import 'l10n.dart';
import 'package:flutter/material.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';

class RecordSelection extends ChangeNotifier {
  bool editing = false;
  bool busy = false;
  final selected = <int>{};
  bool _disposed = false;
  int _scopeGeneration = 0;

  void clear() {
    if (_disposed) return;
    _scopeGeneration++;
    selected.clear();
    notifyListeners();
  }

  void retain(Set<int> ids) {
    if (_disposed || ids.containsAll(selected)) return;
    selected.retainAll(ids);
    _scopeGeneration++;
    notifyListeners();
  }

  void toggleMode() {
    if (_disposed || busy) return;
    editing = !editing;
    clear();
  }

  void toggle(Set<int> ids) {
    if (_disposed || busy || ids.isEmpty) return;
    if (selected.containsAll(ids)) {
      selected.removeAll(ids);
    } else {
      selected.addAll(ids);
    }
    notifyListeners();
  }

  Future<void> perform(
    BuildContext context,
    Set<int> ids,
    Future<void> Function(Set<int>) action, {
    bool deleting = false,
  }) async {
    if (_disposed || busy || ids.isEmpty || !context.mounted) return;
    final snapshot = Set<int>.unmodifiable(ids);
    final generation = _scopeGeneration;
    busy = true;
    notifyListeners();
    try {
      if (deleting) {
        final yes = await showDialog<bool>(
          context: context,
          builder: (context) {
            final tokens = PilotThemeTokens.of(context);
            return SimpleDialogContainer(
              title: voWifiL10n(context).voWifiDeleteRecords,
              maxWidth: 400,
              headerAction: PilotIconBox(
                icon: Icons.delete_outline_rounded,
                tone: tokens.danger,
                size: 32,
                iconSize: 17,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      voWifiL10n(
                        context,
                      ).voWifiDeleteRecordCount(snapshot.length),
                      style: TextStyle(
                        color: tokens.textSecondary,
                        height: 1.48,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: Text(voWifiL10n(context).voWifiCancel),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => Navigator.pop(context, true),
                          style: TextButton.styleFrom(
                            foregroundColor: tokens.danger,
                          ),
                          child: Text(voWifiL10n(context).voWifiDelete),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
        if (yes != true) return;
      }
      if (_disposed || !context.mounted || generation != _scopeGeneration) {
        return;
      }
      await action(snapshot);
      if (!_disposed) selected.removeAll(snapshot);
    } catch (_) {
      if (!_disposed && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              voWifiL10n(context).voWifiCouldNotUpdateRecordsTryAgain,
            ),
          ),
        );
      }
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

Widget recordToolbar(
  BuildContext context,
  RecordSelection selection,
  Set<int> ids,
  Future<void> Function(Set<int>) remove,
) {
  if (ids.isEmpty && !selection.editing) {
    return const SizedBox.shrink();
  }
  final visibleSelected = selection.selected.intersection(ids);
  return SizedBox(
    width: double.infinity,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Align(
        alignment: selection.editing
            ? AlignmentDirectional.centerStart
            : AlignmentDirectional.centerEnd,
        child: Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton(
              onPressed: selection.busy ? null : selection.toggleMode,
              child: Text(
                selection.editing
                    ? voWifiL10n(context).voWifiDone
                    : voWifiL10n(context).voWifiEdit,
              ),
            ),
            if (selection.editing) ...[
              Text(
                voWifiL10n(
                  context,
                ).voWifiSelectedRecordCount(visibleSelected.length),
              ),
              TextButton(
                onPressed: selection.busy || ids.isEmpty
                    ? null
                    : () => selection.toggle(ids),
                child: Text(
                  ids.isNotEmpty && selection.selected.containsAll(ids)
                      ? voWifiL10n(context).voWifiDeselectAll
                      : voWifiL10n(context).voWifiSelectAll,
                ),
              ),
              TextButton(
                onPressed: selection.busy || visibleSelected.isEmpty
                    ? null
                    : () => selection.perform(
                        context,
                        visibleSelected,
                        remove,
                        deleting: true,
                      ),
                child: Text(voWifiL10n(context).voWifiDeleteSelected),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

Widget recordSwipe(
  BuildContext context, {
  required String identity,
  required Set<int> ids,
  required bool unread,
  required RecordSelection selection,
  required Future<void> Function(Set<int>) read,
  required Future<void> Function(Set<int>) remove,
  required Widget child,
}) {
  if (ids.isEmpty) return child;
  final tokens = PilotThemeTokens.of(context);
  return Dismissible(
    key: ValueKey('record-$identity'),
    direction: selection.busy || selection.editing
        ? DismissDirection.none
        : DismissDirection.horizontal,
    background: Container(
      color: tokens.dangerSolid,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.all(20),
      child: Text(
        voWifiL10n(context).voWifiDelete,
        style: TextStyle(
          color: tokens.switchThumbOn,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    secondaryBackground: Container(
      color: tokens.primarySolid,
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.all(20),
      child: Text(
        voWifiL10n(context).voWifiRead,
        style: TextStyle(
          color: tokens.switchThumbOn,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    confirmDismiss: (direction) async {
      await selection.perform(
        context,
        ids,
        direction == DismissDirection.endToStart ? read : remove,
        deleting: direction == DismissDirection.startToEnd,
      );
      return false;
    },
    child: Row(
      children: [
        if (selection.editing)
          Checkbox(
            value: selection.selected.containsAll(ids),
            activeColor: tokens.primary,
            onChanged: selection.busy ? null : (_) => selection.toggle(ids),
          )
        else if (unread)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Icon(Icons.circle, size: 8, color: tokens.primary),
          ),
        Expanded(
          child: selection.editing
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: selection.busy ? null : () => selection.toggle(ids),
                  child: IgnorePointer(child: child),
                )
              : child,
        ),
      ],
    ),
  );
}
