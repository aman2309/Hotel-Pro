import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

// Tesseract.js runs the text reader inside the browser; nothing is uploaded.
const String _scriptUrl =
    'https://cdn.jsdelivr.net/npm/tesseract.js@5.1.1/dist/tesseract.min.js';

Future<void>? _loading;

Future<void> _loadScript() {
  if (globalContext.has('Tesseract')) return Future<void>.value();
  return _loading ??= () {
    final done = Completer<void>();
    final script = web.HTMLScriptElement()
      ..src = _scriptUrl
      ..async = true;
    script.onload = ((web.Event _) => done.complete()).toJS;
    script.onerror = ((web.Event _) {
      _loading = null;
      done.completeError(StateError('Could not load the ID reader.'));
    }).toJS;
    web.document.head!.appendChild(script);
    return done.future;
  }();
}

/// English text of an ID photo, read in the browser. '' when it fails.
Future<String> recognizeTextWeb(Uint8List bytes) async {
  try {
    await _loadScript().timeout(const Duration(seconds: 30));
    final tesseract = globalContext.getProperty<JSObject>('Tesseract'.toJS);
    final blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'image/jpeg'),
    );
    final promise = tesseract.callMethod<JSPromise<JSObject>>(
      'recognize'.toJS,
      blob,
      'eng'.toJS,
    );
    final result = await promise.toDart.timeout(const Duration(seconds: 90));
    final data = result.getProperty<JSObject>('data'.toJS);
    return data.getProperty<JSString>('text'.toJS).toDart;
  } catch (error) {
    debugPrint('[WEB_OCR] failed: $error');
    return '';
  }
}
