// Formateadores de texto, fechas y códigos GS1.
// Parte de main.dart (se movió tal cual desde main.dart).
part of '../main.dart';

// =====================================================================
// 2. FORMATEADORES AUTOMÁTICOS
// =====================================================================

class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    return TextEditingValue(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}

/// Ubicación de rack al digitar: pone solo los guiones ("A" → "A-", "A01" → "A-01-", "A0102" → "A-01-02").
/// Otros códigos (ESTANTE-GIWI, ANDEN, MERMA…) quedan tal cual se escriben, en mayúsculas.
class UbicacionRackInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    String t = newValue.text.toUpperCase();
    final creciendo = t.length > oldValue.text.length;
    // Letra + letra: no es rack (ej. "ES" de ESTANTE): se quita el guion que se puso después de la primera letra
    if (RegExp(r'^[A-Z]-[A-Z]').hasMatch(t)) t = t[0] + t.substring(2);
    final m = RegExp(r'^([A-Z])([\d-]*)$').firstMatch(t);
    if (m != null) {
      final d = m.group(2)!.replaceAll('-', '');
      if (d.length <= 4) {
        final b = StringBuffer(m.group(1)!);
        if (d.isNotEmpty || creciendo) b.write('-');
        b.write(d.length > 2 ? d.substring(0, 2) : d);
        if (d.length > 2 || (d.length == 2 && creciendo)) b.write('-');
        if (d.length > 2) b.write(d.substring(2));
        t = b.toString();
      }
    }
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

class FechaInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    String digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length > 8) digits = digits.substring(0, 8);

    final buffer = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      buffer.write(digits[i]);
      if ((i == 1 || i == 3) && i != digits.length - 1) {
        buffer.write('/');
      }
    }
    final formatted = buffer.toString();
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

class UbicacionInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    // Permite borrar limpiamente sin forzar la reaparición del guion
    if (oldValue.text.length > newValue.text.length) {
      return TextEditingValue(
        text: newValue.text.toUpperCase(),
        selection: newValue.selection,
      );
    }

    String text = newValue.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final buffer = StringBuffer();
    for (int i = 0; i < text.length; i++) {
      buffer.write(text[i]);
      // Inserta guion tras la zona (posición 0) y el pasillo (posición 2)
      if (i == 0 || i == 2) {
        buffer.write('-');
      }
    }

    String formatted = buffer.toString();
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

String? normalizarFechaSql(String? fechaTexto) {
  final texto = (fechaTexto ?? '').trim();
  if (texto.isEmpty) return null;

  final formatos = [
    DateFormat('yyyy-MM-dd'),
    DateFormat('dd.MM.yyyy'),
    DateFormat('dd-MM-yyyy'),
    DateFormat('dd/MM/yyyy'),
    DateFormat('MM.dd.yyyy'),
    DateFormat('MM/dd/yyyy'),
    DateFormat('MM-dd-yyyy'),
  ];

  for (final fmt in formatos) {
    try {
      final dt = fmt.parseStrict(texto);
      // Supabase (o el trigger) exige explícitamente DD-MM-YYYY con guiones
      return DateFormat('dd-MM-yyyy').format(dt);
    } catch (_) {}
  }

  if (RegExp(r'^\d{6}$').hasMatch(texto)) {
    final yy = texto.substring(0, 2);
    final mm = texto.substring(2, 4);
    var dd = texto.substring(4, 6);
    if (dd == '00') dd = '28';
    return '$dd-$mm-20$yy';
  }
  
  // Si no hizo match con nada, forzamos guiones
  return texto.replaceAll('/', '-').replaceAll('.', '-');
}

Map<String, dynamic> parsearCodigoGs1128(String cadenaCruda) {
  var s = cadenaCruda.trim().replaceFirst(RegExp(r'^\]C1'), '');
  final Map<String, dynamic> resultado = {};
  if (s.isEmpty) return resultado;

  if (s.contains('(') && s.contains(')')) {
    final exp = RegExp(r'\((\d{2,4})\)(.*?)(?=\(\d{2,4}\)|$)');
    for (final match in exp.allMatches(s)) {
      final ai = match.group(1)!;
      final val = match.group(2)!.trim();
      if (ai == '00' && val.length >= 18) {
        resultado['sscc'] = val.substring(0, 18);
      } else if ((ai == '01' || ai == '02') && val.length >= 14) {
        resultado['gtin'] = val.substring(0, 14);
      } else if (ai == '37') {
        final mCant = RegExp(r'^(\d+)').firstMatch(val);
        if (mCant != null) resultado['cajas'] = int.parse(mCant.group(1)!);
      } else if ((ai == '15' || ai == '17') && val.length >= 6) {
        final yy = val.substring(0, 2);
        final mm = val.substring(2, 4);
        var dd = val.substring(4, 6);
        if (dd == '00') dd = '28';
        resultado['vencimiento'] = '$dd/$mm/20$yy';
      } else if (ai == '10') {
        resultado['lote'] = val.toUpperCase();
      } else if (ai == '400') {
        resultado['oc'] = val.toUpperCase();
      }
    }
    return resultado;
  }

  var restante = s;
  while (restante.isNotEmpty) {
    restante = restante.replaceFirst(RegExp(r'^[\x1d\s]+'), '');
    final m00 = RegExp(r'^00(\d{18})(?:1[57](\d{6}))?(?:10([A-Za-z0-9\-_]+))?$')
        .firstMatch(restante);
    if (m00 != null) {
      resultado['sscc'] = m00.group(1);
      if (m00.group(2) != null) {
        final v = m00.group(2)!;
        resultado['vencimiento'] =
            '${v.substring(4, 6)}/${v.substring(2, 4)}/20${v.substring(0, 2)}';
      }
      if (m00.group(3) != null) resultado['lote'] = m00.group(3)!.toUpperCase();
      break;
    }

    final m02 = RegExp(r'^0[12](\d{14})(.*)$').firstMatch(restante);
    if (m02 != null) {
      resultado['gtin'] = m02.group(1);
      restante = m02.group(2)!;
      final m37400 =
          RegExp(r'^37(\d{1,4})400([A-Za-z0-9\-_]+)$').firstMatch(restante);
      if (m37400 != null) {
        resultado['cajas'] = int.parse(m37400.group(1)!);
        resultado['oc'] = m37400.group(2)!.toUpperCase();
        break;
      }
      continue;
    }
    break;
  }
  return resultado;
}
