// The shapes and conductors of the geometry editor: a few are shown as cards with all their
// inputs; many (a winding has a shape and a conductor per turn) as one row each that opens into
// its card, and only the first ones until "Show all". A page with 77 open shape cards is hundreds
// of phone screens long and slow to scroll.
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';

/// Up to this many entries every entry is shown as an open card.
const longListMin = 8;

/// Heading of a list: [title], with the number of entries when they are not all open.
String longListTitle(String title, int count) =>
    count > longListMin ? '$title ($count)' : title;

/// The entries with [ids]: open cards or, once there were more than [longListMin], rows.
class LongList extends StatefulWidget {
  const LongList({
    super.key,
    required this.keyPrefix,
    required this.ids,
    required this.row,
    required this.card,
    required this.mustOpen,
    this.onOpen,
    this.idsMove = false,
  });

  /// Prefix of the widget keys (`<prefix>.<id>.open`, `<prefix>.all`).
  final String keyPrefix;

  /// Ids of the entries, in the order shown.
  final List<int> ids;

  /// Row of the entry at an index of [ids].
  final LongListRow Function(int index) row;

  /// Card of the entry at an index of [ids]; `onClose` is `null` if it stays open.
  final Widget Function(int index, VoidCallback? onClose) card;

  /// Entries (by id) that have to be seen: an invalid input or an error.
  final bool Function(int id) mustOpen;

  /// Called with the id of an entry that is opened by a tap.
  final ValueChanged<int>? onOpen;

  /// The ids are positions, so they belong to other entries after a deletion.
  final bool idsMove;

  @override
  State<LongList> createState() => _LongListState();
}

class _LongListState extends State<LongList> {
  final _open = <int>{};
  bool _all = false;

  /// Stays set when entries are deleted, so that the rows do not all open at once.
  late bool _many = widget.ids.length > longListMin;

  @override
  void didUpdateWidget(LongList old) {
    super.didUpdateWidget(old);
    final n = widget.ids.length, before = old.ids.length;
    _many = _many || n > longListMin;
    if (n == before + 1) _open.add(widget.ids.last);
    if (n < before && widget.idsMove) _open.clear();
  }

  void _toggleAll() {
    setState(() => _all = !_all);
    if (_all) return;
    // The list got shorter above the button: back to its start.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final ids = w.ids;
    if (!_many) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (var i = 0; i < ids.length; i++) w.card(i, null)],
      );
    }
    final must = {
      for (final id in ids)
        if (w.mustOpen(id)) id,
    };
    // They stay open when the error is gone: the user is still typing there.
    _open.addAll(must);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, id) in ids.indexed)
          if (_open.contains(id))
            w.card(
              i,
              must.contains(id) ? null : () => setState(() => _open.remove(id)),
            )
          else if (_all || i < longListMin)
            _row(context, id, w.row(i)),
        if (ids.length > longListMin)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: Key('${w.keyPrefix}.all'),
              onPressed: _toggleAll,
              icon: Icon(_all ? Icons.unfold_less : Icons.unfold_more),
              label: Text(
                _all
                    ? context.l10n.field2dGeoShowFewer
                    : context.l10n.field2dGeoShowAll(ids.length),
              ),
            ),
          ),
      ],
    );
  }

  Widget _row(BuildContext context, int id, LongListRow row) {
    final theme = Theme.of(context);
    return InkWell(
      key: Key('${widget.keyPrefix}.$id.open'),
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        setState(() => _open.add(id));
        widget.onOpen?.call(id);
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            spacing: 8,
            children: [
              if (row.color case final c?)
                Container(width: 12, height: 12, color: c),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: row.title,
                    children: [
                      TextSpan(
                        text: '   ${row.detail}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(Icons.expand_more),
            ],
          ),
        ),
      ),
    );
  }
}

/// Contents of a closed entry.
class LongListRow {
  const LongListRow({required this.title, required this.detail, this.color});

  final String title, detail;

  /// Colour of the entry in the preview; `null`: none.
  final Color? color;
}

/// Closes the card of an entry; [keyPrefix] is the one of the card.
class LongListCloseButton extends StatelessWidget {
  const LongListCloseButton(this.keyPrefix, this.onClose, {super.key});

  final String keyPrefix;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => IconButton(
    key: Key('$keyPrefix.close'),
    tooltip: context.l10n.field2dGeoCloseEntryTooltip,
    onPressed: onClose,
    icon: const Icon(Icons.expand_less),
  );
}
