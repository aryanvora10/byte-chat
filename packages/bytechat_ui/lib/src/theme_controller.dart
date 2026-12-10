//    ByteChat
//    Copyright (C) 2026 Saurabh Kumar Yadav
//
//    This program is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.
//
//    This program is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.
//
//    You should have received a copy of the GNU General Public License
//    along with this program.  If not, see <https://www.gnu.org/licenses/>.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme.dart';

/// The chosen look: a style, and the owner's overrides on it.
class ThemeController extends ChangeNotifier {
  ThemeController() {
    _restore();
  }

  static const String _styleKey = 'ui_style';
  static const String _legacySkinKey = 'skin_id';
  static const String _bodyKey = 'ui_body_font';
  static const String _displayKey = 'ui_display_font';
  static const String _backdropKey = 'ui_backdrop';
  static const String _motionKey = 'ui_motion';

  Look _look = const Look(style: UiStyles.phosphor);
  Look get look => _look;

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final styleName =
        prefs.getString(_styleKey) ??
        // Carried over from the skins of earlier versions.
        switch (prefs.getString(_legacySkinKey)) {
          final legacy? => UiStyles.fromLegacySkin(legacy).name,
          null => null,
        };
    final style = StyleId.values.where((s) => s.name == styleName).firstOrNull;
    final body = AppFont.values
        .where((f) => f.name == prefs.getString(_bodyKey) && f.body)
        .firstOrNull;
    final display = AppFont.values
        .where((f) => f.name == prefs.getString(_displayKey) && !f.body)
        .firstOrNull;
    final backdrop = Backdrop.values
        .where((b) => b.name == prefs.getString(_backdropKey))
        .firstOrNull;
    final motion = MotionLevel.values
        .where((m) => m.name == prefs.getString(_motionKey))
        .firstOrNull;
    _look = Look(
      style: UiStyles.byId(style ?? StyleId.phosphor),
      bodyOverride: body,
      displayOverride: display,
      backdropOverride: backdrop,
      motionLevel: motion ?? MotionLevel.full,
    );
    notifyListeners();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_styleKey, _look.style.id.name);
    await prefs.remove(_legacySkinKey);
    final body = _look.bodyOverride;
    final display = _look.displayOverride;
    final backdrop = _look.backdropOverride;
    body == null
        ? await prefs.remove(_bodyKey)
        : await prefs.setString(_bodyKey, body.name);
    display == null
        ? await prefs.remove(_displayKey)
        : await prefs.setString(_displayKey, display.name);
    backdrop == null
        ? await prefs.remove(_backdropKey)
        : await prefs.setString(_backdropKey, backdrop.name);
    await prefs.setString(_motionKey, _look.motionLevel.name);
  }

  Future<void> _set(Look next) async {
    _look = next;
    notifyListeners();
    await _save();
  }

  /// A new style starts from its own font and backdrop: overrides made for
  /// one style rarely suit the next.
  Future<void> selectStyle(StyleId id) =>
      _set(Look(style: UiStyles.byId(id), motionLevel: _look.motionLevel));

  Future<void> selectBody(AppFont? font) => _set(
    font == null
        ? _look.copyWith(clearBody: true)
        : _look.copyWith(bodyOverride: font),
  );

  Future<void> selectDisplay(AppFont? font) => _set(
    font == null
        ? _look.copyWith(clearDisplay: true)
        : _look.copyWith(displayOverride: font),
  );

  Future<void> selectBackdrop(Backdrop? backdrop) => _set(
    backdrop == null
        ? _look.copyWith(clearBackdrop: true)
        : _look.copyWith(backdropOverride: backdrop),
  );

  Future<void> selectMotion(MotionLevel level) =>
      _set(_look.copyWith(motionLevel: level));
}
