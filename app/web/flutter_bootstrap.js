// Bootstrap of the web demo (template, filled in by `flutter build web`). Loads the app without
// Flutter's own (deprecated) service worker: coi-serviceworker.js owns the scope, and a second
// worker there would replace it and make the page reload in a loop.
{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load();
