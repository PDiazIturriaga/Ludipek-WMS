// ignore_for_file: invalid_use_of_protected_member
// Módulo 7: conteo cíclico dirigido por SKU.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfConteoCiclico on _TerminalRfScreenState {
  void _onChangedBusquedaSkuDirigido(String valor) {
    _debounceSku?.cancel();
    _debounceSku = Timer(const Duration(milliseconds: 200), () async {
      final q = valor.trim().toUpperCase();
      if (q.length < 2) {
        if (mounted) setState(() => _sugerenciasSkuDirigido = []);
        return;
      }
      try {
        final resMaestra = await supabase
            .from('maestra_sku')
            .select('sku, codigo_barras, descripcion, multiplo')
            .or('sku.ilike.%$q%,codigo_barras.ilike.%$q%,descripcion.ilike.%$q%')
            .limit(8);
        if (mounted) {
          setState(() => _sugerenciasSkuDirigido = List<dynamic>.from(resMaestra));
        }
      } catch (_) {}
    });
  }

  Future<void> _cargarUbicacionesSkuDirigido({String? skuForzado}) async {
    var skuBuscar = (skuForzado ?? _txtSkuCiclicoDirigido.text).trim().toUpperCase();
    if (skuBuscar.isEmpty) {
      _notificar('Ingrese o escanee un SKU para auditar sus ubicaciones.', color: Colors.orange);
      return;
    }

    setState(() {
      _buscandoSkuDirigido = true;
      _sugerenciasSkuDirigido = [];
      // NO limpiamos _estadoAuditoriaPorId ni _itemsAuditadosSkuMemoria para que nunca se pierda el avance
    });

    try {
      final infoSku = await _resolverSkuDesdeCodigoOGtin(skuBuscar);
      if (infoSku['encontrado'] == true && infoSku['sku'] != null) {
        skuBuscar = infoSku['sku'].toString().toUpperCase();
        _txtSkuCiclicoDirigido.text = skuBuscar;
      }

      // Transversal: ubicaciones + andén de recepción (script 65). Lo que espera carga de camión no se cuenta.
      List< Map<String, dynamic> > nuevasFilas;
      try {
        final dynamic resT = await supabase.rpc('wms_ciclico_sku_ubicaciones', params: {
          'p_bodega': bodegaActiva,
          'p_sku': skuBuscar,
        });
        nuevasFilas = List<dynamic>.from((resT as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } on PostgrestException catch (e) {
        if (!(e.code == 'PGRST202' || e.message.contains('wms_ciclico_sku_ubicaciones'))) rethrow;
        // Sin el script 65: solo ubicaciones, como antes
        final res = await supabase
            .from('bodega_inventario_ubicacion')
            .select()
            .eq('sku', skuBuscar)
            .order('codigo_ubicacion', ascending: true);
        nuevasFilas = List< Map<String, dynamic> >.from(res)
            .where((fila) => _perteneceABodegaActiva(fila))
            .toList();
      }

      for (final fila in nuevasFilas) {
        final int idReg = (fila['id'] as num).toInt();
        _itemsAuditadosSkuMemoria[idReg] = fila;
      }

      setState(() {
        _skuDirigidoActivo = skuBuscar;
        // Mostrar las ubicaciones del SKU buscado + cualquier otra que ya haya marcado en esta sesión
        final idsActuales = nuevasFilas.map((e) => (e['id'] as num).toInt()).toSet();
        final previasMarcadas = _itemsAuditadosSkuMemoria.entries
            .where((e) => !idsActuales.contains(e.key) && _estadoAuditoriaPorId.containsKey(e.key))
            .map((e) => e.value)
            .toList();
        _ubicacionesSkuDirigido = [...nuevasFilas, ...previasMarcadas];
      });

      if (nuevasFilas.isEmpty) {
        _notificar('El SKU $skuBuscar no registra stock en ubicaciones ni en el andén de recepción en $bodegaActiva.', color: Colors.orange);
      }
    } catch (e) {
      _notificar('Error buscando ubicaciones del SKU: ${_mensajeError(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _buscandoSkuDirigido = false);
    }
  }

  Future<void> _generarPdfCiclicoPorSku(
    String loteId,
    String auditorStr,
    List< Map<String, dynamic> > payload,
  ) async {
    final doc = pw.Document();
    final fechaEmision = DateFormat('dd-MM-yyyy HH:mm').format(DateTime.now());
    final cantOk = payload.where((r) => r['estado_auditoria'] == 'CONFORME').length;
    final cantInc = payload.where((r) => r['estado_auditoria'] == 'INCIDENCIA').length;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(26),
        build: (pw.Context context) {
          return [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'LUDIPEK WMS - ACTA DE CONTEO CÍCLICO DIRIGIDO POR SKU',
                  style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F172A')),
                ),
                pw.Text('Acta: $loteId | Fecha: $fechaEmision', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F5F3FF'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Auditor: $auditorStr', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  pw.Text('Total Ubicaciones: ${payload.length}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  for (final o in ['UBICACION', 'ANDEN'])
                    pw.Text('${_etiquetaOrigenCiclico(o)}: ${payload.where((r) => (r['origen'] ?? 'UBICACION') == o).fold<int>(0, (a, r) => a + ((r['unidades_sistema'] as num?)?.toInt() ?? 0))} UN',
                        style: const pw.TextStyle(fontSize: 10)),
                  pw.Text('Conformes (OK): $cantOk', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: PdfColor.fromHex('#047857'))),
                  pw.Text('Incidencias: $cantInc', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: PdfColor.fromHex('#DC2626'))),
                ],
              ),
            ),
            pw.SizedBox(height: 14),
            pw.TableHelper.fromTextArray(
              headers: ['Origen', 'Ubicación', 'Referencia', 'SKU', 'LPN', 'Lote', 'Vencimiento', 'Cajas Sist.', 'Unid. Sist.', 'Resultado Auditoría'],
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 9),
              headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#5B21B6')),
              cellStyle: const pw.TextStyle(fontSize: 9),
              data: payload.map((r) => [
                _etiquetaOrigenCiclico((r['origen'] ?? 'UBICACION').toString()),
                r['codigo_ubicacion'].toString(),
                (r['referencia'] ?? '-').toString(),
                r['sku'].toString(),
                (r['lpn'] ?? '-').toString(),
                (r['lote'] ?? 'S/L').toString(),
                normalizarFechaSql(r['fecha_vencimiento_cl']?.toString()) ?? 'S/F',
                r['cajas_sistema'].toString(),
                r['unidades_sistema'].toString(),
                r['motivo'] != null ? '${r['estado_auditoria']}: ${r['motivo']}' : r['estado_auditoria'].toString(),
              ]).toList(),
            ),
          ];
        },
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => doc.save(),
      name: 'Acta_Ciclico_SKU_$loteId.pdf',
    );
  }

  Future<void> _finalizarConteoSkuDirigidoSupabase() async {
    if (_ubicacionesSkuDirigido.isEmpty) {
      _notificar('No hay ubicaciones en pantalla para reportar.', color: Colors.orange);
      return;
    }

    setState(() => _enviandoCiclicoSku = true);

    final loteId = 'SKU-${DateFormat('yyyyMMdd-HHmmss').format(DateTime.now())}';
    final auditorStr = (usuarioActivo?['nombre_completo'] ?? usuarioActivo?['usuario'] ?? 'APP_RF').toString().toUpperCase();
    final fechaIso = DateTime.now().toUtc().toIso8601String();
    final fechaReporte = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    final List< Map<String, dynamic> > payload = _ubicacionesSkuDirigido.map((item) {
      final int idReg = (item['id'] as num).toInt();
      final String estado = _estadoAuditoriaPorId[idReg] ?? 'SIN_REVISAR';
      return {
        'bodega': bodegaActiva,
        'lote_auditoria': loteId,
        'sku': (item['sku'] ?? _skuDirigidoActivo).toString().toUpperCase(),
        'codigo_ubicacion': (item['codigo_ubicacion'] ?? '').toString().toUpperCase(),
        'origen': (item['origen'] ?? 'UBICACION').toString(),
        'referencia': item['referencia']?.toString(),
        'lpn': item['lpn']?.toString(),
        'lote': (item['lote'] ?? 'S/L').toString(),
        'fecha_vencimiento_cl': item['fecha_vencimiento_cl']?.toString(),
        'cajas_sistema': (item['cajas'] as num?)?.toInt() ?? 0,
        'unidades_sistema': (item['cantidad_unidades'] as num?)?.toInt() ?? 0,
        'estado_auditoria': estado,
        'motivo': estado == 'INCIDENCIA' ? _motivoIncidenciaPorId[idReg] : null,
        'auditor': auditorStr,
        'fecha': fechaIso,
      };
    }).toList();

    try {
      try {
        await supabase.from('auditoria_ciclico_sku').insert(payload);
      } catch (_) {
        // Sin el script 65 la tabla no tiene origen/referencia; versiones muy antiguas, tampoco bodega
        final sinOrigen = payload.map((e) {
          final m = Map<String, dynamic>.from(e);
          m.remove('origen');
          m.remove('referencia');
          m.remove('motivo');
          return m;
        }).toList();
        try {
          await supabase.from('auditoria_ciclico_sku').insert(sinOrigen);
        } catch (_) {
          await supabase.from('auditoria_ciclico_sku').insert(sinOrigen.map((e) {
            final m = Map<String, dynamic>.from(e);
            m.remove('bodega');
            return m;
          }).toList());
        }
      }
    } catch (e) {
      debugPrint('Aviso enviando auditoría de SKU: $e');
    } finally {
      if (mounted) setState(() => _enviandoCiclicoSku = false);
    }
    _refrescarTareasConteo();

    final cantOk = payload.where((v) => v['estado_auditoria'] == 'CONFORME').length;
    final cantInc = payload.where((v) => v['estado_auditoria'] == 'INCIDENCIA').length;

    if (!mounted) return;
    // Mostrar diálogo para cerrar con PDF o Excel (.xlsx); recién al cerrar aquí se limpia la pantalla
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.verified_rounded, color: Color(0xFF6D28D9)),
            SizedBox(width: 8),
            Expanded(child: Text('Cerrar Conteo Cíclico SKU', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Acta enviada a Torre: $loteId', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF5B21B6))),
            const Divider(height: 16),
            Text('• Ubicaciones Conformes (Verde): $cantOk', style: const TextStyle(color: Color(0xFF047857), fontWeight: FontWeight.bold)),
            Text('• Incidencias (Rojo): $cantInc', style: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            const Text('Descargue su respaldo en PDF o Excel para finalizar y limpiar el conteo actual:', style: TextStyle(fontSize: 12)),
          ],
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF047857)),
            onPressed: () async {
              Navigator.pop(ctx);
              await _generarYDescargarExcelNativo(
                nombreHoja: 'Ciclico SKU',
                nombreArchivo: 'Acta_Ciclico_$loteId.xlsx',
                cabeceras: ['LOTE_ACTA', 'ORIGEN', 'UBICACION', 'REFERENCIA', 'SKU', 'LPN', 'LOTE', 'VENCIMIENTO', 'CAJAS_SISTEMA', 'UNIDADES_SISTEMA', 'ESTADO_AUDITORIA', 'AUDITOR', 'FECHA'],
                filas: payload.map((r) => [
                  loteId,
                  _etiquetaOrigenCiclico((r['origen'] ?? 'UBICACION').toString()),
                  r['codigo_ubicacion'].toString(),
                  (r['referencia'] ?? '-').toString(),
                  r['sku'].toString(),
                  (r['lpn'] ?? '-').toString(),
                  (r['lote'] ?? 'S/L').toString(),
                  normalizarFechaSql(r['fecha_vencimiento_cl']?.toString()) ?? 'S/F',
                  r['cajas_sistema'].toString(),
                  r['unidades_sistema'].toString(),
                  r['motivo'] != null ? '${r['estado_auditoria']}: ${r['motivo']}' : r['estado_auditoria'].toString(),
                  auditorStr,
                  fechaReporte,
                ]).toList(),
              );
              if (mounted) {
                setState(() {
                  _estadoAuditoriaPorId.clear();
                  _motivoIncidenciaPorId.clear();
                  _itemsAuditadosSkuMemoria.clear();
                  _ubicacionesSkuDirigido.clear();
                  _txtSkuCiclicoDirigido.clear();
                  _skuDirigidoActivo = '';
                });
              }
            },
            icon: const Icon(Icons.table_view_rounded, size: 18),
            label: const Text('EXCEL (.XLSX)'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6D28D9), foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.pop(ctx);
              await _generarPdfCiclicoPorSku(loteId, auditorStr, payload);
              if (mounted) {
                setState(() {
                  _estadoAuditoriaPorId.clear();
                  _motivoIncidenciaPorId.clear();
                  _itemsAuditadosSkuMemoria.clear();
                  _ubicacionesSkuDirigido.clear();
                  _txtSkuCiclicoDirigido.clear();
                  _skuDirigidoActivo = '';
                });
              }
            },
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
            label: const Text('CERRAR CON PDF'),
          ),
        ],
      ),
    );
  }

  String _etiquetaOrigenCiclico(String origen) {
    switch (origen) {
      case 'ANDEN':
        return 'Andén recepción';
      case 'DESPACHO':
        return 'Despacho';
      default:
        return 'Ubicación';
    }
  }

  Widget _construirVistaCiclicoPorSku() {
    final totalPosiciones = _ubicacionesSkuDirigido.length;
    // Unidades del sistema por origen (vista transversal del SKU)
    final Map<String, int> unPorOrigen = {'UBICACION': 0, 'ANDEN': 0};
    for (final it in _ubicacionesSkuDirigido) {
      final o = ((it as Map)['origen'] ?? 'UBICACION').toString();
      unPorOrigen[o] = (unPorOrigen[o] ?? 0) + ((it['cantidad_unidades'] as num?)?.toInt() ?? 0);
    }
    final unTotal = unPorOrigen.values.fold<int>(0, (a, b) => a + b);
    final totalConformes = _estadoAuditoriaPorId.values.where((v) => v == 'CONFORME').length;
    final totalIncidencias = _estadoAuditoriaPorId.values.where((v) => v == 'INCIDENCIA').length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          borderColor: const Color(0xFF7C3AED),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: const [
                  Icon(Icons.track_changes_rounded, color: Color(0xFF6D28D9), size: 22),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'CONTEO CÍCLICO DIRIGIDO POR SKU',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF5B21B6)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                '• 1 TOQUE: Confirmar ubicación correcta (Verde).\n• DOBLE TOQUE: Marcar como Incidencia / Discrepancia (Rojo).\n• Su avance se mantiene guardado aunque retroceda al menú, hasta cerrar con PDF/Excel.',
                style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _txtSkuCiclicoDirigido,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [UpperCaseTextFormatter()],
                      onChanged: _onChangedBusquedaSkuDirigido,
                      onSubmitted: (_) => _cargarUbicacionesSkuDirigido(),
                      decoration: InputDecoration(
                        labelText: 'SKU o EAN a Auditar',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF6D28D9)),
                          onPressed: () async {
                            await _escanearParaCampo(_txtSkuCiclicoDirigido, 'Escanear SKU a Auditar');
                            if (_txtSkuCiclicoDirigido.text.trim().isNotEmpty) {
                              await _cargarUbicacionesSkuDirigido();
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF6D28D9),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 46),
                    ),
                    onPressed: _buscandoSkuDirigido ? null : () => _cargarUbicacionesSkuDirigido(),
                    child: const Text('Buscar'),
                  ),
                ],
              ),
              if (_sugerenciasSkuDirigido.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F3FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFC4B5FD)),
                  ),
                  child: Column(
                    children: _sugerenciasSkuDirigido.map((sug) {
                      final skuS = (sug['sku'] ?? '').toString().toUpperCase();
                      return ListTile(
                        dense: true,
                        title: Text(skuS, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        subtitle: Text('${sug['descripcion'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                        trailing: const Icon(Icons.touch_app_rounded, color: Color(0xFF6D28D9), size: 18),
                        onTap: () {
                          _txtSkuCiclicoDirigido.text = skuS;
                          _cargarUbicacionesSkuDirigido(skuForzado: skuS);
                        },
                      );
                    }).toList(),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        if (_buscandoSkuDirigido)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),

        if (!_buscandoSkuDirigido && _ubicacionesSkuDirigido.isNotEmpty)
          _TarjetaMovil(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(6)),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('UBICACIONES: $totalPosiciones', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                      Text('OK: $totalConformes', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: Color(0xFF047857))),
                      Text('INCIDENCIAS: $totalIncidencias', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: Color(0xFFDC2626))),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  decoration: BoxDecoration(color: const Color(0xFFF5F3FF), borderRadius: BorderRadius.circular(6)),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text('TOTAL SKU: $unTotal UN', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 11, color: Color(0xFF5B21B6))),
                      Text('Ubicaciones: ${unPorOrigen['UBICACION']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                      Text('Andén: ${unPorOrigen['ANDEN']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFFB45309))),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                ..._ubicacionesSkuDirigido.map((item) {
                  final int idReg = (item['id'] as num).toInt();
                  final String? estado = _estadoAuditoriaPorId[idReg];
                  final bool esConforme = estado == 'CONFORME';
                  final bool esIncidencia = estado == 'INCIDENCIA';

                  Color bgColor = Colors.white;
                  Color borderColor = const Color(0xFFCBD5E1);
                  if (esConforme) {
                    bgColor = const Color(0xFFD1FAE5);
                    borderColor = const Color(0xFF10B981);
                  } else if (esIncidencia) {
                    bgColor = const Color(0xFFFEE2E2);
                    borderColor = const Color(0xFFEF4444);
                  }

                  final vencStr = normalizarFechaSql(item['fecha_vencimiento_cl']?.toString()) ?? 'S/F';
                  final String origenItem = (item['origen'] ?? 'UBICACION').toString();
                  final String prefijoItem = origenItem == 'DESPACHO' ? 'DESPACHO' : 'RACK';
                  final String? referenciaItem =
                      (item['referencia'] ?? '').toString().trim().isEmpty ? null : item['referencia'].toString();

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        setState(() {
                          if (_estadoAuditoriaPorId[idReg] == 'CONFORME') {
                            _estadoAuditoriaPorId.remove(idReg);
                          } else {
                            _estadoAuditoriaPorId[idReg] = 'CONFORME';
                          }
                          _motivoIncidenciaPorId.remove(idReg);
                        });
                      },
                      onDoubleTap: () async {
                        final motivoInc = await _pedirMotivoHallazgo(
                          titulo: 'Incidencia en ${item['codigo_ubicacion']}',
                          ayuda: 'Sistema: ${item['cantidad_unidades'] ?? 0} UN · lote ${item['lote'] ?? 'S/L'}. Indique qué encontró.',
                          motivos: const ['Falta producto', 'Sobra producto', 'Cantidad distinta', 'Lote o vencimiento distinto',
                                          'Producto distinto en la ubicación', 'Ubicación vacía', 'Pallet en otra ubicación', 'Otro'],
                          pideCantidad: true,
                          textoBoton: 'MARCAR INCIDENCIA',
                        );
                        if (motivoInc == null || !mounted) return;
                        setState(() {
                          _estadoAuditoriaPorId[idReg] = 'INCIDENCIA';
                          _motivoIncidenciaPorId[idReg] = motivoInc;
                        });
                        _guardarBorradores();
                        _notificar('Ubicación ${item['codigo_ubicacion']} con INCIDENCIA: $motivoInc', color: const Color(0xFFDC2626));
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: bgColor,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: borderColor, width: (esConforme || esIncidencia) ? 2.0 : 1.0),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    origenItem == 'ANDEN'
                                        ? 'ANDÉN RECEPCIÓN | SKU: ${item['sku']}'
                                        : '$prefijoItem: ${item['codigo_ubicacion']} | SKU: ${item['sku']}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 15,
                                      color: origenItem == 'ANDEN'
                                          ? const Color(0xFFB45309)
                                          : (origenItem == 'DESPACHO' ? const Color(0xFF0369A1) : const Color(0xFF0F172A)),
                                    ),
                                  ),
                                  if (referenciaItem != null) ...[
                                    const SizedBox(height: 2),
                                    Text(referenciaItem, style: const TextStyle(fontSize: 11, color: Color(0xFF475569), fontStyle: FontStyle.italic)),
                                  ],
                                  const SizedBox(height: 2),
                                  Text(
                                    'LPN: ${item['lpn'] ?? 'S/LPN'} | Lote: ${item['lote'] ?? 'S/L'} | Venc: $vencStr',
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF334155), fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Stock Sistema: ${item['cajas'] ?? 0} Cajas (${item['cantidad_unidades'] ?? 0} UN)',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A)),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: esConforme
                                    ? const Color(0xFF047857)
                                    : (esIncidencia ? const Color(0xFFDC2626) : const Color(0xFF64748B)),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                esConforme ? 'CONFORME' : (esIncidencia ? 'INCIDENCIA' : 'PENDIENTE'),
                                style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6D28D9), foregroundColor: Colors.white),
                    onPressed: _enviandoCiclicoSku ? null : _finalizarConteoSkuDirigidoSupabase,
                    icon: _enviandoCiclicoSku
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.picture_as_pdf_rounded),
                    label: Text(
                      _enviandoCiclicoSku ? 'ENVIANDO ACTA...' : 'CERRAR CONTEO CON PDF / EXCEL Y ENVIAR A TORRE',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
