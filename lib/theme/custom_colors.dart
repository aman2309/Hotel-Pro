import 'package:flutter/material.dart';

/// The single palette for every screen and reusable app control.
abstract final class CustomColors {
  static const splashStart = Color(0xFF17181B);
  static const splashEnd = Color(0xFF3F4148);
  static const splashRing = Color(0x66D4D4D8);
  static const splashGlass = Color(0x0FFFFFFF);
  static const splashGlow = Color(0x334B4D55);
  static const neutralTint = Color(0xFFECEEF1);
  static const surface = Color(0xFFFFFFFF);
  // Room status colors: deep accents on clearly visible tinted backgrounds.
  static const available = Color(0xFF14483C);
  static const availableTint = Color(0xFFC6E3D0);
  static const booked = Color(0xFF9B2340);
  static const bookedTint = Color(0xFFF2C9D3);
  static const cleaning = Color(0xFF7A4A08);
  static const cleaningTint = Color(0xFFF8D99A);
  static const closed = Color(0xFF5A3D32);
  static const closedTint = Color(0xFFE0CCC1);
  static const shadow = Color(0x0A18181B);
  static const background = Color(0xFFF5F6F8);
  static const text = Color(0xFF202124);
  static const muted = Color(0xFF70737C);
  static const primary = Color(0xFF202124);
  static const button = Color(0xFF202124);
  static const onButton = Colors.white;
  static const error = Color(0xFFB94C68);
  static const border = Color(0xFFE2E4E8);
  static const fieldBackground = Color(0xFFF3F4F6);
  static const bannerStart = Color(0xFFEDEEF1);
  static const bannerEnd = Color(0xFFDADCE2);
  static const bannerText = Color(0xFF27282D);
  static const bannerAccent = Color(0xFF555862);
  static const gold = Color(0xFF555862);
  static const bannerRing = Colors.white54;
  static const tabBackground = Color(0xFFECEEF1);
  static const selectedTab = Colors.white;
  static const transparent = Colors.transparent;
  static const disabledBackground = Color(0xFFE4E6EA);
}
