import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/empty_state.dart';

/// Local Trash / Recycle Bin allowing restore or permanent deletion.
class TrashScreen extends StatelessWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = context.watch<AppController>();
    final items = ctrl.trashedDocuments;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.trash),
        actions: [
          if (items.isNotEmpty)
            TextButton(
              onPressed: () async {
                final ok = await showConfirmDialog(
                  context,
                  title: l10n.emptyTrash,
                  message: l10n.emptyTrashConfirm(items.length),
                  confirmLabel: l10n.emptyTrash,
                  cancelLabel: l10n.cancel,
                  destructive: true,
                );
                if (ok) await ctrl.emptyTrash();
              },
              child: Text(
                l10n.emptyTrash,
                style: TextStyle(color: cs.error),
              ),
            ),
        ],
      ),
      body: items.isEmpty
          ? EmptyState(
              icon: Icons.delete_outline,
              title: l10n.trashEmpty,
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, idx) {
                final doc = items[idx];
                final thumbFile = doc.pages.isNotEmpty
                    ? File(ctrl.paths.thumbnailPath(doc.pages.first.thumbnailFile))
                    : null;
                return Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: Container(
                      width: 44,
                      height: 54,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: cs.outline),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: (thumbFile != null && thumbFile.existsSync())
                          ? Image.file(thumbFile, fit: BoxFit.cover)
                          : const Icon(Icons.description_outlined, size: 20),
                    ),
                    title: Text(
                      doc.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                    subtitle: Text('${doc.pages.length} ${l10n.pages}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: l10n.restore,
                          icon: const Icon(Icons.restore_from_trash_outlined),
                          onPressed: () => ctrl.restoreFromTrash(doc.id),
                        ),
                        IconButton(
                          tooltip: l10n.deletePermanently,
                          icon: Icon(Icons.delete_forever_outlined, color: cs.error),
                          onPressed: () async {
                            final ok = await showConfirmDialog(
                              context,
                              title: l10n.deletePermanently,
                              message: l10n.deleteDocConfirm(doc.title),
                              confirmLabel: l10n.delete,
                              cancelLabel: l10n.cancel,
                              destructive: true,
                            );
                            if (ok) await ctrl.deletePermanently(doc.id);
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
