// PDF: etiquetas de recepción, packing, actas y contenido de pallet.
// Parte de main.dart (se movió tal cual desde main.dart).
part of '../main.dart';

// =====================================================================
// 3. GENERADOR DE ETIQUETA TÉRMICA PDF 15x10 CM
// =====================================================================
Future generarPdfRecepcion15x10(String lpn, List lineasPallet) async {
  final doc = pw.Document();
  const format15x10 =
      PdfPageFormat(150 * PdfPageFormat.mm, 100 * PdfPageFormat.mm);

  int totalCajasPdf = 0;
  int totalUnidPdf = 0;
  for (final elem in lineasPallet) {
    final m = elem as Map;
    totalCajasPdf += (m['cajas'] as num?)?.toInt() ?? 0;
    totalUnidPdf += (m['unidades_totales'] as num?)?.toInt() ?? 0;
  }

  doc.addPage(
    pw.Page(
      pageFormat: format15x10,
      margin: pw.EdgeInsets.zero,
      build: (pw.Context context) {
        final esMonolote = lineasPallet.length == 1;
        final Map item = lineasPallet.first as Map;

        return pw.Container(
          decoration: pw.BoxDecoration(border: pw.Border.all(width: 1)),
          child: pw.Column(
            children: [
              pw.Container(
                width: double.infinity,
                height: 12 * PdfPageFormat.mm,
                color: PdfColor.fromHex('#0F172A'),
                alignment: pw.Alignment.center,
                child: pw.Text(
                  'LUDIPEK WMS - RECEPCION CERTIFICADA',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              ),
              pw.Expanded(
                child: pw.Row(
                  children: [
                    pw.Expanded(
                      flex: 68,
                      child: pw.Padding(
                        padding: const pw.EdgeInsets.all(8),
                        child: esMonolote
                            ? pw.Column(
                                mainAxisAlignment:
                                    pw.MainAxisAlignment.spaceEvenly,
                                children: [
                                  pw.Text(
                                    '${item['sku']}',
                                    style: pw.TextStyle(
                                        fontSize: 24,
                                        fontWeight: pw.FontWeight.bold),
                                  ),
                                  pw.Text(
                                    '${item['descripcion_pdf'] ?? 'INGRESO DIRECTO'}',
                                    style: const pw.TextStyle(fontSize: 8),
                                    maxLines: 1,
                                  ),
                                  pw.Text(
                                    '${item['unidades_totales']} UNIDADES TOTALES',
                                    style: pw.TextStyle(
                                        fontSize: 15,
                                        fontWeight: pw.FontWeight.bold),
                                  ),
                                  pw.Text(
                                    '(${item['cajas']} Cajas x ${item['multiplo_aplicado']})',
                                    style: const pw.TextStyle(fontSize: 10),
                                  ),
                                  pw.Text(
                                    'LOTE: ${item['lote']?.toString().split('|').first ?? 'S/L'}',
                                    style: pw.TextStyle(
                                        fontSize: 15,
                                        fontWeight: pw.FontWeight.bold),
                                  ),
                                  pw.Text(
                                    'VENC: ${item['fecha_vencimiento_cl'] ?? 'S/F'}',
                                    style: pw.TextStyle(
                                        fontSize: 15,
                                        fontWeight: pw.FontWeight.bold),
                                  ),
                                ],
                              )
                            : pw.Column(
                                crossAxisAlignment:
                                    pw.CrossAxisAlignment.start,
                                mainAxisAlignment:
                                    pw.MainAxisAlignment.spaceBetween,
                                children: [
                                  pw.Column(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.start,
                                    children: [
                                      pw.Text(
                                        'SKU: ${item['sku']} (MULTILOTE)',
                                        style: pw.TextStyle(
                                            fontSize: 15,
                                            fontWeight: pw.FontWeight.bold),
                                      ),
                                      pw.Text(
                                        '${item['descripcion_pdf'] ?? 'INGRESO DIRECTO'}',
                                        style: const pw.TextStyle(fontSize: 8),
                                        maxLines: 1,
                                      ),
                                      pw.SizedBox(height: 4),
                                      ...lineasPallet.take(6).map(
                                            (rawL) {
                                              final l = rawL as Map;
                                              final loteTxt = (l['lote'] ?? 'S/L')
                                                  .toString()
                                                  .split('|')
                                                  .first;
                                              final vencTxt =
                                                  l['fecha_vencimiento_cl'] ?? 'S/F';
                                              return pw.Container(
                                                width: double.infinity,
                                                margin: const pw.EdgeInsets.only(
                                                    bottom: 3),
                                                padding:
                                                    const pw.EdgeInsets.symmetric(
                                                        vertical: 2,
                                                        horizontal: 4),
                                                decoration: pw.BoxDecoration(
                                                    border: pw.Border.all(
                                                        width: 0.6)),
                                                child: pw.Text(
                                                  'LOTE: $loteTxt | VENC: $vencTxt | ${l['cajas']} Cj (${l['unidades_totales']} UN)',
                                                  style: pw.TextStyle(
                                                      fontSize: 8,
                                                      fontWeight:
                                                          pw.FontWeight.bold),
                                                ),
                                              );
                                            },
                                          ),
                                    ],
                                  ),
                                  pw.Container(
                                    width: double.infinity,
                                    padding: const pw.EdgeInsets.all(4),
                                    color: PdfColor.fromHex('#E2E8F0'),
                                    child: pw.Text(
                                      'TOTAL PALLET: $totalCajasPdf Cajas | $totalUnidPdf UN',
                                      style: pw.TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: pw.FontWeight.bold),
                                      textAlign: pw.TextAlign.center,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                    pw.Container(width: 1, color: PdfColors.grey400),
                    pw.Expanded(
                      flex: 32,
                      child: pw.Column(
                        mainAxisAlignment: pw.MainAxisAlignment.center,
                        children: [
                          pw.BarcodeWidget(
                            barcode: pw.Barcode.qrCode(),
                            data: lpn,
                            width: 38 * PdfPageFormat.mm,
                            height: 38 * PdfPageFormat.mm,
                          ),
                          pw.SizedBox(height: 6),
                          pw.Text(
                            lpn,
                            style: pw.TextStyle(
                                fontSize: 10, fontWeight: pw.FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );

  await Printing.layoutPdf(
    onLayout: (PdfPageFormat format) async => doc.save(),
    name: 'Recepcion_$lpn.pdf',
  );
}
// =====================================================================
// GENERADOR DE ETIQUETA 15x10 CM DE PACKING / BULTOS (1 DE N, 2 DE N...)
// =====================================================================
Future generarPdfEtiquetaPackingBultos15x10({
  required String lpn,
  required String numeroOv,
  required String cliente,
  required String comuna,
  required String tipoEmpaque,
  required int totalBultos,
}) async {
  final doc = pw.Document();
  const format15x10 = PdfPageFormat(150 * PdfPageFormat.mm, 100 * PdfPageFormat.mm);
  final int cantBultos = totalBultos < 1 ? 1 : (totalBultos > 200 ? 200 : totalBultos);
  final String fechaHora = DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now());
  final String ovTexto = (numeroOv.toUpperCase().startsWith('OV') || numeroOv.toUpperCase().startsWith('OT'))
      ? numeroOv.toUpperCase()
      : 'OV ${numeroOv.toUpperCase()}';
  final String lpnBase = lpn.trim().toUpperCase();

  for (int b = 1; b <= cantBultos; b++) {
    final int bActual = b;
    final String lpnBultoActual = cantBultos > 1 ? '$lpnBase-B$bActual' : lpnBase;

    doc.addPage(
      pw.Page(
        pageFormat: format15x10,
        margin: const pw.EdgeInsets.all(4 * PdfPageFormat.mm),
        build: (pw.Context context) {
          return pw.Container(
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.8)),
            padding: const pw.EdgeInsets.all(6),
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                // 1. CABECERA: LPN POR BULTO + FECHA | QR
                pw.Container(
                  padding: const pw.EdgeInsets.only(bottom: 4),
                  decoration: const pw.BoxDecoration(
                    border: pw.Border(bottom: pw.BorderSide(width: 1.2)),
                  ),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              lpnBultoActual,
                              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
                            ),
                            pw.SizedBox(height: 2),
                            pw.Text(
                              'EMPAQUE: $fechaHora',
                              style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                      pw.BarcodeWidget(
                        barcode: pw.Barcode.qrCode(),
                        data: '$lpnBultoActual|$ovTexto|$tipoEmpaque:$bActual/$cantBultos',
                        width: 20 * PdfPageFormat.mm,
                        height: 20 * PdfPageFormat.mm,
                      ),
                    ],
                  ),
                ),

                // 2. OV / OT GIGANTE
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(vertical: 4),
                  decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.2)),
                  alignment: pw.Alignment.center,
                  child: pw.Text(
                    ovTexto,
                    style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold),
                  ),
                ),

                // 3. CLIENTE
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.0)),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('CLIENTE / DESTINO:', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                      pw.Text(
                        cliente.toUpperCase(),
                        style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
                        maxLines: 1,
                      ),
                    ],
                  ),
                ),

                // 4. COMUNA DE DESPACHO
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.0)),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('COMUNA DE DESPACHO:', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                      pw.Text(
                        comuna.toUpperCase(),
                        style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold),
                        maxLines: 1,
                      ),
                    ],
                  ),
                ),

                // 5. BULTO / PALLET (1 DE 2, 2 DE 2...)
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(vertical: 6),
                  color: PdfColor.fromHex('#0F172A'),
                  alignment: pw.Alignment.center,
                  child: pw.Text(
                    '${tipoEmpaque.toUpperCase()}: $bActual DE $cantBultos',
                    style: pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 20,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  await Printing.layoutPdf(
    onLayout: (PdfPageFormat format) async => doc.save(),
    name: 'Packing_${ovTexto.replaceAll(" ", "_")}_$lpnBase.pdf',
  );
}


// =====================================================================
// GENERADOR DE PACKING LIST FARMACIA (A4 LANDSCAPE + LOGO + LOTES)
// =====================================================================
Future<void> generarPdfPackingListFA(Map<String, dynamic> ovCabecera, List< Map<String, dynamic> > lineas) async {
    final pdf = pw.Document();
    
    // Intentar cargar logo (puede fallar si no existe en assets en web, se maneja el fallback)
    pw.ImageProvider? logoImage;
    try {
      final ByteData data = await rootBundle.load('assets/logo.png');
      final Uint8List bytes = data.buffer.asUint8List();
      logoImage = pw.MemoryImage(bytes);
    } catch (_) {}

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(30),
        build: (pw.Context context) {
          return [
            // ENCABEZADO CON LOGO Y TÍTULO
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                if (logoImage != null)
                  pw.Image(logoImage, width: 120)
                else
                  pw.Text('LUDIPEK WMS', style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#1E3A8A'))),
                
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('PACKING LIST - FARMACIA (FA)', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
                    pw.Text('Fecha de Emisión: ${DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now())}', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
                  ]
                )
              ]
            ),
            pw.SizedBox(height: 20),

            // INFO DE LA ORDEN
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F1F5F9'), 
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
                border: pw.Border.all(color: PdfColor.fromHex('#CBD5E1'))
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('ORDEN DE VENTA: ${ovCabecera['numero_ov'] ?? 'S/N'}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14)),
                  pw.Text('CLIENTE: ${ovCabecera['cliente_nombre'] ?? 'SIN CLIENTE'}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14)),
                ],
              ),
            ),
            pw.SizedBox(height: 20),

            // TABLA DE DETALLES (AHORA CON EAN Y LOTES)
            pw.TableHelper.fromTextArray(
              headers: ['SKU', 'EAN / GTIN Base', 'Descripción', 'Sol.', 'Pick.', 'Lotes Trazabilidad'],
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 10),
              headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#1E3A8A')),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellAlignment: pw.Alignment.centerLeft,
              columnWidths: {
                0: const pw.FlexColumnWidth(2), // SKU
                1: const pw.FlexColumnWidth(2), // EAN
                2: const pw.FlexColumnWidth(5), // Descripcion
                3: const pw.FlexColumnWidth(1), // Solicitado
                4: const pw.FlexColumnWidth(1), // Pickeado
                5: const pw.FlexColumnWidth(3), // Lotes
              },
              data: lineas.map((linea) {
                // Formatear los lotes
                final lotesMap = linea['lotes_pickeados'] as Map<String, int>? ?? {};
                String lotesStr = 'S/L';
                if (lotesMap.isNotEmpty) {
                  lotesStr = lotesMap.entries.map((e) => '${e.key} (${e.value} UN)').join('\n');
                }
                
                // Extraer el EAN principal para mostrarlo
                String eanBase = '';
                if (linea['barcodes'] != null && (linea['barcodes'] as List).isNotEmpty) {
                    eanBase = (linea['barcodes'] as List).first['codigo_barras'] ?? '';
                }

                return [
                  linea['sku'].toString(),
                  eanBase,
                  linea['descripcion'].toString(),
                  linea['solicitado'].toString(),
                  linea['pickeado'].toString(),
                  lotesStr,
                ];
              }).toList(),
            ),
            
            pw.SizedBox(height: 30),
            
            // FIRMAS Y CIERRE
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
              children: [
                pw.Column(
                  children: [
                    pw.Container(width: 150, height: 1, color: PdfColors.black),
                    pw.SizedBox(height: 4),
                    pw.Text('PREPARADO POR', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  ]
                ),
                pw.Column(
                  children: [
                    pw.Container(width: 150, height: 1, color: PdfColors.black),
                    pw.SizedBox(height: 4),
                    pw.Text('REVISADO QA', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  ]
                )
              ]
            )
          ];
        },
        footer: (pw.Context context) {
           return pw.Container(
             alignment: pw.Alignment.centerRight,
             margin: const pw.EdgeInsets.only(top: 10),
             child: pw.Text(
               'Página ${context.pageNumber} de ${context.pagesCount} | Ludipek WMS', 
               style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey500)
             ),
           );
        }
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
      name: 'Packing_List_FA_${ovCabecera['numero_ov'] ?? 'SN'}.pdf',
    );
  }
  
// =====================================================================
// PDF DE CONTENIDO POR PALLET / LPN (A4)
// =====================================================================
/// Acta de recepción de un traslado Santiago -> Concepción: enviado vs recibido por pallet y SKU,
/// con lotes, diferencias, motivos y pallets que no llegaron. Se genera al cerrar la OT.
Future<void> generarPdfActaRecepcionTraslado(Map<String, dynamic> det, {String usuario = ''}) async {
  int n(dynamic v) => v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? 0);
  String t(dynamic v) => (v ?? '').toString();
  final pdf = pw.Document();
  pw.ImageProvider? logo;
  try {
    final ByteData data = await rootBundle.load('assets/logo.png');
    logo = pw.MemoryImage(data.buffer.asUint8List());
  } catch (_) {}
  final pallets = ((det['pallets'] as List?) ?? const []).map((p) => Map<String, dynamic>.from(p as Map)).toList();
  final estado = t(det['estado']);
  const nombresEstado = {
    'RECIBIDO_CCP': 'RECIBIDA CONFORME',
    'RECIBIDO_CCP_CON_DIFERENCIAS': 'RECIBIDA CON DIFERENCIAS',
    'RECEPCION_CCP_EN_PROCESO': 'EN RECEPCION',
    'EN_TRANSITO_CCP': 'EN TRANSITO',
  };
  int envUn = 0, recUn = 0, envCj = 0, palletsDif = 0, palletsNoLlego = 0, lineasDif = 0;
  final filas = <List<String>>[];
  final filaConDif = <int>{};
  for (final p in pallets) {
    final est = t(p['estado']);
    if (est == 'NO_LLEGO') palletsNoLlego++;
    if (est == 'RECIBIDO_CON_DIFERENCIAS') palletsDif++;
    for (final raw in ((p['lineas'] as List?) ?? const [])) {
      final l = Map<String, dynamic>.from(raw as Map);
      final env = n(l['unidades']);
      final rec = est == 'NO_LLEGO' ? 0 : n(l['unidades_recibidas']);
      envUn += env;
      recUn += rec;
      envCj += n(l['cajas']);
      final res = est == 'NO_LLEGO' ? 'NO LLEGO' : t(l['resultado']).replaceAll('_', ' ');
      final partes = (l['partes'] as List?) ?? const [];
      final loteRec = partes.isNotEmpty
          ? partes.map((x) => '${(x as Map)['lote']} / ${x['vencimiento'] ?? 'S/F'} (${x['unidades']})').join(' + ')
          : (l['lote_recibido'] == null ? '-' : '${l['lote_recibido']} / ${l['vencimiento_recibido'] ?? 'S/F'}');
      final dif = rec - env;
      if (res != 'CONFORME') {
        lineasDif++;
        filaConDif.add(filas.length);
      }
      filas.add([
        t(p['lpn']) + (t(p['lpn_destino']).isNotEmpty && p['lpn_destino'] != p['lpn'] ? '\n-> ${p['lpn_destino']}' : ''),
        t(l['sku']),
        t(l['descripcion']).length > 34 ? t(l['descripcion']).substring(0, 34) : t(l['descripcion']),
        '${t(l['lote'])} / ${t(l['vencimiento']).isEmpty ? 'S/F' : t(l['vencimiento'])}',
        '$env',
        loteRec,
        '$rec',
        dif == 0 ? '0' : (dif > 0 ? '+$dif' : '$dif'),
        res,
      ]);
    }
  }
  final motivos = pallets
      .where((p) => t(p['observacion']).isNotEmpty)
      .map((p) => '${p['lpn']}: ${p['observacion']} (${t(p['usuario'])})')
      .toList();
  final fechas = pallets.map((p) => DateTime.tryParse(t(p['fecha']))).whereType<DateTime>().toList()..sort();
  final fechaRec = fechas.isEmpty ? '-' : DateFormat('dd-MM-yyyy HH:mm').format(fechas.last.toLocal());
  final receptores = pallets.map((p) => t(p['usuario'])).where((u) => u.isNotEmpty).toSet().join(', ');
  final conDif = estado.contains('DIFERENCIAS') || lineasDif > 0 || palletsNoLlego > 0;
  final colorEstado = conDif ? PdfColor.fromHex('#B45309') : PdfColor.fromHex('#047857');

  pw.Widget dato(String titulo, String valor, {PdfColor? color}) => pw.Expanded(
        child: pw.Container(
          padding: const pw.EdgeInsets.all(8),
          margin: const pw.EdgeInsets.only(right: 6),
          decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F1F5F9'), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4))),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(titulo, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
            pw.Text(valor, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: color ?? PdfColors.black)),
          ]),
        ),
      );

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.landscape,
    margin: const pw.EdgeInsets.all(26),
    footer: (ctx) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text('Ludipek WMS · Acta de recepción ${t(det['numero_ot'])} · página ${ctx.pageNumber} de ${ctx.pagesCount}',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
    ),
    build: (ctx) => [
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        logo != null
            ? pw.Image(logo, width: 110)
            : pw.Text('LUDIPEK WMS', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#1E3A8A'))),
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text('ACTA DE RECEPCIÓN DE TRASLADO', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          pw.Text('Bodega Santiago -> Bodega Concepción', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
          pw.Text('Emitida: ${DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now())}${usuario.isNotEmpty ? ' por $usuario' : ''}',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        ]),
      ]),
      pw.SizedBox(height: 12),
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: colorEstado, width: 1.5), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6))),
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text(t(det['numero_ot']), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
          pw.Text(nombresEstado[estado] ?? estado, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: colorEstado)),
          pw.Text('Recibido: $fechaRec${receptores.isNotEmpty ? ' · $receptores' : ''}', style: const pw.TextStyle(fontSize: 10)),
        ]),
      ),
      pw.SizedBox(height: 10),
      pw.Row(children: [
        dato('Pallets', '${pallets.length}'),
        dato('Con diferencias', '$palletsDif', color: palletsDif > 0 ? PdfColor.fromHex('#B45309') : null),
        dato('No llegaron', '$palletsNoLlego', color: palletsNoLlego > 0 ? PdfColor.fromHex('#B91C1C') : null),
        dato('Cajas enviadas', '$envCj'),
        dato('Unidades enviadas', '$envUn'),
        dato('Unidades recibidas', '$recUn', color: recUn != envUn ? PdfColor.fromHex('#B45309') : PdfColor.fromHex('#047857')),
        dato('Diferencia (UN)', recUn - envUn > 0 ? '+${recUn - envUn}' : '${recUn - envUn}',
            color: recUn != envUn ? PdfColor.fromHex('#B91C1C') : PdfColor.fromHex('#047857')),
      ]),
      pw.SizedBox(height: 12),
      pw.TableHelper.fromTextArray(
        headers: ['Pallet', 'SKU', 'Descripción', 'Lote / venc. enviado', 'Enviado', 'Lote / venc. recibido', 'Recibido', 'Dif.', 'Resultado'],
        data: filas,
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 8),
        headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#1E3A8A')),
        cellStyle: const pw.TextStyle(fontSize: 7.5),
        cellAlignments: {4: pw.Alignment.centerRight, 6: pw.Alignment.centerRight, 7: pw.Alignment.centerRight},
        columnWidths: {
          0: const pw.FlexColumnWidth(1.3), 1: const pw.FlexColumnWidth(0.9), 2: const pw.FlexColumnWidth(2.2),
          3: const pw.FlexColumnWidth(1.6), 4: const pw.FlexColumnWidth(0.7), 5: const pw.FlexColumnWidth(2.2),
          6: const pw.FlexColumnWidth(0.7), 7: const pw.FlexColumnWidth(0.6), 8: const pw.FlexColumnWidth(1.2),
        },
        cellDecoration: (index, data, rowNum) => filaConDif.contains(rowNum - 1)
            ? pw.BoxDecoration(color: PdfColor.fromHex('#FEF3C7'))
            : const pw.BoxDecoration(),
      ),
      if (motivos.isNotEmpty) ...[
        pw.SizedBox(height: 12),
        pw.Text('Motivos informados', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
        ...motivos.map((m) => pw.Text('- $m', style: const pw.TextStyle(fontSize: 9))),
      ],
      pw.SizedBox(height: 30),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceAround, children: [
        for (final f in ['Recibe (Concepción)', 'Revisa (Supervisor)', 'Despacha (Santiago)'])
          pw.Column(children: [
            pw.Container(width: 180, height: 1, color: PdfColors.grey600),
            pw.SizedBox(height: 4),
            pw.Text(f, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          ]),
      ]),
    ],
  ));
  await Printing.layoutPdf(
    onLayout: (PdfPageFormat format) async => pdf.save(),
    name: 'Acta_Recepcion_${t(det['numero_ot'])}.pdf',
  );
}

