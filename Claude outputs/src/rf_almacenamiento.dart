// ignore_for_file: invalid_use_of_protected_member
// Almacenamiento, inventario cíclico, control de stock y movimiento a picking.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfAlmacenamiento on _TerminalRfScreenState {
  // ===================================================================
  // LÓGICA DE INVENTARIO CÍCLICO CON LIMPIEZA DE UBICACIÓN Y VENCIMIENTO CHILENO
  // ===================================================================
  Future<void> _seleccionarFechaCalendarioCiclico() async {
    final hoy = DateTime.now();
    final elegida = await showDatePicker(
      context: context,
      initialDate: hoy.add(const Duration(days: 365)),
      firstDate: DateTime(2020),
      lastDate: DateTime(2038),
      helpText: 'SELECCIONE FECHA DE VENCIMIENTO',
    );
    if (elegida != null && mounted) {
      setState(() {
        _cicloVencimientoCtrl.text = DateFormat('dd/MM/yyyy').format(elegida);
      });
    }
  }

  Future<void> _registrarConteoCiclico() async {
    if (_registrandoConteo) return;
    setState(() => _registrandoConteo = true);
    try {
      await _registrarConteoCiclicoInterno();
    } finally {
      if (mounted) setState(() => _registrandoConteo = false);
    }
  }

  Future<void> _registrarConteoCiclicoInterno() async {
    String ubicacionLimpia = _cicloUbicacionCtrl.text.trim().toUpperCase()
        .replaceAll('RACK ', '')
        .replaceAll('RACK', '')
        .replaceAll(' ', '-');
    ubicacionLimpia = ubicacionLimpia.replaceAll(RegExp(r'-+'), '-');

    final lpn = _cicloLpnCtrl.text.trim().toUpperCase();
    final sku = _cicloSkuCtrl.text.trim().toUpperCase();
    final lote = _cicloLoteCtrl.text.trim().toUpperCase();
    final vencTexto = _cicloVencimientoCtrl.text.trim();
    final cantidadStr = _cicloCajasCtrl.text.trim();

    if (ubicacionLimpia.isEmpty || sku.isEmpty || cantidadStr.isEmpty) {
      _notificar('Ubicación, SKU y Cantidad son obligatorios.', color: Colors.orange);
      return;
    }

    final int cajasContadas = int.tryParse(cantidadStr) ?? -1;
    if (cajasContadas < 0) {
      _notificar('La cantidad de cajas debe ser un número válido.', color: Colors.red);
      return;
    }

    if (_maestraUbicaciones.isNotEmpty && !_maestraUbicaciones.contains(ubicacionLimpia)) {
      _notificar('BLOQUEO: La ubicación $ubicacionLimpia no existe en la Maestra de $bodegaActiva.', color: Colors.red);
      return;
    }

    final bool esEdicion = _editandoConteoId != null;
    try {
      // El servidor calcula unidades con la maestra, suma/fija el stock con bloqueo y escribe el kardex
      final dynamic res = await supabase.rpc('wms_registrar_conteo', params: {
        'p_bodega': bodegaActiva,
        'p_ubicacion': ubicacionLimpia,
        'p_sku': sku,
        'p_lote': lote.isEmpty ? 'S/L' : lote,
        'p_vencimiento': vencTexto,
        'p_lpn': lpn.isEmpty ? null : lpn,
        'p_cajas': cajasContadas,
        'p_modo': 'SUMAR',
        'p_inventario_id': _editandoConteoId,
        'p_usuario': _usuarioRf(),
      });
      final r = Map<String, dynamic>.from(res as Map);
      _refrescarTareasConteo();

      if (r['sin_cambios'] == true) {
        _notificar((r['mensaje'] ?? 'No se creó registro porque la cantidad es 0.').toString(), color: Colors.orange);
        return;
      }

      if (esEdicion) {
        _notificar('Modificación exitosa: ${r['unidades_antes']} → ${r['unidades_despues']} UN.', color: const Color(0xFF047857));
        setState(() {
          _editandoConteoId = null; // Liberar el modo edición
          _cicloLpnCtrl.clear();
          _cicloCajasCtrl.clear();
        });
        return;
      }

      setState(() {
        _cicloUbicacionCtrl.text = (r['ubicacion'] ?? ubicacionLimpia).toString();
      });

      final mantener = await _preguntarMantenerDatos(
        tituloMovimiento: 'Conteo Cíclico Registrado',
        detalleMovimiento:
            'Ubicación: ${r['ubicacion']}\nSKU: ${r['sku']} | Cajas: $cajasContadas (x${r['multiplo']})\nStock ubicación: ${r['unidades_antes']} → ${r['unidades_despues']} UN\nLote: ${r['lote']} | Venc: ${vencTexto.isEmpty ? 'S/F' : vencTexto}',
        camposQueSeMantienen: 'LPN y SKU (Para auditar otro lote del mismo pallet)',
      );

      setState(() {
        _cicloCajasCtrl.clear();
        if (mantener) {
          // Mantener LPN y SKU. Borrar el resto (Lote, Venc) para forzar su reingreso
          _cicloLoteCtrl.clear();
          _cicloVencimientoCtrl.clear();
        } else {
          _cicloLpnCtrl.clear();
          _cicloSkuCtrl.clear();
          _cicloLoteCtrl.clear();
          _cicloVencimientoCtrl.clear();
          _sugerenciasSkuCiclico.clear();
          _colorBordeSkuCiclico = const Color(0xFFCBD5E1);
        }
      });
    } catch (e) {
      _notificar('No se registró el conteo: ${_mensajeError(e)}', color: Colors.red);
    }
  }

  // ===================================================================
  // LÓGICA DE ALMACENAMIENTO PASO A PASO (PANTALLA 1 -> PANTALLA 2)
  // ===================================================================
  Future<void> _escanearLpnAlmacenamiento() async {
    final cod = await showDialog<String>(
      context: context,
      builder: (_) => const _DialogoEscanerVivo(titulo: 'Paso 1: Escanear LPN a Almacenar'),
    );
    if (cod != null && cod.trim().isNotEmpty) {
      final limpio = cod.trim().toUpperCase();
      final lpnFinal = (limpio.length == 18 && RegExp(r'^\d+$').hasMatch(limpio)) ? 'SSCC-$limpio' : limpio;
      setState(() {
        _txtPutLpn.text = lpnFinal;
      });
      await _validarLpnParaAlmacenamiento();
    }
  }

  Future<void> _validarLpnParaAlmacenamiento() async {
    var lpn = _txtPutLpn.text.trim().toUpperCase();
    if (lpn.isEmpty) {
      _notificar('Escanee o digite un código de LPN.', color: const Color(0xFFD97706));
      return;
    }
    if (lpn.length == 18 && RegExp(r'^\d+$').hasMatch(lpn)) {
      lpn = 'SSCC-$lpn';
      _txtPutLpn.text = lpn;
    }

    setState(() => _validandoLpnAlmacenamiento = true);

    try {
      // El servidor decide si el LPN está en andén, en rack, repartido o ya consumido
      final dynamic res = await rpcLectura('wms_consultar_lpn', {'p_bodega': bodegaActiva, 'p_lpn': lpn});
      final info = Map<String, dynamic>.from(res as Map);
      final estado = (info['estado'] ?? '').toString();
      if (estado != 'EN_RACK' && estado != 'EN_ANDEN') {
        _notificar((info['mensaje'] ?? 'El LPN $lpn no se puede almacenar.').toString(), color: const Color(0xFFDC2626));
        return;
      }
      final lineas = ((info['lineas'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final origen = (info['origen'] ?? 'ANDEN_TRANSITO').toString().toUpperCase();

      setState(() {
        _lineasLpnAlmacenamiento = lineas;
        _origenLpnAlmacenamiento = origen;
        _pasoAlmacenamiento = 2;
        _sugerenciasPutaway = [];
      });
      _cargarSugerenciasPutaway(lpn);
      _notificar(
        estado == 'EN_RACK'
            ? 'LPN $lpn validado (Origen: $origen). Ahora escanee la Ubicación.'
            : 'LPN $lpn validado (${lineas.length} líneas). Escanee Ubicación Destino.',
        color: const Color(0xFF047857),
      );
    } catch (ex) {
      _notificar('Error validando LPN: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    } finally {
      if (mounted) setState(() => _validandoLpnAlmacenamiento = false);
    }
  }

  /// Almacenamiento dirigido: dónde dejar el pallet según la ubicación de picking de su SKU.
  Future<void> _cargarSugerenciasPutaway(String lpn) async {
    try {
      final res = await rpcLectura('wms_sugerir_ubicacion_lpn', {'p_bodega': bodegaActiva, 'p_lpn': lpn});
      final lista = List<Map<String, dynamic>>.from((res as List).map((e) => Map<String, dynamic>.from(e as Map)));
      if (!mounted) return;
      setState(() => _sugerenciasPutaway = lista);
      if (lista.isNotEmpty && _txtPutUbi.text.trim().isEmpty) {
        _txtPutUbi.text = (lista.first['ubicacion'] ?? '').toString();
        _validarUbicacionPutaway(_txtPutUbi.text);
      }
    } catch (e) {
      debugPrint('Sugerencia de almacenamiento: $e');
    }
  }

  Future<void> _cargarMisAlmacenamientos() async {
    setState(() => _cargandoMisAlm = true);
    try {
      final res = await rpcLectura('wms_mis_almacenamientos', {'p_bodega': bodegaActiva, 'p_usuario': _usuarioRf(), 'p_horas': 24});
      final lista = List<Map<String, dynamic>>.from((res as List).map((e) => Map<String, dynamic>.from(e as Map)));
      if (mounted) setState(() => _misAlmacenamientos = lista);
    } catch (e) {
      debugPrint('Historial de almacenamiento: $e');
    } finally {
      if (mounted) setState(() => _cargandoMisAlm = false);
    }
  }

  /// Reporte de una incongruencia al supervisor (recepción, almacenamiento y reabastecimiento).
  Future<void> _dialogoReporteOperador() async {
    final modulo = _tabActual == 0 ? 'RECEPCION' : (_tabActual == 1 ? 'ALMACENAMIENTO' : 'REABASTECIMIENTO');
    const tiposPorModulo = {
      'RECEPCION': ['Cantidad no coincide con la OC', 'Producto no viene en la OC', 'Lote o vencimiento distinto',
                    'Producto dañado', 'Código no lee / sin etiqueta'],
      'ALMACENAMIENTO': ['Ubicación ocupada', 'Ubicación no existe o sin etiqueta', 'Pallet no está donde dice el sistema',
                         'Cantidad no coincide', 'Producto dañado'],
      'REABASTECIMIENTO': ['Picking lleno', 'No hay stock en reserva', 'Pallet no está en la ubicación', 'Lote distinto al sugerido',
                           'Cantidad no coincide'],
    };
    final tipos = <String>[...tiposPorModulo[modulo]!, 'Otro'];
    final txtLpn = TextEditingController();
    final txtUbic = TextEditingController();
    final txtSku = TextEditingController();
    final txtDetalle = TextEditingController();
    String? tipo;
    Widget campo(TextEditingController c, String label, IconData icono, StateSetter setD, {bool ubic = false}) => TextField(
          controller: c,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [UpperCaseTextFormatter()],
          decoration: InputDecoration(
            labelText: label, prefixIcon: Icon(icono), isDense: true,
            suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: () async {
              final cod = await showDialog<String>(context: context, builder: (_) => _DialogoEscanerVivo(titulo: label));
              if (cod != null && cod.trim().isNotEmpty) {
                setD(() => c.text = ubic ? _normalizarRackOCodigo(cod) : cod.trim().toUpperCase());
              }
            }),
          ),
        );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: Row(children: [
          const Icon(Icons.report_problem_rounded, color: Color(0xFFB45309)),
          const SizedBox(width: 8),
          Expanded(child: Text('REPORTAR · $modulo', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
        ]),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('El supervisor lo verá en el PC (Requiere atención) para ir a revisar.',
              style: TextStyle(fontSize: 12, color: Color(0xFF475569))),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: tipo, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Qué pasó *'),
            items: tipos.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
            onChanged: (v) => setD(() => tipo = v),
          ),
          const SizedBox(height: 8),
          campo(txtLpn, 'LPN', Icons.qr_code_2_rounded, setD),
          const SizedBox(height: 8),
          campo(txtUbic, 'Ubicación', Icons.place_outlined, setD, ubic: true),
          const SizedBox(height: 8),
          campo(txtSku, 'SKU / EAN', Icons.inventory_2_outlined, setD),
          const SizedBox(height: 8),
          TextField(controller: txtDetalle, maxLines: 3,
              decoration: const InputDecoration(labelText: 'Detalle (qué vio, cuánto hay, OC…)')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB45309), foregroundColor: Colors.white),
            icon: const Icon(Icons.send_rounded),
            label: const Text('ENVIAR REPORTE'),
            onPressed: tipo == null ? null : () {
              if (tipo == 'Otro' && txtDetalle.text.trim().length < 4) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Escriba el detalle.'), backgroundColor: Colors.orange));
                return;
              }
              Navigator.pop(ctx, true);
            },
          ),
        ],
      )),
    );
    if (ok != true) return;
    try {
      await supabase.rpc('wms_crear_reporte_operacion', params: {
        'p_bodega': bodegaActiva, 'p_modulo': modulo, 'p_tipo': tipo,
        'p_lpn': txtLpn.text.trim().isEmpty ? null : txtLpn.text.trim(),
        'p_ubicacion': txtUbic.text.trim().isEmpty ? null : _normalizarRackOCodigo(txtUbic.text),
        'p_sku': txtSku.text.trim().isEmpty ? null : txtSku.text.trim(),
        'p_detalle': txtDetalle.text.trim(),
        'p_usuario': _usuarioRf(),
      });
      _notificar('Reporte enviado. El supervisor lo verá en el PC.', color: const Color(0xFF047857));
    } catch (e) {
      _notificar('No se pudo enviar el reporte: ${_mensajeError(e)}', color: Colors.red);
    }
  }

  // ---------------- REPORTAR UN PROBLEMA DE LA APP (llega al módulo Desarrollador del PC) ----------------
  Future<void> _dialogoReportarProblemaApp() async {
    const tipos = {
      'PROBLEMA': 'Algo no funciona',
      'ERROR': 'Apareció un mensaje de error',
      'MEJORA': 'Sugerencia de mejora',
      'CONSULTA': 'Consulta / duda',
    };
    final modulo = _nombreModuloActual();
    final txtTitulo = TextEditingController();
    final txtDetalle = TextEditingController();
    String tipo = 'PROBLEMA';
    bool bloquea = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.bug_report_outlined, color: Color(0xFFB91C1C)),
          SizedBox(width: 8),
          Expanded(child: Text('Reportar un problema', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
        ]),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Pantalla: $modulo · versión $kVersionApp', style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: tipo, isExpanded: true,
            decoration: const InputDecoration(labelText: '¿Qué quiere reportar?'),
            items: tipos.entries.map((t) => DropdownMenuItem(value: t.key, child: Text(t.value))).toList(),
            onChanged: (v) => setD(() => tipo = v ?? 'PROBLEMA'),
          ),
          const SizedBox(height: 8),
          TextField(controller: txtTitulo, maxLength: 120,
              decoration: const InputDecoration(labelText: 'En pocas palabras, ¿qué pasó? *', isDense: true)),
          TextField(controller: txtDetalle, maxLines: 4,
              decoration: const InputDecoration(labelText: 'Detalle: qué hacía, qué esperaba, LPN / OV / OC',
                  isDense: true)),
          const SizedBox(height: 4),
          CheckboxListTile(
            value: bloquea, contentPadding: EdgeInsets.zero, dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Me impide seguir trabajando', style: TextStyle(fontSize: 13)),
            onChanged: (v) => setD(() => bloquea = v ?? false),
          ),
          const Text('Si apareció un mensaje de error, ya quedó registrado solo; cuente lo que estaba haciendo.',
              style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB91C1C), foregroundColor: Colors.white),
            icon: const Icon(Icons.send_rounded),
            label: const Text('ENVIAR'),
            onPressed: () {
              if (txtTitulo.text.trim().length < 4) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('Escriba en pocas palabras qué pasó.'), backgroundColor: Colors.orange));
                return;
              }
              Navigator.pop(ctx, true);
            },
          ),
        ],
      )),
    );
    if (ok != true) return;
    try {
      final r = await supabase.rpc('wms_reportar_problema', params: {
        'p_origen': 'RF', 'p_modulo': modulo, 'p_tipo': tipo,
        'p_titulo': txtTitulo.text.trim(), 'p_descripcion': txtDetalle.text.trim(),
        'p_usuario': _usuarioRf(), 'p_bodega': bodegaActiva, 'p_version': kVersionApp,
        'p_dispositivo': 'RF $bodegaActiva', 'p_prioridad': bloquea ? 'ALTA' : 'MEDIA',
      });
      final id = (r is Map) ? r['id'] : null;
      _notificar('Reporte${id != null ? ' #$id' : ''} enviado. Vea su estado en Menú › Mis reportes.',
          color: const Color(0xFF047857));
    } catch (e) {
      _notificar('No se pudo enviar el reporte: ${_mensajeError(e)}', color: Colors.red);
    }
  }

  Future<void> _verMisReportes() async {
    List lista = [];
    try {
      final r = await rpcLectura('wms_mis_tickets', {'p_usuario': _usuarioRf()});
      if (r is List) lista = r;
    } catch (e) {
      _notificar('No se pudieron leer sus reportes: ${_mensajeError(e)}', color: Colors.red);
      return;
    }
    if (!mounted) return;
    const estados = {
      'NUEVO': ['Recibido', Color(0xFFB45309)],
      'EN_REVISION': ['En revisión', Color(0xFFB45309)],
      'EN_DESARROLLO': ['En desarrollo', Color(0xFF1D4ED8)],
      'RESUELTO': ['Resuelto', Color(0xFF047857)],
      'DESCARTADO': ['Cerrado', Color(0xFF64748B)],
    };
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(child: SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.75,
        child: Column(children: [
          ListTile(
            leading: const Icon(Icons.list_alt_rounded),
            title: const Text('Mis reportes', style: TextStyle(fontWeight: FontWeight.w900)),
            trailing: TextButton.icon(
              icon: const Icon(Icons.add_rounded), label: const Text('NUEVO'),
              onPressed: () {
                Navigator.pop(ctx);
                _dialogoReportarProblemaApp();
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(child: lista.isEmpty
              ? const Center(child: Text('Aún no ha enviado reportes.', style: TextStyle(color: Colors.grey)))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: lista.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final t = Map<String, dynamic>.from(lista[i] as Map);
                    final est = estados[t['estado']] ?? [t['estado'].toString(), Colors.grey];
                    final coms = (t['comentarios'] is List) ? t['comentarios'] as List : const [];
                    return Card(child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text('#${t['id']} · ${t['titulo']}',
                              style: const TextStyle(fontWeight: FontWeight.bold))),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                                color: (est[1] as Color).withOpacity(0.12), borderRadius: BorderRadius.circular(6)),
                            child: Text(est[0] as String,
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: est[1] as Color)),
                          ),
                        ]),
                        const SizedBox(height: 4),
                        Text('${t['modulo'] ?? '-'} · ${t['creado'] ?? ''}',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                        if ((t['respuesta'] ?? '').toString().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text('Respuesta: ${t['respuesta']}', style: const TextStyle(fontSize: 13)),
                        ],
                        ...coms.map((c) => Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text('${(c as Map)['fecha'] ?? ''} · ${c['usuario'] ?? ''}: ${c['texto'] ?? ''}',
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
                            )),
                      ]),
                    ));
                  },
                )),
        ]),
      )),
    );
  }

  // ---------------- MÓDULO 11 · CONSULTA DE STOCK (solo lectura) ----------------
  Future<void> _buscarStockOperador([String? texto]) async {
    final t = (texto ?? _txtConsultaStockOp.text).trim().toUpperCase();
    if (t.isEmpty) return;
    String q = t;
    final gs1 = parsearCodigoGs1128(t);
    if (gs1.isNotEmpty && gs1['gtin'] != null) q = gs1['gtin'].toString().toUpperCase();
    setState(() { _buscandoStockOp = true; _ultimaConsultaStockOp = q; });
    try {
      final res = await rpcLectura('wms_consulta_stock_operador', {'p_bodega': bodegaActiva, 'p_texto': q});
      final m = Map<String, dynamic>.from(res as Map);
      final lista = ((m['skus'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (mounted) setState(() => _resConsultaStockOp = lista);
      if (lista.isEmpty) _notificar('No se encontró ningún producto con "$q".', color: Colors.orange);
    } catch (e) {
      _notificar('No se pudo consultar: ${_mensajeError(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _buscandoStockOp = false);
    }
  }

  String _fmtMiles(num n) {
    final t = n.round().abs().toString();
    final b = StringBuffer(n < 0 ? '-' : '');
    for (var i = 0; i < t.length; i++) {
      if (i > 0 && (t.length - i) % 3 == 0) b.write('.');
      b.write(t[i]);
    }
    return b.toString();
  }

  Widget _construirVistaConsultaStock() {
    Widget chipDato(String titulo, String valor, Color color) => Expanded(child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color.withOpacity(0.35))),
          child: Column(children: [
            Text(valor, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: color)),
            Text(titulo, style: const TextStyle(fontSize: 10.5, color: Color(0xFF475569)), textAlign: TextAlign.center),
          ]),
        ));
    return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
      _TarjetaMovil(borderColor: const Color(0xFF7C3AED), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('CONSULTA DE STOCK', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Color(0xFF5B21B6))),
        const Text('Escanee el EAN o escriba el SKU o parte del nombre.', style: TextStyle(fontSize: 12, color: Color(0xFF475569))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: TextField(
            controller: _txtConsultaStockOp, autofocus: true,
            textCapitalization: TextCapitalization.characters, inputFormatters: [UpperCaseTextFormatter()],
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _buscarStockOperador(),
            decoration: const InputDecoration(labelText: 'EAN / SKU / descripción', prefixIcon: Icon(Icons.search_rounded)),
          )),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: () async {
              await _escanearParaCampo(_txtConsultaStockOp, 'Escanear producto');
              if (_txtConsultaStockOp.text.isNotEmpty) await _buscarStockOperador();
            },
            child: const Icon(Icons.qr_code_scanner),
          ),
        ]),
        if (_buscandoStockOp) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator()),
      ])),
      if (!_buscandoStockOp && _resConsultaStockOp.isEmpty && _ultimaConsultaStockOp.isNotEmpty)
        const Padding(padding: EdgeInsets.all(16),
            child: Text('Sin resultados.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF64748B)))),
      if (_resConsultaStockOp.length > 1)
        Padding(padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: Text('${_resConsultaStockOp.length} productos coinciden con "$_ultimaConsultaStockOp"',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569)))),
      ..._resConsultaStockOp.map((p) {
        final total = (p['total'] as num?)?.toInt() ?? 0;
        final mult = (p['multiplo'] as num?)?.toInt() ?? 1;
        final ubics = ((p['ubicaciones'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        final pickFijo = (p['picking_fijo'] ?? '').toString();
        final sinStock = total <= 0;
        return Padding(padding: const EdgeInsets.only(top: 10), child: _TarjetaMovil(
          borderColor: sinStock ? const Color(0xFFDC2626) : const Color(0xFF16A34A),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('${p['sku']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: sinStock ? const Color(0xFFFEE2E2) : const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(6)),
                child: Text(sinStock ? 'SIN STOCK' : 'HAY STOCK',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11, color: sinStock ? const Color(0xFFB91C1C) : const Color(0xFF15803D))),
              ),
            ]),
            Text('${p['descripcion'] ?? ''}', style: const TextStyle(fontSize: 12, color: Color(0xFF334155))),
            const SizedBox(height: 8),
            Row(children: [
              chipDato('TOTAL UN', _fmtMiles(total), const Color(0xFF1D4ED8)),
              const SizedBox(width: 6),
              chipDato(mult > 1 ? 'CAJAS (x$mult)' : 'CAJAS', mult > 1 ? _fmtMiles(total ~/ mult) : '—', const Color(0xFF7C3AED)),
              const SizedBox(width: 6),
              chipDato('EN PICKING', _fmtMiles((p['en_picking'] as num?) ?? 0), const Color(0xFF047857)),
              const SizedBox(width: 6),
              chipDato('EN RESERVA', _fmtMiles((p['en_reserva'] as num?) ?? 0), const Color(0xFF475569)),
            ]),
            const SizedBox(height: 8),
            Text(pickFijo.isNotEmpty ? 'Picking fijo: $pickFijo' : 'Sin ubicación de picking fija',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold,
                    color: pickFijo.isNotEmpty ? const Color(0xFF047857) : const Color(0xFF64748B))),
            if ((p['proximo_vencimiento'] ?? '').toString().isNotEmpty)
              Text('Próximo vencimiento: ${p['proximo_vencimiento']}', style: const TextStyle(fontSize: 12)),
            if (((p['en_merma'] as num?) ?? 0) > 0)
              Text('En merma (no disponible): ${_fmtMiles((p['en_merma'] as num?) ?? 0)} UN',
                  style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C))),
            if (ubics.isNotEmpty) ...[
              const Divider(height: 18),
              ...ubics.map((u) {
                final zona = (u['zona'] ?? '').toString();
                final color = zona == 'PICKING' ? const Color(0xFF047857) : (zona == 'MERMA' ? const Color(0xFFB91C1C) : const Color(0xFF334155));
                return Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(children: [
                  Container(width: 4, height: 34, color: color),
                  const SizedBox(width: 8),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${u['ubicacion']}  ·  $zona', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: color)),
                    Text('${(u['lpn'] ?? '').toString().isEmpty ? 'sin LPN' : u['lpn']} · lote ${u['lote']} · vence ${u['vencimiento'] ?? 'S/F'}',
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
                  ])),
                  Text('${_fmtMiles((u['unidades'] as num?) ?? 0)} UN', style: const TextStyle(fontWeight: FontWeight.w900)),
                ]));
              }),
            ],
          ]),
        ));
      }),
    ]);
  }

  Future<void> _dialogoReporteAlmacenamiento(Map fila) async {
    final lpn = (fila['lpn'] ?? '').toString();
    final actual = (fila['ubicacion_actual'] ?? fila['destino'] ?? '').toString();
    final txtNueva = TextEditingController();
    final txtDetalle = TextEditingController();
    const tipos = ['Ubicación equivocada', 'Cantidad no coincide', 'Producto dañado', 'Etiqueta LPN dañada o repetida', 'Otro'];
    String? tipo;
    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: Text('LPN $lpn', style: const TextStyle(fontWeight: FontWeight.w900)),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Guardado en ${fila['destino']}${actual.isNotEmpty && actual != fila['destino'] ? ' · hoy está en $actual' : ''}',
              style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
          const SizedBox(height: 12),
          const Text('CORREGIR UBICACIÓN AHORA', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Color(0xFF047857))),
          const Text('Si el pallet quedó en otra posición, escanee dónde está realmente.', style: TextStyle(fontSize: 11)),
          TextField(controller: txtNueva, textCapitalization: TextCapitalization.characters,
            inputFormatters: [UpperCaseTextFormatter()],
            decoration: InputDecoration(labelText: 'Ubicación correcta (ej. C-22-03)', prefixIcon: const Icon(Icons.place_outlined),
              suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: () async {
                final cod = await showDialog<String>(context: ctx, builder: (_) => const _DialogoEscanerVivo(titulo: 'Escanear ubicación correcta'));
                if (cod != null && cod.trim().isNotEmpty) setD(() => txtNueva.text = _normalizarRackOCodigo(cod));
              }))),
          const SizedBox(height: 16),
          const Text('O AVISAR AL SUPERVISOR', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Color(0xFFB45309))),
          DropdownButtonFormField<String>(
            value: tipo, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Qué pasó'),
            items: tipos.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
            onChanged: (v) => setD(() => tipo = v),
          ),
          TextField(controller: txtDetalle, maxLines: 2, decoration: const InputDecoration(labelText: 'Detalle (obligatorio si elige "Otro")')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CERRAR')),
          OutlinedButton(onPressed: tipo == null ? null : () {
            if (tipo == 'Otro' && txtDetalle.text.trim().length < 4) {
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Escriba el detalle.'), backgroundColor: Colors.orange));
              return;
            }
            Navigator.pop(ctx, 'REPORTAR');
          }, child: const Text('ENVIAR REPORTE')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, 'MOVER'), child: const Text('CORREGIR UBICACIÓN')),
        ],
      )),
    );
    if (accion == null) return;
    try {
      if (accion == 'MOVER') {
        final nueva = _normalizarRackOCodigo(txtNueva.text);
        if (nueva.isEmpty) {
          _notificar('Escanee la ubicación correcta.', color: Colors.orange);
          return;
        }
        final res = await supabase.rpc('wms_almacenar_lpn', params: {
          'p_bodega': bodegaActiva, 'p_lpn': lpn, 'p_ubicacion_destino': nueva, 'p_usuario': _usuarioRf(),
        });
        final r = Map<String, dynamic>.from(res as Map);
        _notificar('LPN $lpn corregido: ${r['origen']} → ${r['destino']}.', color: const Color(0xFF047857));
      } else {
        await supabase.rpc('wms_crear_reporte_operacion', params: {
          'p_bodega': bodegaActiva, 'p_modulo': 'ALMACENAMIENTO', 'p_tipo': tipo, 'p_lpn': lpn,
          'p_ubicacion': actual.isNotEmpty ? actual.split(',').first.trim() : fila['destino'], 'p_sku': null,
          'p_detalle': [if (txtNueva.text.trim().isNotEmpty) 'Ubicación indicada: ${_normalizarRackOCodigo(txtNueva.text)}',
                        if (txtDetalle.text.trim().isNotEmpty) txtDetalle.text.trim()].join(' · '),
          'p_usuario': _usuarioRf(),
        });
        _notificar('Reporte enviado. El supervisor lo verá en el PC.', color: const Color(0xFF047857));
      }
    } catch (e) {
      _notificar('No se pudo: ${_mensajeError(e)}', color: Colors.red);
    }
    await _cargarMisAlmacenamientos();
  }

  Widget _tarjetaHistorialAlmacenamiento() {
    return _TarjetaMovil(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.history_rounded, color: Color(0xFF1D4ED8)),
          const SizedBox(width: 8),
          Expanded(child: Text('MIS ALMACENAMIENTOS · ÚLTIMAS 24 H (${_misAlmacenamientos.length})',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF1E3A8A)))),
          IconButton(
            onPressed: _cargandoMisAlm ? null : _cargarMisAlmacenamientos,
            icon: _cargandoMisAlm
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync, size: 20),
          ),
        ]),
        if (_misAlmacenamientos.isEmpty && !_cargandoMisAlm)
          const Padding(padding: EdgeInsets.only(top: 4),
              child: Text('Todavía no ha almacenado pallets hoy.', style: TextStyle(fontSize: 12, color: Color(0xFF64748B)))),
        ..._misAlmacenamientos.map((f) {
          final esMerma = (f['tipo'] ?? '') == 'ENVIO_MERMA';
          final destino = (f['destino'] ?? '').toString();
          final actual = (f['ubicacion_actual'] ?? '').toString();
          final movido = actual.isNotEmpty && actual != destino;
          final hora = DateTime.tryParse('${f['fecha'] ?? ''}');
          return Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
            decoration: BoxDecoration(
              color: esMerma ? const Color(0xFFFEF2F2) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: esMerma ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0)),
            ),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${f['lpn']}  →  $destino', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                Text('${hora == null ? '' : DateFormat('HH:mm').format(hora.toLocal())} · ${f['skus']} SKU · ${f['unidades']} UN'
                    '${esMerma ? ' · MERMA' : ''}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                if (movido)
                  Text('Hoy está en: $actual', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFB45309))),
              ])),
              TextButton.icon(
                onPressed: () => _dialogoReporteAlmacenamiento(f),
                icon: const Icon(Icons.flag_outlined, size: 18, color: Color(0xFFB45309)),
                label: const Text('REPORTAR', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFB45309))),
              ),
            ]),
          );
        }),
      ]),
    );
  }

  Future<void> _verificarPermisoDepurar() async {
    try {
      final res = await rpcLectura('wms_puede_depurar_stock', {'p_usuario': _usuarioRf()});
      if (mounted) setState(() => _puedeDepurarStock = res == true);
    } catch (_) {
      if (mounted) setState(() => _puedeDepurarStock = false);
    }
  }

  String _claveDuplicado(Map r) => [
        (r['codigo_ubicacion'] ?? '').toString().toUpperCase(),
        (r['lpn'] ?? '').toString().toUpperCase(),   // otro LPN = otro pallet, no es duplicado
        (r['sku'] ?? '').toString().toUpperCase(),
        (r['lote'] ?? 'S/L').toString().toUpperCase(),
        (r['fecha_vencimiento_cl'] ?? '').toString(),
        '${r['cantidad_unidades'] ?? 0}',
      ].join('|');

  Future<void> _eliminarDuplicado(Map r) async {
    final txtMotivo = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar fila duplicada', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${r['codigo_ubicacion']} · LPN ${r['lpn'] ?? '-'}\nSKU ${r['sku']} · lote ${r['lote'] ?? 'S/L'} · ${r['cantidad_unidades']} UN'),
          const SizedBox(height: 8),
          const Text('Se borra esta fila y se conserva la otra igual. Queda registrado en el kardex con su usuario.',
              style: TextStyle(fontSize: 12, color: Color(0xFF92400E))),
          TextField(controller: txtMotivo, decoration: const InputDecoration(labelText: 'Motivo *')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            onPressed: () {
              if (txtMotivo.text.trim().length < 4) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Escriba el motivo.'), backgroundColor: Colors.orange));
                return;
              }
              Navigator.pop(ctx, true);
            }, child: const Text('ELIMINAR DUPLICADO')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final res = await supabase.rpc('wms_eliminar_stock_duplicado', params: {
        'p_inventario_id': r['id'], 'p_usuario': _usuarioRf(), 'p_motivo': txtMotivo.text.trim(),
      });
      final x = Map<String, dynamic>.from(res as Map);
      _notificar('Duplicado eliminado en ${x['ubicacion']} (${x['unidades']} UN).', color: const Color(0xFF047857));
    } catch (e) {
      _notificar('No se eliminó: ${_mensajeError(e)}', color: Colors.red);
    }
    await _ejecutarBusquedaStockConCruceMaestra(_txtScanConsulta.text);
  }

  Future<void> _asignarZonaPickingANivel1(Map fila) async {
    final txt = TextEditingController(text: _pickingFijoSku ??
        (_stockPickingSku.isNotEmpty ? (_stockPickingSku.first['codigo_ubicacion'] ?? '').toString() : ''));
    final destino = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: const Text('Asignar a nivel 01', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${fila['sku']} · lote ${fila['lote'] ?? 'S/L'} · ${fila['cajas'] ?? 0} Cj (${fila['cantidad_unidades'] ?? 0} UN)'
              '${(fila['lpn'] ?? '').toString().isNotEmpty ? '\nLPN ${fila['lpn']}' : ''}'),
          const SizedBox(height: 8),
          const Text('Escanee la ubicación de picking donde está físicamente este producto.', style: TextStyle(fontSize: 12)),
          TextField(controller: txt, textCapitalization: TextCapitalization.characters, inputFormatters: [UpperCaseTextFormatter()],
            decoration: InputDecoration(labelText: 'Ubicación nivel 01 (ej. B-25-01)',
              suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: () async {
                final cod = await showDialog<String>(context: ctx, builder: (_) => const _DialogoEscanerVivo(titulo: 'Escanear ubicación de picking'));
                if (cod != null && cod.trim().isNotEmpty) setD(() => txt.text = _normalizarRackOCodigo(cod));
              }))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCELAR')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, _normalizarRackOCodigo(txt.text)), child: const Text('ASIGNAR')),
        ],
      )),
    );
    if (destino == null || destino.isEmpty) return;
    if (!_esUbicacionPicking(destino)) {
      _notificar('$destino no es picking. Use una ubicación de nivel 01 (ej. B-25-01).', color: Colors.orange);
      return;
    }
    try {
      final tieneLpn = (fila['lpn'] ?? '').toString().trim().isNotEmpty;
      final dynamic res = tieneLpn
          ? await supabase.rpc('wms_mover_lpn_a_picking', params: {
              'p_inventario_id': fila['id'], 'p_destino': destino, 'p_usuario': _usuarioRf()})
          : await supabase.rpc('wms_mover_a_picking', params: {
              'p_inventario_id': fila['id'],
              'p_cajas': ((fila['cajas'] as num?)?.toInt() ?? 0) > 0 ? (fila['cajas'] as num).toInt() : ((fila['cantidad_unidades'] as num?)?.toInt() ?? 1),
              'p_destino': destino, 'p_usuario': _usuarioRf()});
      final r = Map<String, dynamic>.from(res as Map);
      _notificar('Asignado a ${r['destino']}: ${r['cajas']} Cj (${r['unidades']} UN).', color: const Color(0xFF047857));
    } catch (e) {
      _notificar('No se asignó: ${_mensajeError(e)}', color: Colors.red);
    }
    await _buscarUbicacionesFefoPorSku(skuForzado: (fila['sku'] ?? '').toString());
  }

  void _reiniciarPasoAlmacenamiento({bool mantenerUbicacion = false}) {
    setState(() {
      _pasoAlmacenamiento = 1;
      _txtPutLpn.clear();
      _lineasLpnAlmacenamiento = [];
      _origenLpnAlmacenamiento = 'ANDEN_TRANSITO';
      _idsOrigenAlmacenamiento = [];
      if (!mantenerUbicacion) {
        _txtPutUbi.clear();
        _colorBordeUbiPutaway = const Color(0xFFCBD5E1);
        _msjUbiPutaway = 'Escanee o digite (Ej: C01N1)';
      }
    });
  }

  // ===================================================================
  // LÓGICA DE MOVIMIENTO A PICKING CON SUGERENCIA FEFO (VENCIMIENTO MÁS PRÓXIMO)
  // ===================================================================
  void _onChangedBusquedaSkuPicking(String valor) {
    _debounceSku?.cancel();
    _debounceSku = Timer(const Duration(milliseconds: 200), () async {
      final q = valor.trim().toUpperCase();
      if (q.length < 2) {
        if (mounted) setState(() => _sugerenciasSkuPicking = []);
        return;
      }
      try {
        final resMaestra = await supabase
            .from('maestra_sku')
            .select('sku, codigo_barras, descripcion, multiplo')
            .or('sku.ilike.%$q%,codigo_barras.ilike.%$q%,descripcion.ilike.%$q%')
            .limit(10);
        final List< Map<String, dynamic> > lista = [];
        final vistos = <String>{};
        for (final fila in resMaestra) {
          final skuM = (fila['sku'] ?? '').toString().toUpperCase();
          if (!vistos.add(skuM)) continue;   // una sola fila por SKU (la maestra tiene unidad y caja)
          lista.add({
            'sku': skuM,
            'descripcion': (fila['descripcion'] ?? '').toString().toUpperCase(),
            'multiplo': (fila['multiplo'] as num?)?.toInt() ?? 1,
            'termina_con': skuM.endsWith(q),
            'exacto': skuM == q || skuM == '$q-FA',
          });
        }
        lista.sort((a, b) {
          final aE = a['exacto'] == true ? 1 : 0;
          final bE = b['exacto'] == true ? 1 : 0;
          if (aE != bE) return bE.compareTo(aE);
          final aT = a['termina_con'] == true ? 1 : 0;
          final bT = b['termina_con'] == true ? 1 : 0;
          if (aT != bT) return bT.compareTo(aT);
          return a['sku'].toString().compareTo(b['sku'].toString());
        });
        if (mounted) {
          setState(() => _sugerenciasSkuPicking = lista.take(6).toList());
        }
      } catch (_) {}
    });
  }

  DateTime _parsearFechaVencimientoFefo(String? fechaRaw) {
    if (fechaRaw == null || fechaRaw.trim().isEmpty || fechaRaw == 'S/F') {
      return DateTime(2099, 12, 31);
    }
    
    // Intentar normalizar primero usando la función global
    final norm = normalizarFechaSql(fechaRaw) ?? fechaRaw.trim();
    
    // Intentar formato DD/MM/YYYY o DD-MM-YYYY
    final partes = norm.split(RegExp(r'[\/\-]'));
    if (partes.length == 3) {
      final p1 = int.tryParse(partes[0]) ?? 0;
      final p2 = int.tryParse(partes[1]) ?? 0;
      final p3 = int.tryParse(partes[2]) ?? 0;
      
      // Detectar si viene en formato YYYY-MM-DD o DD-MM-YYYY
      if (partes[0].length == 4) {
        final anio = p1;
        final mes = p2;
        final dia = p3;
        if (anio > 2000 && mes >= 1 && mes <= 12 && dia >= 1 && dia <= 31) {
          return DateTime(anio, mes, dia);
        }
      } else {
        final dia = p1;
        final mes = p2;
        int anio = p3;
        if (anio < 100) anio += 2000; // Por si viene en formato YY (ej: 28 -> 2028)
        if (anio > 2000 && mes >= 1 && mes <= 12 && dia >= 1 && dia <= 31) {
          return DateTime(anio, mes, dia);
        }
      }
    }

    // Respaldo con DateFormat estricto
    for (final fmt in [DateFormat('dd/MM/yyyy'), DateFormat('dd-MM-yyyy'), DateFormat('yyyy-MM-dd')]) {
      try {
        return fmt.parseStrict(norm);
      } catch (_) {}
    }

    return DateTime(2099, 12, 31);
  }

  Future<void> _buscarUbicacionesFefoPorSku({String? skuForzado}) async {
    var skuBuscar = (skuForzado ?? _txtSkuPicking.text).trim().toUpperCase();
    if (skuBuscar.isEmpty) {
      _notificar('Ingrese o escanee el SKU que necesita para Picking.', color: const Color(0xFFD97706));
      return;
    }

    setState(() {
      _buscandoFefo = true;
      _sugerenciasSkuPicking = [];
    });

    try {
      final infoSku = await _resolverSkuDesdeCodigoOGtin(skuBuscar);
      if (infoSku['encontrado'] == true && infoSku['sku'] != null) {
        skuBuscar = infoSku['sku'].toString().toUpperCase();
        _txtSkuPicking.text = skuBuscar;
      }

      final res = await supabase
          .from('bodega_inventario_ubicacion')
          .select()
          .eq('sku', skuBuscar);

      try {
        final fija = await rpcLectura('wms_picking_fijo_sku', {'p_bodega': bodegaActiva, 'p_sku': skuBuscar});
        _pickingFijoSku = (fija == null || fija.toString().trim().isEmpty) ? null : fija.toString().trim().toUpperCase();
      } catch (_) {
        _pickingFijoSku = null;
      }
      final conStock = (res as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((r) {
        if (!_perteneceABodegaActiva(r)) return false;
        final unid = (r['cantidad_unidades'] as num?)?.toInt() ?? 0;
        final cajas = (r['cajas'] as num?)?.toInt() ?? 0;
        return unid > 0 || cajas > 0;
      }).toList();
      // Lo que ya está en su picking no se vuelve a bajar: solo se informa.
      // Stock en OTRO picking (el anterior, ej. A-17-01 cuando ahora es ESTANTE-GIWI) sí se puede llevar al asignado.
      bool esPickingAnterior(Map r) {
        final u = (r['codigo_ubicacion'] ?? '').toString().trim().toUpperCase();
        return _pickingFijoSku != null && _esUbicacionPicking(u) && u != _pickingFijoSku;
      }
      // Picking en zona (ESTANTE-GIWI): cualquier otra ubicación es almacenamiento, aunque sea nivel 01
      final bool pickingEnZona = _pickingFijoSku != null && !RegExp(r'^[A-Z]-\d{2}-01$').hasMatch(_pickingFijoSku!);
      _stockPickingSku = conStock
          .where((r) => _esUbicacionPicking((r['codigo_ubicacion'] ?? '').toString()) && !esPickingAnterior(r))
          .toList()
        ..sort((a, b) => ((b['cantidad_unidades'] as num?) ?? 0).compareTo((a['cantidad_unidades'] as num?) ?? 0));
      final enPickingTxt = (_pickingFijoSku != null ? 'Picking asignado: $_pickingFijoSku. ' : 'Sin picking asignado. ') +
          (_stockPickingSku.isEmpty
          ? 'Sin stock en picking.'
          : 'En picking: ${_stockPickingSku.map((r) => '${r['codigo_ubicacion']} (${r['cantidad_unidades'] ?? 0} UN)').join(', ')}.');
      _stockZonaPickingSku = conStock.where((r) => (r['codigo_ubicacion'] ?? '').toString().toUpperCase() == 'ZONA-PICKING').toList();
      final disponibles = conStock.where((r) {
        final ubi = (r['codigo_ubicacion'] ?? '').toString().toUpperCase();
        // Origen = reserva o picking anterior: nunca su picking actual, merma ni la antigua ZONA-PICKING; lotes QA tampoco
        if (loteBloqueadoPorQa(r['lote']) || _esUbicacionMerma(ubi) || ubi == 'ZONA-PICKING') return false;
        if (esPickingAnterior(r)) {
          r['_picking_anterior'] = true;
          r['_zona'] = pickingEnZona;
          return true;
        }
        return !_esUbicacionPicking(ubi);
      }).toList();

      if (disponibles.isEmpty) {
        setState(() {
          _ubicacionesFefoPicking = [];
          _stockFefoSeleccionado = null;
          _mensajeEstadoFefo = 'No hay reserva para bajar del SKU $skuBuscar en $bodegaActiva. $enPickingTxt';
        });
        _notificar('Sin reserva para bajar ($skuBuscar). $enPickingTxt', color: const Color(0xFFDC2626));
        return;
      }

      disponibles.sort((a, b) {
        final dtA = _parsearFechaVencimientoFefo(a['fecha_vencimiento_cl']?.toString());
        final dtB = _parsearFechaVencimientoFefo(b['fecha_vencimiento_cl']?.toString());
        int cmp = dtA.compareTo(dtB);
        if (cmp != 0) return cmp;
        return (a['codigo_ubicacion'] ?? '').toString().compareTo((b['codigo_ubicacion'] ?? '').toString());
      });

      final sugerido = disponibles.first;
      final cajasDisp = (sugerido['cajas'] as num?)?.toInt() ?? 1;
      final venceSugerido = _parsearFechaVencimientoFefo(sugerido['fecha_vencimiento_cl']?.toString());
      if (venceSugerido.isBefore(DateTime.now())) {
        _notificar('ATENCIÓN: el lote sugerido (${sugerido['lote'] ?? 'S/L'}) está VENCIDO. Revise antes de mover a picking.', color: const Color(0xFFB45309));
      }

      setState(() {
        _ubicacionesFefoPicking = disponibles;
        _stockFefoSeleccionado = sugerido;
        _txtCajasMoverPicking.text = cajasDisp > 0 ? cajasDisp.toString() : '1';
        _txtUbiDestinoPicking.text = _destinoPickingPara(sugerido);
        final nAnt = disponibles.where((r) => r['_picking_anterior'] == true).length;
        _mensajeEstadoFefo = 'FEFO ($bodegaActiva): ${disponibles.length} ubicación(es) para bajar $skuBuscar'
            '${nAnt > 0 ? (pickingEnZona ? ' (su picking es solo $_pickingFijoSku: lo demás es almacenamiento)' : ' ($nAnt en su picking anterior: muévalo a $_pickingFijoSku)') : ''}. $enPickingTxt';
      });
    } catch (ex) {
      _notificar('Error consultando FEFO: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    } finally {
      if (mounted) setState(() => _buscandoFefo = false);
    }
  }

  Future<void> _ejecutarMovimientoAPicking() async {
    if (_moviendoAPicking) return;
    setState(() => _moviendoAPicking = true);
    try {
      await _ejecutarMovimientoAPickingInterno();
    } finally {
      if (mounted) setState(() => _moviendoAPicking = false);
    }
  }

  Future<void> _ejecutarMovimientoAPickingInterno() async {
    final origenItem = _stockFefoSeleccionado;
    if (origenItem == null) {
      _notificar('Primero busque y seleccione una ubicación de origen.', color: const Color(0xFFD97706));
      return;
    }

    final cajasMover = int.tryParse(_txtCajasMoverPicking.text.trim()) ?? 0;
    if (cajasMover <= 0) {
      _notificar('Ingrese una cantidad de cajas mayor a 0.', color: const Color(0xFFD97706));
      return;
    }

    // B2501 / B25-01 / B 25 01 -> B-25-01
    final String ubiDestino = _normalizarRackOCodigo(_txtUbiDestinoPicking.text);
    if (ubiDestino != _txtUbiDestinoPicking.text.trim().toUpperCase()) setState(() => _txtUbiDestinoPicking.text = ubiDestino);
    if (_pickingFijoSku != null && _esUbicacionPicking(ubiDestino) && ubiDestino != _pickingFijoSku) {
      final seguir = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ubicación distinta', style: TextStyle(fontWeight: FontWeight.bold)),
          content: Text('El picking de este producto es $_pickingFijoSku. ¿Bajarlo igual a $ubiDestino?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('USAR $_pickingFijoSku')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text('SÍ, A $ubiDestino')),
          ],
        ),
      );
      if (seguir != true) {
        setState(() => _txtUbiDestinoPicking.text = _pickingFijoSku!);
        return;
      }
    }
    if (!_esUbicacionPicking(ubiDestino)) {
      _notificar(ubiDestino.isEmpty
          ? 'Escanee la ubicación de picking de destino (nivel 01, ej. H-02-01).'
          : '$ubiDestino no es picking. El picking es el nivel 01 de los racks (ej. H-02-01).',
          color: const Color(0xFFD97706));
      return;
    }

    // Pallet con varios lotes/vencimientos: si se baja completo, se baja TODO el LPN (no solo un lote)
    final lotesLpn = _lotesDelLpn(origenItem);
    final cajasFila = (origenItem['cajas'] as num?)?.toInt() ?? 0;
    if (lotesLpn.length > 1 && cajasMover >= cajasFila) {
      final opcion = await _preguntarLpnCompleto(origenItem, lotesLpn);
      if (opcion == null) return;
      if (opcion == 'LPN') {
        await _moverLpnCompletoAPicking(origenItem, ubiDestino);
        return;
      }
    }

    try {
      // El servidor relee y bloquea la fila de origen, valida QA/destino/cantidades y escribe el kardex
      final dynamic res = await supabase.rpc('wms_mover_a_picking', params: {
        'p_inventario_id': origenItem['id'],
        'p_cajas': cajasMover,
        'p_destino': ubiDestino,
        'p_usuario': _usuarioRf(),
      });
      final r = Map<String, dynamic>.from(res as Map);
      _notificar(
        'Movimiento a Picking exitoso: ${r['cajas']} Cj (${r['unidades']} UN) de ${r['origen']} a ${r['destino']}.',
        color: const Color(0xFF047857),
      );
    } catch (ex) {
      _notificar('No se movió a picking: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    }
    await _buscarUbicacionesFefoPorSku(skuForzado: (origenItem['sku'] ?? '').toString());
  }

  /// Filas (lotes/vencimientos) del mismo LPN en la misma ubicación de origen.
  List<Map<String, dynamic>> _lotesDelLpn(Map item) {
    final lpn = (item['lpn'] ?? '').toString().trim().toUpperCase();
    if (lpn.isEmpty || lpn == 'S/LPN') return [Map<String, dynamic>.from(item)];
    return _ubicacionesFefoPicking
        .where((r) => (r['lpn'] ?? '').toString().trim().toUpperCase() == lpn && r['codigo_ubicacion'] == item['codigo_ubicacion'])
        .toList();
  }

  String _resumenLotesLpn(List<Map<String, dynamic>> lotes) => lotes
      .map((r) => '${r['lote'] ?? 'S/L'} · ${normalizarFechaSql(r['fecha_vencimiento_cl']?.toString()) ?? 'S/F'} · ${r['cajas'] ?? 0} Cj (${r['cantidad_unidades'] ?? 0} UN)')
      .join('\n');

  Future<String?> _preguntarLpnCompleto(Map origen, List<Map<String, dynamic>> lotes) {
    final totalCj = lotes.fold<int>(0, (a, r) => a + ((r['cajas'] as num?)?.toInt() ?? 0));
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('LPN ${origen['lpn']} con ${lotes.length} lotes', style: const TextStyle(fontWeight: FontWeight.bold)),
        content: Text('Este pallet tiene más de un lote/vencimiento:\n\n${_resumenLotesLpn(lotes)}\n\n'
            'Si está bajando el pallet completo, se mueve TODO el LPN ($totalCj Cj) a picking.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCELAR')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'LOTE'), child: Text('SOLO LOTE ${origen['lote'] ?? 'S/L'}')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D9488), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, 'LPN'),
            child: const Text('BAJAR LPN COMPLETO'),
          ),
        ],
      ),
    );
  }

  /// Baja a picking el LPN completo (todos sus lotes) en una sola transacción del servidor.
  Future<void> _moverLpnCompletoAPicking(Map origenItem, String ubiDestino) async {
    try {
      final dynamic res = await supabase.rpc('wms_mover_lpn_a_picking', params: {
        'p_inventario_id': origenItem['id'],
        'p_destino': ubiDestino,
        'p_usuario': _usuarioRf(),
      });
      final r = Map<String, dynamic>.from(res as Map);
      _notificar(
        'LPN ${r['lpn']} completo a picking: ${r['lineas']} lote(s), ${r['cajas']} Cj (${r['unidades']} UN) de ${r['origen']} a ${r['destino']}.',
        color: const Color(0xFF047857),
      );
    } catch (ex) {
      _notificar('No se movió el LPN: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    }
    await _buscarUbicacionesFefoPorSku(skuForzado: (origenItem['sku'] ?? '').toString());
  }

  Widget _construirListaSugerenciasSku(List< Map<String, dynamic> > sugerencias, {required bool esRecepcion}) {
    if (sugerencias.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF93C5FD), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: const BoxDecoration(
              color: Color(0xFFDBEAFE),
              borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
            ),
            child: const Text('COINCIDENCIAS RÁPIDAS DE SKU (TOQUE PARA SELECCIONAR):', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A))),
          ),
          ...sugerencias.map((sug) {
            final skuStr = sug['sku'].toString();
            final enAsn = sug['en_asn'] == true;
            return InkWell(
              onTap: () => _seleccionarSugerenciaSku(sug, esRecepcion: esRecepcion),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1))),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(skuStr, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF0F172A))),
                              const SizedBox(width: 6),
                              if (enAsn)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(color: const Color(0xFFD1FAE5), borderRadius: BorderRadius.circular(4)),
                                  child: Text('ASN (${sug['cajas_asn']} CJ)', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Color(0xFF065F46))),
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text('${sug['descripcion']} (Múltiplo x${sug['multiplo']})', style: const TextStyle(fontSize: 11, color: Color(0xFF475569)), maxLines: 1, overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                    const Icon(Icons.touch_app_rounded, color: Color(0xFF1D4ED8), size: 20),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
