// Reader of the encyclopedia: one article or the list of all of them. Usually in a dialog above the
// page so that the result stays where it is; on a phone it fills the screen.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../layout.dart';
import '../assistant/answer_markdown.dart';
import 'encyclopedia.dart';

/// Opens the article with the id [article], or the contents if it is `null`.
Future<void> showEncyclopedia(BuildContext context, {String? article}) =>
    showDialog<void>(
      context: context,
      builder: (_) => EncyclopediaDialog(article: article),
    );

class EncyclopediaDialog extends StatelessWidget {
  const EncyclopediaDialog({super.key, this.article});

  /// Id of the first article; `null`: the contents.
  final String? article;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final content = EncyclopediaReader(
      article: article,
      onClose: () => Navigator.of(context).pop(),
    );
    return size.width < compactWidth
        ? Dialog.fullscreen(child: SafeArea(child: content))
        : Dialog(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 760,
                maxHeight: size.height * 0.85,
              ),
              child: content,
            ),
          );
  }
}

/// The reader itself; fills the room it gets.
class EncyclopediaReader extends ConsumerStatefulWidget {
  const EncyclopediaReader({super.key, this.article, this.onClose});

  /// Id of the first article; `null`: the contents.
  final String? article;

  /// Closes what the reader is shown in; `null`: no button for it.
  final VoidCallback? onClose;

  @override
  ConsumerState<EncyclopediaReader> createState() => _EncyclopediaReaderState();
}

class _EncyclopediaReaderState extends ConsumerState<EncyclopediaReader> {
  /// The pages shown so far, the current one last; `null` is the contents.
  late final List<String?> _pages = [widget.article];

  void _go(String? page) {
    if (page != _pages.last) setState(() => _pages.add(page));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final page = _pages.last;
    final loaded = ref.watch(encyclopediaProvider);
    final book = loaded.value;
    final text = page == null ? null : book?.text(page, l.localeName);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Row(
            children: [
              if (_pages.length > 1)
                IconButton(
                  key: const Key('encyclopedia.back'),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => setState(_pages.removeLast),
                )
              else
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Icon(Icons.menu_book_outlined),
                ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    text?.title ?? l.encyclopediaTitle,
                    key: const Key('encyclopedia.title'),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
              if (page != null)
                IconButton(
                  key: const Key('encyclopedia.contents'),
                  tooltip: l.encyclopediaContentsTooltip,
                  icon: const Icon(Icons.toc),
                  onPressed: () => _go(null),
                ),
              if (widget.onClose case final onClose?)
                IconButton(
                  key: const Key('encyclopedia.close'),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close),
                  onPressed: onClose,
                ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: book == null
              ? Center(
                  child: loaded.hasError
                      ? Text(l.encyclopediaUnavailable)
                      : const CircularProgressIndicator(),
                )
              : SelectionArea(
                  child: SingleChildScrollView(
                    // Every page starts at its top.
                    key: ValueKey((_pages.length, page)),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    child: page == null
                        ? _Contents(book: book, onArticle: _go)
                        : text == null
                        ? Text(l.encyclopediaUnavailable)
                        : _ArticleBody(text: text, onArticle: _go),
                  ),
                ),
        ),
      ],
    );
  }
}

class _ArticleBody extends StatelessWidget {
  const _ArticleBody({required this.text, required this.onArticle});

  final ArticleText text;
  final void Function(String id) onArticle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text(text.summary, style: theme.textTheme.bodyLarge),
        DefaultTextStyle.merge(
          style: theme.textTheme.bodyMedium,
          child: AnswerMarkdown(
            text: text.body,
            onPage: (target) {
              if (target.endsWith('.md')) {
                onArticle(target.substring(0, target.length - 3));
              }
            },
          ),
        ),
      ],
    );
  }
}

/// All articles by category.
class _Contents extends StatelessWidget {
  const _Contents({required this.book, required this.onArticle});

  final Encyclopedia book;
  final void Function(String id) onArticle;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.encyclopediaIntro),
        for (final c in book.categories)
          if (c.ids.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              c.title[l.localeName] ?? c.title['en']!,
              style: theme.textTheme.titleMedium,
            ),
            for (final id in c.ids)
              TextButton(
                key: Key('encyclopedia.article.$id'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
                onPressed: () => onArticle(id),
                child: Text(book.text(id, l.localeName)!.title),
              ),
          ],
      ],
    );
  }
}