Future<void> generarPdfContenidoPalletLpn({
  required String lpn,
  required String numeroOv,
  required String cliente,
  required String comuna,
  required List<Map<String, dynamic>> lineas,
}) async {
  final pdf = pw.Document();
  final fecha = DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now());
  final totalSku = lineas.length;
  final totalUnidades = lineas.fold<int>(
    0,
    (suma, item) => suma + ((item['unidades_totales'] as num?)?.toInt() ?? 0),
  );
  final totalCajas = lineas.fold<int>(
    0,
    (suma, item) => suma + ((item['cajas'] as num?)?.toInt() ?? 0),
  );

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      header: (_) => pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 8),
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(width: 1)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('LUDIPEK WMS - CONTENIDO DE PALLET',
                style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
            pw.Text(fecha, style: const pw.TextStyle(fontSize: 9)),
          ],
        ),
      ),
      build: (_) => [
        pw.Container(
          padding: const pw.EdgeInsets.all(12),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromHex('#F1F5F9'),
            border: pw.Border.all(color: PdfColor.fromHex('#CBD5E1')),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.BarcodeWidget(
                barcode: pw.Barcode.qrCode(),
                data: lpn,
                width: 72,
                height: 72,
              ),
              pw.SizedBox(width: 14),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(lpn, style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
                    pw.Text('OV / OT: $numeroOv', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                    pw.Text('Cliente / Destino: $cliente', style: const pw.TextStyle(fontSize: 10)),
                    pw.Text('Comuna: $comuna', style: const pw.TextStyle(fontSize: 10)),
                    pw.Text('$totalSku SKU | $totalCajas cajas | $totalUnidades unidades',
                        style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                  ],
                ),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 14),
        pw.TableHelper.fromTextArray(
          headers: ['SKU', 'Descripción', 'Lote', 'Vencimiento', 'Cajas', 'Displays', 'Unidades'],
          headerStyle: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 9),
          headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#0F766E')),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          columnWidths: {
            0: const pw.FlexColumnWidth(1.5),
            1: const pw.FlexColumnWidth(3.5),
            2: const pw.FlexColumnWidth(1.7),
            3: const pw.FlexColumnWidth(1.5),
            4: const pw.FlexColumnWidth(0.8),
            5: const pw.FlexColumnWidth(0.9),
            6: const pw.FlexColumnWidth(1.0),
          },
          data: lineas.map((item) => [
            (item['sku'] ?? '').toString(),
            (item['descripcion'] ?? '').toString(),
            (item['lote'] ?? 'S/L').toString(),
            (item['fecha_vencimiento_cl'] ?? 'S/F').toString(),
            (item['cajas'] ?? 0).toString(),
            (item['displays'] ?? 0).toString(),
            (item['unidades_totales'] ?? 0).toString(),
          ]).toList(),
        ),
      ],
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Página ${context.pageNumber} de ${context.pagesCount} | $lpn',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      ),
    ),
  );

  await Printing.layoutPdf(
    onLayout: (_) async => pdf.save(),
    name: 'Contenido_${lpn.replaceAll(' ', '_')}.pdf',
  );
}
