// ignore_for_file: invalid_use_of_protected_member
// Motor de exportación a Excel y PDF.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfExportarExcelPdf on _TerminalRfScreenState {
  Future _generarYDescargarExcelNativo({
    required String nombreHoja,
    required String nombreArchivo,
    required List cabeceras,
    required List filas,
  }) async {
    var excel = excel_lib.Excel.createExcel();
    excel_lib.Sheet sheetObject = excel[nombreHoja];
    excel.delete('Sheet1');

    excel_lib.CellStyle headerStyle = excel_lib.CellStyle(
      backgroundColorHex: excel_lib.ExcelColor.fromHexString('#1E3A8A'),
      fontColorHex: excel_lib.ExcelColor.fromHexString('#FFFFFF'),
      bold: true,
      horizontalAlign: excel_lib.HorizontalAlign.Center,
    );

    sheetObject.appendRow(cabeceras.map((h) => excel_lib.TextCellValue(h.toString())).toList());
    for (int i = 0; i < cabeceras.length; i++) {
      sheetObject
          .cell(excel_lib.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0))
          .cellStyle = headerStyle;
    }

    for (final rawFila in filas) {
      final fila = rawFila as List;
      sheetObject.appendRow(fila.map((val) => excel_lib.TextCellValue(val.toString())).toList());
    }

    final fileBytes = excel.save();
    if (fileBytes != null) {
      await Printing.sharePdf(
        bytes: Uint8List.fromList(fileBytes),
        filename: nombreArchivo.endsWith('.xlsx') ? nombreArchivo : '$nombreArchivo.xlsx',
      );
    }
  }

  Future _generarPdfReporteVacias(
    String loteId,
    String pasilloAuditado,
    String auditorStr,
    List registros,
  ) async {
    final doc = pw.Document();
    final fechaEmision = DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now());

    final confirmadas = registros.where((r) => (r as Map)['resultado_auditoria'] == 'CONFIRMADA_VACIA').length;
    final ocupadasRojo = registros.where((r) => (r as Map)['resultado_auditoria'].toString().startsWith('OCUPADA')).length;
    final sinRevisar = registros.where((r) => (r as Map)['resultado_auditoria'] == 'SIN_REVISAR').length;

    // Resumen tipo tabla dinámica: resultado de la auditoría x tipo de ubicación
    String tipoUbic(String u) {
      final c = u.toUpperCase().trim();
      if (RegExp(r'^(MK|ME|BE)-\d{2}-\d{2}$').hasMatch(c) || c.startsWith('ZONA-')) return 'ARENA';
      if (RegExp(r'^[A-Z]-\d{2}-01$').hasMatch(c)) return 'PICKING';
      return 'RESERVA';
    }
    String grupoRes(String r) =>
        r == 'CONFIRMADA_VACIA' ? 'OK' : (r.startsWith('OCUPADA') ? 'DESCUADRE' : 'SIN_REVISAR');
    const tiposUbic = ['PICKING', 'RESERVA', 'ARENA'];
    const gruposRes = ['OK', 'DESCUADRE', 'SIN_REVISAR'];
    final cuenta = <String, int>{};
    for (final raw in registros) {
      final r = raw as Map;
      final k = '${grupoRes(r['resultado_auditoria'].toString())}|${tipoUbic(r['codigo_ubicacion'].toString())}';
      cuenta[k] = (cuenta[k] ?? 0) + 1;
    }
    int nRes(String g, String t) => cuenta['$g|$t'] ?? 0;
    int totRes(String g) => tiposUbic.fold(0, (a, t) => a + nRes(g, t));
    int totTipo(String t) => gruposRes.fold(0, (a, g) => a + nRes(g, t));
    final revisadas = totRes('OK') + totRes('DESCUADRE');
    String pctDe(int a, int b) => b == 0 ? '-' : '${(a * 100 / b).round()}%';
    List<String> filaRes(String nombre, String g, {bool conPct = true}) => [
          nombre,
          for (final t in tiposUbic) '${nRes(g, t)}',
          '${totRes(g)}',
          conPct ? pctDe(totRes(g), revisadas) : '-',
        ];
    final filasResumen = <List<String>>[
      filaRes('Ubi OK (vacía confirmada)', 'OK'),
      filaRes('Ubi con descuadre (ocupada sin registro)', 'DESCUADRE'),
      filaRes('Sin revisar', 'SIN_REVISAR', conPct: false),
      ['Ubi totales', for (final t in tiposUbic) '${totTipo(t)}', '${registros.length}', ''],
    ];
    final revReserva = nRes('OK', 'RESERVA') + nRes('DESCUADRE', 'RESERVA');
    final notaResumen = 'Revisadas: $revisadas de ${registros.length}. '
        'Descuadre en reserva: ${nRes('DESCUADRE', 'RESERVA')} de $revReserva revisadas (${pctDe(nRes('DESCUADRE', 'RESERVA'), revReserva)}). '
        'Picking con producto sin registro: ${nRes('DESCUADRE', 'PICKING')} (revisar bajadas a picking no escaneadas).';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (pw.Context context) {
          return [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'LUDIPEK WMS - AUDITORÍA DE UBICACIONES VACÍAS',
                  style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F172A')),
                ),
                pw.Text('Lote: $loteId | $fechaEmision', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F1F5F9'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Sector: $pasilloAuditado', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  pw.Text('Auditor: $auditorStr', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  pw.Text('Vacías OK: $confirmadas', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: PdfColor.fromHex('#047857'))),
                  pw.Text('Ocupadas s/reg: $ocupadasRojo', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: PdfColor.fromHex('#DC2626'))),
                  pw.Text('Sin revisar: $sinRevisar', style: const pw.TextStyle(fontSize: 10)),
                ],
              ),
            ),
            pw.SizedBox(height: 14),
            pw.Text('RESUMEN DE LA AUDITORÍA', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11, color: PdfColor.fromHex('#0F172A'))),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headers: ['Resultado', 'Picking (nivel 01)', 'Reserva', 'Arena / zonas', 'Total', '% s/ revisadas'],
              data: filasResumen,
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 9),
              headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#0F172A')),
              cellStyle: const pw.TextStyle(fontSize: 9.5),
              cellAlignments: {
                1: pw.Alignment.centerRight, 2: pw.Alignment.centerRight, 3: pw.Alignment.centerRight,
                4: pw.Alignment.centerRight, 5: pw.Alignment.centerRight,
              },
              columnWidths: {
                0: const pw.FlexColumnWidth(2.8), 1: const pw.FlexColumnWidth(1.2), 2: const pw.FlexColumnWidth(1),
                3: const pw.FlexColumnWidth(1.1), 4: const pw.FlexColumnWidth(0.8), 5: const pw.FlexColumnWidth(1.1),
              },
              cellDecoration: (index, data, rowNum) {
                if (rowNum == 2) return pw.BoxDecoration(color: PdfColor.fromHex('#FEE2E2'));
                if (rowNum == 1) return pw.BoxDecoration(color: PdfColor.fromHex('#DCFCE7'));
                if (rowNum == 4) return pw.BoxDecoration(color: PdfColor.fromHex('#E2E8F0'));
                return const pw.BoxDecoration();
              },
            ),
            pw.SizedBox(height: 4),
            pw.Text(notaResumen, style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
            pw.SizedBox(height: 14),
            pw.Text('DETALLE POR UBICACIÓN', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11, color: PdfColor.fromHex('#0F172A'))),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headers: ['Pasillo', 'Ubicación', 'Estado Sistema', 'Resultado Auditoría / Detalle', 'Auditor'],
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 9),
              headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#1E3A8A')),
              cellStyle: const pw.TextStyle(fontSize: 9),
              data: registros.map((rawR) {
                final r = rawR as Map;
                return [
                  r['pasillo'].toString(),
                  r['codigo_ubicacion'].toString(),
                  r['estado_sistema'].toString(),
                  r['resultado_auditoria'].toString(),
                  r['auditor'].toString(),
                ];
              }).toList(),
            ),
          ];
        },
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => doc.save(),
      name: 'Reporte_Vacias_$loteId.pdf',
    );
  }

  Future _exportarVaciasAExcel() async {
    if (_ubicacionesVacias.isEmpty && _vaciasOcupadasDetalle.isEmpty) {
      _notificar('No hay ubicaciones vacías para reportar.', color: Colors.orange);
      return;
    }

    final List listaAuditar = _pasilloFiltro == 'TODOS'
        ? _ubicacionesVacias
        : _ubicacionesVacias.where((u) => u.toString().startsWith('$_pasilloFiltro-')).toList();

    setState(() => _enviandoReporteVacias = true);

    final loteId = 'VAC-${DateFormat('yyyyMMdd-HHmmss').format(DateTime.now())}';
    final fechaReporte = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    final fechaIso = DateTime.now().toUtc().toIso8601String();
    final auditorStr = (usuarioActivo?['nombre_completo'] ?? usuarioActivo?['usuario'] ?? 'APP_RF').toString().toUpperCase();

    final List payloadSupabase = [];

    for (final rawUbi in listaAuditar) {
      final ubi = rawUbi.toString();
      final pasillo = ubi.contains('-') ? ubi.split('-').first : 'S/P';
      String resultado = 'SIN_REVISAR';
      if (_vaciasVerificadas.contains(ubi)) {
        resultado = 'CONFIRMADA_VACIA';
      }
      payloadSupabase.add({
        'bodega': bodegaActiva,
        'lote_auditoria': loteId,
        'pasillo': pasillo,
        'codigo_ubicacion': ubi,
        'estado_sistema': 'VACIA',
        'resultado_auditoria': resultado,
        'auditor': auditorStr,
        'fecha': fechaIso,
      });
    }

    for (final entry in _vaciasOcupadasDetalle.entries) {
      final ubi = entry.key.toString();
      if (_pasilloFiltro != 'TODOS' && !ubi.startsWith('$_pasilloFiltro-')) continue;
      final pasillo = ubi.contains('-') ? ubi.split('-').first : 'S/P';
      payloadSupabase.add({
        'bodega': bodegaActiva,
        'lote_auditoria': loteId,
        'pasillo': pasillo,
        'codigo_ubicacion': ubi,
        'estado_sistema': 'VACIA',
        'resultado_auditoria': 'OCUPADA_SIN_REGISTRO (${entry.value})',
        'auditor': auditorStr,
        'fecha': fechaIso,
      });
    }

    try {
      try {
        await supabase.from('auditoria_ubicaciones_vacias').insert(payloadSupabase);
      } catch (_) {
        final fallbackSinBod = payloadSupabase.map((e) {
          final m = Map.from(e as Map);
          m.remove('bodega');
          return m;
        }).toList();
        await supabase.from('auditoria_ubicaciones_vacias').insert(fallbackSinBod);
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _enviandoReporteVacias = false);
    }
    // Lo reportado ya quedó en Supabase: se saca del trabajo en curso
    if (mounted) {
      setState(() {
        final reportadas = listaAuditar.map((e) => e.toString()).toSet();
        _vaciasVerificadas.removeWhere((u) => reportadas.contains(u.toString()));
        _vaciasConHallazgoRojo.removeWhere((u) => _pasilloFiltro == 'TODOS' || u.toString().startsWith('$_pasilloFiltro-'));
      });
    }
    _refrescarTareasConteo();

    final cantVerde = payloadSupabase.where((r) => (r as Map)['resultado_auditoria'] == 'CONFIRMADA_VACIA').length;
    final cantRojo = payloadSupabase.where((r) => (r as Map)['resultado_auditoria'].toString().startsWith('OCUPADA')).length;
    final cantPend = payloadSupabase.where((r) => (r as Map)['resultado_auditoria'] == 'SIN_REVISAR').length;

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.assignment_turned_in_rounded, color: Color(0xFF047857)),
            SizedBox(width: 8),
            Expanded(child: Text('Exportar Reporte de Vacías', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Lote: $loteId', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A))),
            const Divider(height: 16),
            Text('• Confirmadas Vacías (Verde): $cantVerde', style: const TextStyle(color: Color(0xFF047857), fontWeight: FontWeight.bold)),
            Text('• Ocupadas Pendientes de Inventario: $cantRojo', style: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold)),
            Text('• Sin revisar: $cantPend', style: const TextStyle(color: Color(0xFF64748B))),
          ],
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF047857)),
            onPressed: () async {
              Navigator.pop(ctx);
              await _generarYDescargarExcelNativo(
                nombreHoja: 'Ubicaciones Vacias',
                nombreArchivo: 'Reporte_Vacias_$loteId.xlsx',
                cabeceras: ['LOTE', 'PASILLO', 'UBICACION', 'ESTADO_SISTEMA', 'RESULTADO_AUDITORIA', 'AUDITOR', 'FECHA'],
                filas: payloadSupabase.map((rawR) {
                  final r = rawR as Map;
                  return [
                    loteId,
                    r['pasillo'].toString(),
                    r['codigo_ubicacion'].toString(),
                    r['estado_sistema'].toString(),
                    r['resultado_auditoria'].toString(),
                    r['auditor'].toString(),
                    fechaReporte,
                  ];
                }).toList(),
              );
            },
            icon: const Icon(Icons.table_view_rounded, size: 18),
            label: const Text('EXCEL (.XLSX)'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.pop(ctx);
              await _generarPdfReporteVacias(loteId, _pasilloFiltro, auditorStr, payloadSupabase);
            },
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
            label: const Text('CERRAR CON PDF'),
          ),
        ],
      ),
    );
  }

  Widget _construirVistaVacias() {
    final Set pasillosUnicos = {'TODOS'};
    for (var rawU in _ubicacionesVacias) {
      final u = rawU.toString();
      if (u.contains('-')) {
        pasillosUnicos.add(u.split('-').first);
      }
    }
    final List listaPasillos = pasillosUnicos.toList()..sort();
    if (!listaPasillos.contains(_pasilloFiltro)) {
      _pasilloFiltro = 'TODOS';
    }

    final List vaciasFiltradas = _pasilloFiltro == 'TODOS'
        ? _ubicacionesVacias
        : _ubicacionesVacias.where((u) => u.toString().startsWith('$_pasilloFiltro-')).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          borderColor: const Color(0xFF94A3B8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('AUDITORÍA DE ESPACIOS VACÍOS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF334155))),
                      if (_vaciasPickingSinStock > 0)
                        Text('No incluye $_vaciasPickingSinStock ubicaciones de picking sin stock',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    ]),
                  ),
                  IconButton(
                    tooltip: 'Exportar Excel / PDF',
                    icon: const Icon(Icons.table_view_outlined, size: 22, color: Color(0xFF047857)),
                    onPressed: (_ubicacionesVacias.isEmpty && _vaciasOcupadasDetalle.isEmpty) || _enviandoReporteVacias
                        ? null
                        : _exportarVaciasAExcel,
                  ),
                  IconButton(
                    tooltip: 'Actualizar',
                    icon: const Icon(Icons.sync, size: 20, color: Color(0xFF334155)),
                    onPressed: _cargarUbicacionesVacias,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                '• 1 TOQUE: Confirmar vacía (Queda en VERDE).\n'
                '• DOBLE TOQUE: Si está ocupada físicamente, pide el MOTIVO (obligatorio) y lo que hay, y la oculta hasta que sea ingresada al inventario.',
                style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField(
                value: _pasilloFiltro,
                decoration: const InputDecoration(labelText: 'Llamar Pasillo / Rack', prefixIcon: Icon(Icons.shelves)),
                items: listaPasillos
                    .map((p) => DropdownMenuItem(
                          value: p.toString(),
                          child: Text(p == 'TODOS' ? 'MOSTRAR TODOS LOS RACKS' : 'PASILLO $p'),
                        ))
                    .toList(),
                onChanged: (val) => setState(() => _pasilloFiltro = (val ?? 'TODOS').toString()),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (_cargandoVacias)
          const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (!_cargandoVacias) ...[
          _TarjetaMovil(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                  decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(6)),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('VACÍAS: ${vaciasFiltradas.length}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F172A), fontSize: 11)),
                      Text('VERIFICADAS: ${_vaciasVerificadas.length}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF065F46), fontSize: 11)),
                      Text('OCUPADAS S/INV: ${_vaciasOcupadasDetalle.length}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFDC2626), fontSize: 11)),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                if (vaciasFiltradas.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16.0),
                    child: Text('No hay ubicaciones vacías disponibles en este rack.', style: TextStyle(color: Colors.grey)),
                  )
                else ...[
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 2.1,
                    ),
                    itemCount: vaciasFiltradas.length,
                    itemBuilder: (context, index) {
                      final ubi = vaciasFiltradas[index].toString();
                      final esVerde = _vaciasVerificadas.contains(ubi);

                      Color bgColor = esVerde ? const Color(0xFFD1FAE5) : Colors.white;
                      Color borderColor = esVerde ? const Color(0xFF10B981) : const Color(0xFFCBD5E1);
                      Color textColor = esVerde ? const Color(0xFF065F46) : const Color(0xFF0F172A);

                      return InkWell(
                        onTap: () {
                          setState(() {
                            if (esVerde) {
                              _vaciasVerificadas.remove(ubi);
                            } else {
                              _vaciasVerificadas.add(ubi);
                            }
                          });
                        },
                        onDoubleTap: () => _marcarHallazgoRojoSinDuplicar(ubi),
                        borderRadius: BorderRadius.circular(6),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: bgColor,
                            border: Border.all(color: borderColor, width: esVerde ? 2.2 : 1.0),
                            borderRadius: BorderRadius.circular(6),
                            boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 2, offset: Offset(0, 1))],
                          ),
                          child: Text(ubi, style: TextStyle(fontWeight: FontWeight.bold, color: textColor, fontSize: 12)),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
                      onPressed: _enviandoReporteVacias ? null : _exportarVaciasAExcel,
                      icon: const Icon(Icons.assignment_turned_in_rounded),
                      label: const Text('GENERAR REPORTE (EXCEL / PDF)', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_vaciasOcupadasDetalle.isNotEmpty) ...[
            const SizedBox(height: 10),
            _TarjetaMovil(
              borderColor: const Color(0xFFFCA5A5),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                leading: const Icon(Icons.inventory_2_outlined, color: Color(0xFFDC2626)),
                title: Text(
                  'OCUPADAS PENDIENTES DE INVENTARIO (${_vaciasOcupadasDetalle.length})',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF991B1B)),
                ),
                subtitle: const Text(
                  'Ocultas del listado de vacías. Desaparecen solas al ingresarlas al inventario.',
                  style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                ),
                children: _vaciasOcupadasDetalle.entries.map((e) {
                  final ubiO = e.key.toString();
                  final detO = e.value.toString();
                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: Text(ubiO, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF991B1B))),
                    subtitle: Text('Detalle: $detO', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                    trailing: IconButton(
                      tooltip: 'Restaurar a Vacías si ya quedó libre',
                      icon: const Icon(Icons.restore_rounded, color: Color(0xFF047857), size: 20),
                      onPressed: () => _liberarUbicacionOcupadaManual(ubiO),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ],
    );
  }
}
