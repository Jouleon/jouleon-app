// The articles of the Jouleon encyclopedia: how each calculation works, in German and English.
//
// The texts live in the repository jouleon/jouleon-encyclopedia. The app carries a copy of its bundle
// (`assets/encyclopedia/encyclopedia.json`, compared by `scripts/encyclopedia.sh`), so that the
// articles are there without a network and describe this version of the app.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Asset with all articles.
const encyclopediaAsset = 'assets/encyclopedia/encyclopedia.json';

/// The articles that a place in the app opens. A test checks that the bundle holds every one.
enum Article {
  overview('overview'),
  efficiency('efficiency'),
  mosfetLosses('mosfet-losses'),
  igbtDiodeLosses('igbt-diode-losses'),
  switchingEnergy('switching-energy'),
  lossesFromWaveforms('losses-from-waveforms'),
  switchingEdges('switching-edges'),
  outputCapacitor('output-capacitor'),
  buck('buck'),
  halfBridge('half-bridge'),
  boost('boost'),
  flyback('flyback'),
  pushPull('push-pull'),
  fullBridge('full-bridge'),
  dab('dab'),
  resonant('resonant'),
  b6Inverter('b6-inverter'),
  junctionTemperature('junction-temperature'),
  thermalNetwork('thermal-network'),
  temperatureCourse('temperature-course'),
  dcOperatingPoint('dc-operating-point'),
  transient('transient'),
  steadyState('steady-state'),
  acAnalysis('ac-analysis'),
  frequencyResponse('frequency-response'),
  digitalControl('digital-control'),
  controllerDesign('controller-design'),
  nonlinearLc('nonlinear-lc'),
  thyristor('thyristor'),
  spectrumPower('spectrum-power'),
  inductorLosses('inductor-losses'),
  inductorDesign('inductor-design'),
  transformerDesign('transformer-design'),
  passiveValues('passive-values'),
  passiveLosses('passive-losses'),
  conductedEmission('conducted-emission'),
  emcFilter('emc-filter'),
  radiatedEmission('radiated-emission'),
  mainsHarmonics('mains-harmonics'),
  fieldMethod('field-method'),
  fieldMagnetic('field-magnetic'),
  fieldTransient('field-transient'),
  fieldElectric('field-electric'),
  fieldThermal('field-thermal'),
  solverEquations('solver-equations'),
  solverLinear('solver-linear'),
  solverIntegration('solver-integration'),
  solverEvents('solver-events'),
  solverNewton('solver-newton'),
  solverAccuracy('solver-accuracy'),
  kernelCircuit('kernel-circuit'),
  kernelLu('kernel-lu'),
  kernelField('kernel-field'),
  missionLifetime('mission-lifetime'),
  optimizer('optimizer'),
  surrogate('surrogate'),
  measurementChain('measurement-chain');

  const Article(this.id);

  /// Name of the article in the bundle.
  final String id;
}

/// Texts of one article in one language.
class ArticleText {
  const ArticleText({
    required this.title,
    required this.summary,
    required this.body,
  });

  final String title;

  /// A few sentences of plain text, shown at the book symbol.
  final String summary;

  /// Markdown with sections, lists, formulas in code blocks and links such as `buck.md`.
  final String body;
}

/// A category with the ids of its articles for this app, in the order of the encyclopedia.
typedef ArticleCategory = ({Map<String, String> title, List<String> ids});

/// All articles.
class Encyclopedia {
  const Encyclopedia({required this.categories, required this.articles});

  /// Reads the bundle; throws a [FormatException] for a shape that this app does not know.
  factory Encyclopedia.parse(String json) {
    final root = jsonDecode(json) as Map<String, dynamic>;
    if (root['version'] != 1) {
      throw FormatException('encyclopedia version ${root['version']}');
    }
    Map<String, String> texts(Object? v) =>
        (v! as Map<String, dynamic>).cast<String, String>();
    final articles = <String, Map<String, ArticleText>>{};
    final ids = <String, List<String>>{};
    for (final a in (root['articles'] as List).cast<Map<String, dynamic>>()) {
      final id = a['id'] as String;
      final (title, summary, body) = (
        texts(a['title']),
        texts(a['summary']),
        texts(a['body']),
      );
      articles[id] = {
        for (final lang in title.keys)
          lang: ArticleText(
            title: title[lang]!,
            summary: summary[lang]!,
            body: body[lang]!,
          ),
      };
      if ((a['apps'] as List).contains('desktop')) {
        (ids[a['category'] as String] ??= []).add(id);
      }
    }
    return Encyclopedia(
      categories: [
        for (final c
            in (root['categories'] as List).cast<Map<String, dynamic>>())
          (title: texts(c['title']), ids: ids[c['id']] ?? const []),
      ],
      articles: articles,
    );
  }

  final List<ArticleCategory> categories;

  /// Texts by article id and language code.
  final Map<String, Map<String, ArticleText>> articles;

  /// The article [id] in the language [lang] (English for a language without texts); `null` if
  /// there is none.
  ArticleText? text(String id, String lang) =>
      articles[id]?[lang] ?? articles[id]?['en'];
}

/// The encyclopedia of the app's assets, read when the first book symbol is shown.
final encyclopediaProvider = FutureProvider<Encyclopedia>((ref) async {
  // Not `loadString`: it decodes a file of this size in an isolate.
  final bytes = await rootBundle.load(encyclopediaAsset);
  return Encyclopedia.parse(utf8.decode(Uint8List.sublistView(bytes)));
});
