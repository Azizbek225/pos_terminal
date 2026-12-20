/// Skaner kiritgan matnni tozalash.
///
/// USB/Bluetooth skaner klaviatura bo'lib ishlaydi: Windows'da rus (kirill)
/// klaviatura tanlangan bo'lsa, `ABC123` o'rniga `ФИС123` yoziladi. Bu yerda
/// shunday belgilar tugmalar joylashuvi bo'yicha lotinchaga qaytariladi.
class ScanText {
  ScanText._();

  static const _ru = 'йцукенгшщзхъфывапролджэячсмитьбюё';
  static const _us = "qwertyuiop[]asdfghjkl;'zxcvbnm,.`";
  static final Map<String, String> _map = () {
    final m = <String, String>{};
    for (var i = 0; i < _ru.length; i++) {
      m[_ru[i]] = _us[i];
      final up = _ru[i].toUpperCase();
      if (up != _ru[i]) m[up] = _us[i].toUpperCase();
    }
    return m;
  }();

  static bool hasCyrillic(String s) => s.split('').any(_map.containsKey);

  /// Kirill tartibida yozilgan kodni lotinchaga (QWERTY) aylantirish.
  static String toLatinLayout(String s) {
    final b = StringBuffer();
    for (final ch in s.split('')) {
      b.write(_map[ch] ?? ch);
    }
    return b.toString();
  }
}
