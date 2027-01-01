// The book symbol next to a result: under the mouse it says in a few sentences how the number was
// calculated, and a click or tap opens the article.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import 'encyclopedia.dart';
import 'encyclopedia_dialog.dart';

/// Explanation of [article] under the mouse (on a touch screen: after a long press) of [child].
class _ArticleTooltip extends ConsumerWidget {
  const _ArticleTooltip({required this.article, required this.child});

  final Article article;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final text = ref
        .watch(encyclopediaProvider)
        .value
        ?.text(article.id, l.localeName);
    if (text == null) {
      return Tooltip(message: l.encyclopediaOpenTooltip, child: child);
    }
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      // Opaque, as several lines of text are not readable over the results behind them.
      decoration: BoxDecoration(
        color: colors.inverseSurface,
        borderRadius: BorderRadius.circular(6),
      ),
      richMessage: TextSpan(
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: colors.onInverseSurface),
        children: [
          TextSpan(
            text: '${text.title}\n',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          TextSpan(text: '${text.summary}\n'),
          TextSpan(
            text: l.encyclopediaOpenTooltip,
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        ],
      ),
      constraints: const BoxConstraints(maxWidth: 380),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      waitDuration: const Duration(milliseconds: 250),
      child: child,
    );
  }
}

/// Book symbol that explains and opens [article].
class BookButton extends StatelessWidget {
  const BookButton(this.article, {super.key});

  final Article article;

  @override
  Widget build(BuildContext context) => _ArticleTooltip(
    article: article,
    child: IconButton(
      key: Key('book.${article.id}'),
      icon: Icon(
        Icons.menu_book_outlined,
        size: 20,
        color: Theme.of(context).colorScheme.primary,
        semanticLabel: context.l10n.encyclopediaOpenTooltip,
      ),
      visualDensity: VisualDensity.compact,
      onPressed: () => showEncyclopedia(context, article: article.id),
    ),
  );
}

/// [child], usually a heading, with the book symbol of [article] behind it.
class WithBook extends StatelessWidget {
  const WithBook(this.article, {super.key, required this.child});

  final Article article;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Flexible(child: child),
      BookButton(article),
    ],
  );
}

/// The steps of a calculation that was made, one button with the title of its article each.
class CalculationSteps extends ConsumerWidget {
  const CalculationSteps(this.articles, {super.key});

  final List<Article> articles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final book = ref.watch(encyclopediaProvider).value;
    if (book == null) return const SizedBox.shrink();
    return Wrap(
      key: const Key('calculation.steps'),
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          l.encyclopediaStepsLabel,
          style: Theme.of(context).textTheme.labelMedium,
        ),
        for (final a in articles)
          _ArticleTooltip(
            article: a,
            child: TextButton.icon(
              key: Key('step.${a.id}'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.menu_book_outlined, size: 16),
              label: Text(book.text(a.id, l.localeName)?.title ?? a.id),
              onPressed: () => showEncyclopedia(context, article: a.id),
            ),
          ),
      ],
    );
  }
}
