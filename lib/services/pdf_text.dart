import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

/// Text helpers for printed documents.
///
/// The PDF library draws glyphs one by one and cannot join Hindi (Devanagari)
/// letters and matras, so Hindi text is drawn by Flutter's own text engine
/// (which shapes it correctly) and placed in the PDF as a sharp image. Plain
/// English text stays real PDF text. Both use the bundled Poppins font, which
/// also has the ₹ sign.
class PdfText {
  PdfText._();

  static const double _scale = 4;

  static pw.ThemeData? _theme;

  /// Poppins regular/bold theme for every printed document.
  static Future<pw.ThemeData> theme() async {
    final cached = _theme;
    if (cached != null) return cached;
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Poppins-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Poppins-Bold.ttf'),
    );
    return _theme = pw.ThemeData.withFont(base: regular, bold: bold);
  }

  /// True for text with letters from Indian scripts (Hindi, Marathi, Bengali,
  /// Gujarati, Punjabi, Tamil, Telugu, Kannada, Malayalam, Odia).
  static bool needsShaping(String text) =>
      text.runes.any((r) => r >= 0x0900 && r <= 0x0DFF);

  /// A text widget for [text]. Pass [maxWidth] (in PDF points) where Hindi
  /// text may need to wrap, for example an address.
  static Future<pw.Widget> text(
    String text, {
    double fontSize = 10,
    bool bold = false,
    double? maxWidth,
    pw.TextAlign align = pw.TextAlign.left,
  }) async {
    if (!needsShaping(text)) {
      return pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: fontSize,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      );
    }
    try {
      return await _image(text, fontSize, bold, maxWidth, align);
    } catch (error) {
      debugPrint('[PdfText] could not draw text: $error');
      return pw.Text(text, style: pw.TextStyle(fontSize: fontSize));
    }
  }

  static Future<pw.Widget> _image(
    String text,
    double fontSize,
    bool bold,
    double? maxWidth,
    pw.TextAlign align,
  ) async {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Poppins',
          fontSize: fontSize,
          height: 1.25,
          color: Colors.black,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: switch (align) {
        pw.TextAlign.center => TextAlign.center,
        pw.TextAlign.right => TextAlign.right,
        _ => TextAlign.left,
      },
    )..layout(maxWidth: maxWidth ?? double.infinity);
    final double width = painter.width.ceilToDouble().clamp(1, 4000);
    final double height = painter.height.ceilToDouble().clamp(1, 4000);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_scale);
    painter.paint(canvas, Offset.zero);
    final ui.Image image = await recorder.endRecording().toImage(
      (width * _scale).ceil(),
      (height * _scale).ceil(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    painter.dispose();
    if (data == null) throw StateError('Text image is empty.');
    return pw.Image(
      pw.MemoryImage(data.buffer.asUint8List()),
      width: width,
      height: height,
    );
  }
}
