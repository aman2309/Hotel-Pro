/// Reads text from an image in the browser (web app). Android uses the
/// on-device ML Kit reader instead; on other platforms this returns ''.
export 'web_ocr_stub.dart' if (dart.library.js_interop) 'web_ocr_web.dart';
