// ignore_for_file: invalid_use_of_protected_member
// Módulo 8: packing por bultos / pallet.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfPacking on _TerminalRfScreenState {
  int _esperadoPacking(Map l) => (l['esperado'] as num?)?.toInt() ?? 0;

  double _pesoEsperadoPackingKg() {
    double total = 0;
    for (final raw in _lineasAuditoriaPacking) {
      final l = raw as Map;
      total += _esperadoPacking(l) * ((l['peso_unit_kg'] as num?)?.toDouble() ?? 0);
    }
    return total;
  }

  bool _lineasSinPeso() => _lineasAuditoriaPacking.any((raw) {
        final l = raw as Map;
        return _esperadoPacking(l) > 0 && ((l['peso_unit_kg'] as num?)?.toDouble() ?? 0) <= 0;
      });

  /// "L1 / 22-05-2028 [Rack: B-01] (5 UN) | L2 / S/F (3 UN)" -> [{lote, venc, unidades}]
  List<Map<String, dynamic>> _parsearLotesPickeados(String raw) {
    final salida = <Map<String, dynamic>>[];
    for (final bloque in raw.split('|')) {
      final b = bloque.replaceAll(RegExp(r'^\s*\[[^\]]*\]\s*'), '').trim();
      if (b.isEmpty) continue;
      final mUn = RegExp(r'\((\d+)\s*UN\)').allMatches(b).toList();
      final unidades = mUn.isEmpty ? 0 : int.parse(mUn.last.group(1)!);
      final cabeza = b.split('(').first.split('[Rack:').first.trim();
      // El separador es " / " (hay lotes con barra: EBA2362/24 / 31/10/2027)
      final partes = cabeza.contains(' / ') ? cabeza.split(' / ') : cabeza.split('/');
      final lote = partes.first.trim().isEmpty ? 'S/L' : partes.first.trim().toUpperCase();
      String venc = partes.length > 1 ? partes.sublist(1).join(' / ').trim() : '';
      venc = (venc.isEmpty || venc.toUpperCase() == 'S/F') ? 'S/F' : (normalizarFechaSql(venc) ?? venc);
      salida.add({'lote': lote, 'venc': venc, 'unidades': unidades});
    }
    return salida;
  }

  void _generarLpnConsolidadoAuto() {
    final sufijo = DateFormat('yyMMdd-HHmmss').format(DateTime.now());
    setState(() {
      _txtLpnConsolidadoPack.text = 'LPN-PK-$sufijo';
    });
  }

  Future<void> _cargarOrdenesDeMesa(String mesa) async {
    setState(() {
      _cargandoMesa = true;
      _mesaPackingActiva = mesa;
      _ordenesEnMesa = [];
    });
    try {
      final res = await rpcLectura('wms_ordenes_en_mesa', {'p_bodega': bodegaActiva, 'p_mesa': mesa});
      final lista = List<Map<String, dynamic>>.from((res as List).map((e) => Map<String, dynamic>.from(e as Map)));
      if (!mounted) return;
      setState(() => _ordenesEnMesa = lista);
      if (lista.isEmpty) {
        _notificar('No hay pedidos esperando en $mesa.', color: Colors.orange);
      } else if (lista.length == 1) {
        // Un solo pedido en la mesa: se abre directo
        _txtBuscarOvPacking.text = (lista.first['numero_ov'] ?? '').toString();
        await _buscarOrdenParaPackingPorTexto();
      }
    } catch (e) {
      _notificar('No se pudo leer la mesa: ${_mensajeError(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _cargandoMesa = false);
    }
  }

  Future<void> _escanearMesaParaPacking() async {
    final mesa = await _pedirMesaPacking(titulo: '¿Qué mesa va a procesar?');
    if (mesa != null) await _cargarOrdenesDeMesa(mesa);
  }

  Future _buscarOrdenParaPackingPorTexto() async {
    final q = _txtBuscarOvPacking.text.trim().toUpperCase().replaceAll('OV ', '').trim();
    if (q.isEmpty) {
      _notificar('Escriba el número de la OV / OT para iniciar el Packing.', color: Colors.orange);
      return;
    }
    setState(() {
      _cargandoAuditoriaPack = true;
      _lineasAuditoriaPacking = [];
      _lpnConsolidadoMapa.clear();
      _palletsPackingCerrados.clear();
      _txtLpnConsolidadoPack.clear();
      _pasoPackingLpn = 0;
      _packingDraftId = null;
    });
    try {
      final sinFa = q.replaceAll('-FA', '').trim();
      final res = await supabase
          .from('netsuite_ordenes_venta')
          .select()
          .or('numero_ov.ilike.%$sinFa%,numero_ov.eq.$q')
          .order('id', ascending: false)
          .limit(5);
      final List lista = (res as List)
          .map((e) => Map.from(e as Map))
          .where((r) => _perteneceABodegaActiva(r))
          .toList();
      if (lista.isEmpty) {
        _notificar('No se encontró la orden $q en $bodegaActiva.', color: Colors.red);
        setState(() => _cargandoAuditoriaPack = false);
        return;
      }
      // Preferir coincidencia exacta (133409 no debe abrir 1133409-FA)
      lista.sort((a, b) {
        final ea = ((a as Map)['numero_ov'] ?? '').toString().toUpperCase().replaceAll('-FA', '') == sinFa ? 0 : 1;
        final eb = ((b as Map)['numero_ov'] ?? '').toString().toUpperCase().replaceAll('-FA', '') == sinFa ? 0 : 1;
        return ea.compareTo(eb);
      });
      final ov = Map.from(lista.first as Map);
      final numOv = (ov['numero_ov'] ?? '').toString().toUpperCase();
      final estado = (ov['estado_ns'] ?? ov['estado'] ?? '').toString().toUpperCase();
      const yaEmpacada = {'PENDIENTE_FACTURACION', 'FACTURADO', 'DESPACHADO', 'EN_TRANSITO_CCP',
        'RECEPCION_CCP_EN_PROCESO', 'RECIBIDO_CCP', 'RECIBIDO_CCP_CON_DIFERENCIAS', 'ANULADO', 'CERRADO'};
      if (yaEmpacada.contains(estado)) {
        _notificar('La orden $numOv ya está en $estado: no requiere packing.', color: Colors.orange);
        setState(() => _cargandoAuditoriaPack = false);
        return;
      }
      if (estado != 'PENDIENTE_PACKING' && estado != 'PACKING_EN_PROCESO') {
        // Picking hecho en el celular pero el estado no cambió en Supabase (versión anterior de la app)
        final det = await supabase.from('netsuite_detalle_ov')
            .select('id, cantidad_pickeada, lotes_pickeados').eq('orden_id', ov['id']);
        final pickeadas = (det as List).fold<int>(0, (a, d) => a + (((d as Map)['cantidad_pickeada'] as num?)?.toInt() ?? 0));
        if (pickeadas == 0) {
          _notificar('La orden $numOv aún no tiene unidades pickeadas ($estado).', color: Colors.red);
          setState(() => _cargandoAuditoriaPack = false);
          return;
        }
        if (!mounted) return;
        final cerrar = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Picking sin cerrar en el sistema', style: TextStyle(fontWeight: FontWeight.bold)),
            content: Text('$numOv tiene $pickeadas UN pickeadas pero sigue en ${estado.isEmpty ? 'PENDIENTE' : estado}.\n\n'
                '¿Cerrar el picking con lo registrado y continuar al packing?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CERRAR PICKING Y SEGUIR')),
            ],
          ),
        );
        if (cerrar != true) {
          setState(() => _cargandoAuditoriaPack = false);
          return;
        }
        try {
          await supabase.rpc('wms_cerrar_picking', params: {
            'p_orden_id': ov['id'],
            'p_lineas': det.map((d) => {
                  'id': (d as Map)['id'],
                  'cantidad_pickeada': d['cantidad_pickeada'] ?? 0,
                  'lotes_pickeados': d['lotes_pickeados'] ?? '',
                }).toList(),
            'p_usuario': _usuarioRf(),
          });
          ov['estado_ns'] = 'PENDIENTE_PACKING';
        } catch (e) {
          _notificar('No se pudo cerrar el picking: ${_mensajeError(e)}', color: Colors.red);
          setState(() => _cargandoAuditoriaPack = false);
          return;
        }
      }
      _ovPackingCabeceraActiva = ov;
      final mesaOv = (ov['mesa_packing'] ?? '').toString();
      if (_mesaPackingActiva != null && mesaOv.isNotEmpty && mesaOv != _mesaPackingActiva) {
        _notificar('Ojo: $numOv figura en $mesaOv, no en $_mesaPackingActiva.', color: Colors.orange);
      }
      _packingEsTraslado = numOv.startsWith('OT-');
      _verificadoBultos.clear();
      _lotesVerificadosBultos.clear();
      _cacheLotesSistemaPacking.clear();
      _motivoFaltantePack = null;
      _txtPesoRealPack.clear();
      _txtCantidadBultosPack.clear();
      _tipoEmpaquePack = _packingEsTraslado ? 'PALLET' : 'CAJA';
      final cli = (ov['cliente_nombre'] ?? '').toString().toUpperCase();
      _txtComunaDespachoPack.text = (cli.contains('CONCEPCION') || _packingEsTraslado) ? 'CONCEPCIÓN' : 'SANTIAGO';
      await _cargarOrdenParaAuditoriaPacking(ov['id'].toString());
      if (mounted && _lineasAuditoriaPacking.isNotEmpty) {
        setState(() { _pasoPackingLpn = _packingEsTraslado ? 1 : 3; _txtLpnConsolidadoPack.clear(); });
      }
    } catch (e) {
      _notificar('Error buscando orden: ${_mensajeError(e)}', color: Colors.red);
      setState(() => _cargandoAuditoriaPack = false);
    }
  }

  String _extraerLpnPersistido(Map<String, dynamic> item) {
    final directo = (item['lpn_pallet'] ?? item['lpn_consolidado'] ?? '').toString().trim().toUpperCase();
    if (directo.isNotEmpty) return directo;
    final trazabilidad = (item['lotes'] ?? '').toString();
    final coincidencia = RegExp(r'\[([^\]|]+)').firstMatch(trazabilidad);
    return coincidencia?.group(1)?.trim().toUpperCase() ?? '';
  }

  List<Map<String, dynamic>> _serializarPalletsPacking(String estado) {
    final salida = <Map<String, dynamic>>[];
    for (final entry in _palletsPackingCerrados.entries) {
      for (final raw in entry.value) {
        salida.add({
          ...Map<String, dynamic>.from(raw),
          'lpn_pallet': entry.key,
          'lpn_consolidado': entry.key,
          '_estado_packing': estado,
          '_pallet_cerrado': true,
        });
      }
    }
    return salida;
  }

  Future<bool> _guardarPalletsPackingEnSupabase(String estado) async {
    final ov = _ovPackingCabeceraActiva;
    if (ov == null || ov['id'] == null) return false;
    final detalle = _serializarPalletsPacking(estado);
    if (detalle.isEmpty) return false;
    final payload = <String, dynamic>{
      'orden_id': ov['id'],
      'numero_ov': (ov['numero_ov'] ?? _txtBuscarOvPacking.text).toString().toUpperCase(),
      'cliente_nombre': (ov['cliente_nombre'] ?? 'CLIENTE').toString(),
      'usuario_picking': (usuarioActivo?['nombre_completo'] ?? usuarioActivo?['usuario'] ?? 'PACKING_RF').toString().toUpperCase(),
      'detalle_json': detalle,
      'fecha_emision': DateTime.now().toUtc().toIso8601String(),
      'bodega': bodegaActiva,
    };
    try {
      if (mounted) setState(() => _sincronizandoPacking = true);
      dynamic respuesta;
      if (_packingDraftId != null) {
        respuesta = await supabase.from('wms_packing_lists_fa').update(payload).eq('id', _packingDraftId!).select('id').maybeSingle();
      } else {
        respuesta = await supabase.from('wms_packing_lists_fa').insert(payload).select('id').single();
      }
      final id = (respuesta?['id'] as num?)?.toInt();
      if (id != null) _packingDraftId = id;
      return _packingDraftId != null;
    } catch (e) {
      _notificar('No se pudo guardar el pallet en Supabase: ${_mensajeError(e)}', color: Colors.red);
      return false;
    } finally {
      if (mounted) setState(() => _sincronizandoPacking = false);
    }
  }

  Future<void> _restaurarPalletsPackingDesdeSupabase(int ordenId, String numeroOv) async {
    try {
      final raw = await supabase
          .from('wms_packing_lists_fa')
          .select('id, orden_id, numero_ov, detalle_json, fecha_emision')
          .or('orden_id.eq.$ordenId,numero_ov.eq.$numeroOv')
          .order('id', ascending: false)
          .limit(10);
      final filas = raw as List;
      if (filas.isEmpty) return;

      final porLpn = <String, List<Map<String, dynamic>>>{};
      int? idBorrador;
      for (final rawFila in filas) {
        final fila = Map<String, dynamic>.from(rawFila as Map);
        dynamic contenido = fila['detalle_json'];
        if (contenido is String) contenido = jsonDecode(contenido);
        if (contenido is! List) continue;
        bool filaAporta = false;
        for (final rawItem in contenido.whereType<Map>()) {
          final item = Map<String, dynamic>.from(rawItem);
          final lpn = _extraerLpnPersistido(item);
          if (lpn.isEmpty) continue;
          // Evita duplicar una misma línea si existen registros históricos repetidos.
          final idDetalle = (item['id_detalle'] ?? item['sku'] ?? '').toString();
          final lote = (item['lote'] ?? 'S/L').toString();
          final clave = '$idDetalle|$lote|${item['unidades_totales'] ?? item['pickeado'] ?? 0}';
          final lista = porLpn.putIfAbsent(lpn, () => []);
          if (!lista.any((x) => '${x['id_detalle'] ?? x['sku']}|${x['lote'] ?? 'S/L'}|${x['unidades_totales'] ?? x['pickeado'] ?? 0}' == clave)) {
            item['lpn_pallet'] = lpn;
            item['lpn_consolidado'] = lpn;
            item['unidades_totales'] = (item['unidades_totales'] as num?)?.toInt() ?? (item['pickeado'] as num?)?.toInt() ?? 0;
            lista.add(item);
            filaAporta = true;
          }
        }
        if (filaAporta && idBorrador == null) idBorrador = (fila['id'] as num?)?.toInt();
      }
      // Solo los traslados (PALLETS) retoman pallets guardados; una OV por bultos parte limpia
      if (porLpn.isEmpty || !mounted || !_packingEsTraslado) return;
      setState(() {
        _packingDraftId = idBorrador;
        _palletsPackingCerrados
          ..clear()
          ..addAll(porLpn);
        _lpnConsolidadoMapa.clear();
        _txtLpnConsolidadoPack.clear();
        _pasoPackingLpn = 1;
      });
      _notificar('Packing recuperado: ${porLpn.length} LPN cargados desde Supabase.', color: const Color(0xFF047857));
    } catch (e) {
      _notificar('No se pudieron recuperar los LPN guardados: ${_mensajeError(e)}', color: Colors.orange);
    }
  }

  Future _cargarOrdenParaAuditoriaPacking(String? key) async {
    if (key == null || key == 'SIN_OV') {
      setState(() => _cargandoAuditoriaPack = false);
      return;
    }
    setState(() {
      _ovPackingAuditKey = key;
      _lineasAuditoriaPacking = [];
      _lpnConsolidadoMapa.clear();
      _palletsPackingCerrados.clear();
      _cargandoAuditoriaPack = true;
    });

    try {
      final idNum = int.tryParse(key) ?? 0;
      final resDet = await supabase.from('netsuite_detalle_ov').select().eq('orden_id', idNum);
      final resMaestra = await _leerMaestraPorSkus(
        (resDet as List).map((d) => skuBase((d as Map)['sku'])).where((x) => x.isNotEmpty).toSet().toList(),
      );

      final List listaTemp = [];

      for (final det in resDet) {
        final skuOv = (det['sku'] ?? '').toString().trim().toUpperCase();
        final skuLimpio = skuBase(skuOv);

        // Coincidencia EXACTA (antes "contains" con un SKU vacío en maestra coincidía con todo)
        final matchesM = resMaestra.where((m) => skuBase(m['sku']) == skuLimpio).toList();

        String descProd = (det['descripcion'] ?? 'ARTÍCULO ($skuOv)').toString().toUpperCase();
        String marcaProd = 'ESTANDAR';
        int multEmpaque = 1;
        final List barcodes = [];

        if (matchesM.isNotEmpty) {
          // Un SKU puede tener varias filas en maestra_sku: unidad, display y caja.
          // Para convertir el Excel de Concepción (que viene en UN) a cajas,
          // Packing debe usar el mayor múltiplo válido del SKU, no la primera fila.
          final matchesOrdenados = List<Map>.from(matchesM.map((e) => Map.from(e as Map)))
            ..sort((a, b) {
              final ma = (a['multiplo'] as num?)?.toInt() ?? 1;
              final mb = (b['multiplo'] as num?)?.toInt() ?? 1;
              return mb.compareTo(ma);
            });
          final mCaja = matchesOrdenados.first;
          if ((mCaja['descripcion'] ?? '').toString().trim().isNotEmpty) {
            descProd = mCaja['descripcion'].toString().toUpperCase();
          }
          marcaProd = (mCaja['marca'] ?? 'ESTANDAR').toString().toUpperCase();
          multEmpaque = (mCaja['multiplo'] as num?)?.toInt() ?? 1;
          if (multEmpaque < 1) multEmpaque = 1;
          for (final m in matchesOrdenados) {
            final codigo = (m['codigo_barras'] ?? '').toString().toUpperCase();
            if (codigo.isNotEmpty && !barcodes.contains(codigo)) barcodes.add(codigo);
          }
        }

        final int solicitado = (det['cantidad_pedida'] as num?)?.toInt() ?? 0;
        final int pickeadoPrevio = (det['cantidad_pickeada'] as num?)?.toInt() ?? 0;
        // Peso por unidad: fila de unidad de la maestra o peso de la caja / múltiplo
        double pesoUnitKg = 0;
        final filasPeso = matchesM.map((e) => Map.from(e as Map)).toList()
          ..sort((a, b) => ((a['multiplo'] as num?)?.toInt() ?? 1).compareTo((b['multiplo'] as num?)?.toInt() ?? 1));
        // En la maestra, peso_gr corresponde a la unidad de medida de la fila (unidad o caja master);
        // peso_kg muchas veces trae el peso de la caja aunque la fila sea UNIDAD, por eso se usa solo si falta peso_gr.
        for (final m in filasPeso) {
          final gr = (m['peso_gr'] as num?)?.toDouble() ?? 0;
          final kg = gr > 0 ? gr / 1000 : ((m['peso_kg'] as num?)?.toDouble() ?? 0);
          if (kg > 0) {
            final mm = (m['multiplo'] as num?)?.toInt() ?? 1;
            pesoUnitKg = kg / (mm < 1 ? 1 : mm);
            break;
          }
        }
        final String rawLotes = (det['lotes_pickeados'] ?? '').toString().trim();

        String loteInicial = 'S/L';
        String vencInicial = '';
        if (rawLotes.isNotEmpty) {
          final primerBloque = rawLotes.split('|').first.split('(').first.split('[Rack:').first.trim();
          if (primerBloque.contains('/')) {
            final partes = primerBloque.contains(' / ') ? primerBloque.split(' / ') : primerBloque.split('/');
            loteInicial = partes.first.trim().toUpperCase();
            vencInicial = normalizarFechaSql(partes.last.trim()) ?? partes.last.trim();
          } else {
            loteInicial = primerBloque.toUpperCase();
          }
        }

        listaTemp.add({
          'id_detalle': det['id'],
          'sku': skuLimpio,
          'marca': marcaProd,
          'descripcion': descProd,
          'multiplo': multEmpaque < 1 ? 1 : multEmpaque,
          'barcodes': barcodes,
          'solicitado': solicitado,
          'pickeado_rf': pickeadoPrevio,
          // Packing revisa lo PICKEADO (antes exigía lo pedido y con quiebre nunca se podía cerrar)
          'esperado': pickeadoPrevio,
          'peso_unit_kg': pesoUnitKg,
          'lotes_pick': _parsearLotesPickeados(rawLotes),
          'auditado_unid': pickeadoPrevio > 0 ? pickeadoPrevio : solicitado,
          'lote_auditado': loteInicial,
          'venc_auditado': vencInicial,
          'consolidado_en_lpn': false,
        });
      }

      _ordenarLineasPorMarcaYSku(listaTemp);

      if (mounted) {
        setState(() => _lineasAuditoriaPacking = listaTemp);
      }
      final numeroOvCarga = (_ovPackingCabeceraActiva?['numero_ov'] ?? _txtBuscarOvPacking.text).toString().toUpperCase();
      await _restaurarPalletsPackingDesdeSupabase(idNum, numeroOvCarga);
    } catch (e) {
      _notificar('Error cargando orden para Packing: ${_mensajeError(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _cargandoAuditoriaPack = false);
    }
  }

  int _cantidadSkuYaDistribuidaEnPallets(int idDetalle) {
    int total = 0;
    for (final entry in _palletsPackingCerrados.entries) {
      for (final item in entry.value) {
        final idItem = (item['id_detalle'] as num?)?.toInt() ?? 0;
        if (idItem == idDetalle) {
          total += (item['unidades_totales'] as num?)?.toInt() ?? 0;
        }
      }
    }
    for (final raw in _lpnConsolidadoMapa.values) {
      final item = raw as Map;
      final idItem = (item['id_detalle'] as num?)?.toInt() ?? 0;
      if (idItem == idDetalle) {
        total += (item['unidades_totales'] as num?)?.toInt() ?? 0;
      }
    }
    return total;
  }

  int _saldoUnidadesPacking() {
    int total = 0;
    for (final raw in _lineasAuditoriaPacking) {
      final l = raw as Map;
      final id = (l['id_detalle'] as num?)?.toInt() ?? 0;
      final esperado = _esperadoPacking(l);
      final hecho = _packingEsTraslado ? _cantidadSkuYaDistribuidaEnPallets(id) : (_verificadoBultos[id] ?? 0);
      total += (esperado - hecho).clamp(0, esperado);
    }
    return total;
  }

  int _skusPendientesPacking() => _lineasAuditoriaPacking.where((raw) {
    final l = raw as Map;
    final id = (l['id_detalle'] as num?)?.toInt() ?? 0;
    final hecho = _packingEsTraslado ? _cantidadSkuYaDistribuidaEnPallets(id) : (_verificadoBultos[id] ?? 0);
    return hecho < _esperadoPacking(l);
  }).length;

  void _iniciarPalletPacking() {
    final lpn = _txtLpnConsolidadoPack.text.trim().toUpperCase();
    if (lpn.isEmpty) {
      _notificar('Ingrese, escanee o genere un LPN.', color: Colors.orange);
      return;
    }
    if (_palletsPackingCerrados.containsKey(lpn)) {
      _notificar('El LPN $lpn ya fue usado en esta orden.', color: Colors.red);
      return;
    }
    setState(() { _txtLpnConsolidadoPack.text = lpn; _lpnConsolidadoMapa.clear(); _pasoPackingLpn = 2; });
  }

  void _cambiarOrdenPacking() {
    setState(() {
      _pasoPackingLpn = 0; _ovPackingAuditKey = 'SIN_OV'; _ovPackingCabeceraActiva = null;
      _lineasAuditoriaPacking.clear(); _lpnConsolidadoMapa.clear(); _palletsPackingCerrados.clear();
      _verificadoBultos.clear(); _lotesVerificadosBultos.clear(); _motivoFaltantePack = null; _txtPesoRealPack.clear(); _txtCantidadBultosPack.clear(); _packingDraftId = null;
      _txtBuscarOvPacking.clear(); _txtLpnConsolidadoPack.clear(); _txtScanAuditoriaPack.clear();
    });
  }

  Future<List<Map<String, dynamic>>> _cargarLotesDisponiblesPacking(String sku) async {
    final String skuRaiz = sku.trim().toUpperCase().split('-').first;
    final Map<String, Map<String, dynamic>> agrupado = {};

    void agregarOpcion({
      required String lote,
      String? vencimiento,
      int stock = 0,
      String origen = 'INVENTARIO',
    }) {
      final loteLimpio = lote.trim().isEmpty ? 'S/L' : lote.trim().toUpperCase();
      final vencNorm = normalizarFechaSql(vencimiento)?.replaceAll('-', '/') ?? 'S/F';
      final key = '$loteLimpio|$vencNorm';
      final actual = agrupado[key];
      if (actual == null) {
        agrupado[key] = {
          'key': key,
          'lote': loteLimpio,
          'vencimiento': vencNorm,
          'stock': stock,
          'origen': origen,
        };
      } else {
        actual['stock'] = ((actual['stock'] as num?)?.toInt() ?? 0) + stock;
      }
    }

    try {
      final resInv = await supabase
          .from('bodega_inventario_ubicacion')
          .select('lote, fecha_vencimiento_cl, cantidad_unidades, bodega, codigo_ubicacion')
          .ilike('sku', '$skuRaiz%');
      for (final raw in (resInv as List)) {
        final fila = raw as Map;
        if (!_perteneceABodegaActiva(fila)) continue;
        final ubicacion = (fila['codigo_ubicacion'] ?? '').toString().toUpperCase();
        if (ubicacion == 'ZONA-MERMA') continue;
        final stock = (fila['cantidad_unidades'] as num?)?.toInt() ?? 0;
        if (stock <= 0) continue;
        agregarOpcion(
          lote: (fila['lote'] ?? 'S/L').toString().split('|QA:').first,
          vencimiento: fila['fecha_vencimiento_cl']?.toString(),
          stock: stock,
          origen: ubicacion.isEmpty ? 'INVENTARIO' : ubicacion,
        );
      }
    } catch (_) {}

    try {
      final resRec = await supabase
          .from('registro_recepcion')
          .select('lote, fecha_vencimiento_cl, unidades_totales, bodega')
          .ilike('sku', '$skuRaiz%');
      for (final raw in (resRec as List)) {
        final fila = raw as Map;
        if (!_perteneceABodegaActiva(fila)) continue;
        agregarOpcion(
          lote: (fila['lote'] ?? 'S/L').toString().split('|QA:').first,
          vencimiento: fila['fecha_vencimiento_cl']?.toString(),
          stock: (fila['unidades_totales'] as num?)?.toInt() ?? 0,
          origen: 'RECEPCIÓN',
        );
      }
    } catch (_) {}

    final opciones = agrupado.values.toList();
    DateTime fechaOrden(Map<String, dynamic> item) {
      final raw = (item['vencimiento'] ?? 'S/F').toString();
      if (raw == 'S/F') return DateTime(2099, 12, 31);
      final norm = normalizarFechaSql(raw);
      if (norm == null) return DateTime(2099, 12, 31);
      try {
        return DateFormat('dd-MM-yyyy').parseStrict(norm);
      } catch (_) {
        return DateTime(2099, 12, 31);
      }
    }
    opciones.sort((a, b) {
      final cmp = fechaOrden(a).compareTo(fechaOrden(b));
      if (cmp != 0) return cmp;
      return (b['stock'] as int).compareTo(a['stock'] as int);
    });
    return opciones;
  }

  /// Foto de la fecha impresa en la caja -> lote y vencimiento (misma Visión IA de recepción).
  /// OT (guardarSinLectura): foto más liviana, se empieza a subir al tiro en segundo plano y la lectura
  /// de la IA espera como máximo 6 s (si no alcanza, la foto queda igual y se elige el lote a mano).
  Future<Map<String, String>?> _leerLoteVencConFoto({bool guardarSinLectura = false}) async {
    String b64 = '';
    String ruta = '';
    try {
      final foto = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: guardarSinLectura ? 70 : 85,
          maxWidth: guardarSinLectura ? 1280 : 1600);
      if (foto == null) return null;
      _notificar('Leyendo la fecha de la foto...', color: const Color(0xFF1D4ED8));
      final bytes = await foto.readAsBytes();
      b64 = base64Encode(bytes);
      if (guardarSinLectura) ruta = _iniciarSubidaFotoOt(bytes);
      final sesion = await asegurarSesionSupabase();
      final invocacion = supabase.functions.invoke(
        kGeminiEdgeFunction,
        headers: {if (sesion != null) 'Authorization': 'Bearer ${sesion.accessToken}'},
        body: {'image_base64': b64, 'mime_type': 'image/jpeg'},
      );
      final resp = guardarSinLectura ? await invocacion.timeout(const Duration(seconds: 6)) : await invocacion;
      final Map<String, dynamic> body = resp.data is Map
          ? Map<String, dynamic>.from(resp.data as Map)
          : Map<String, dynamic>.from(jsonDecode(resp.data.toString()) as Map);
      if (body['ok'] != true || body['data'] is! Map) throw Exception(body['error'] ?? 'respuesta inválida');
      final d = Map<String, dynamic>.from(body['data'] as Map);
      final lote = (d['lote'] ?? '').toString().trim().toUpperCase();
      final venc = normalizarFechaSql((d['vencimiento_yyyy_mm_dd'] ?? d['vencimiento'] ?? '').toString().trim()) ?? '';
      if (lote.isEmpty && venc.isEmpty) {
        if (guardarSinLectura) return {'lote': '', 'venc': '', 'b64': b64, 'ruta': ruta};
        _notificar('No se leyó ninguna fecha. Acerque la cámara a la fecha impresa y vuelva a intentar.', color: Colors.orange);
        return null;
      }
      return {'lote': lote, 'venc': venc, 'b64': b64, if (ruta.isNotEmpty) 'ruta': ruta};
    } catch (e) {
      // OT: la foto queda igual aunque no se haya podido leer (sin señal, sin lectura o la IA tardó)
      if (guardarSinLectura && b64.isNotEmpty) return {'lote': '', 'venc': '', 'b64': b64, 'ruta': ruta};
      _notificar('No se pudo leer la foto: ${_mensajeError(e)}', color: Colors.red);
      return null;
    }
  }

  /// Busca entre los lotes ofrecidos el que corresponde a lo leído: primero por lote y si no por fecha.
  Map? _buscarOpcionLote(List opciones, String lote, String venc, String campoVenc) {
    final l = lote.trim().toUpperCase();
    if (l.isNotEmpty) {
      for (final o in opciones) {
        if ((o as Map)['lote'].toString().trim().toUpperCase() == l) return o;
      }
    }
    if (venc.isNotEmpty) {
      for (final o in opciones) {
        final v = normalizarFechaSql((o as Map)[campoVenc].toString().replaceAll('/', '-'));
        if (v == venc) return o;
      }
    }
    return null;
  }

  /// Fecha impresa en la caja en formato EE.UU. (MES/DÍA/AÑO) -> fechas posibles en DD-MM-AAAA.
  /// Primero la lectura EE.UU.; si el día también puede ser un mes, la invertida queda como segunda opción.
  List<String> _fechasCajaUS(String texto) {
    final partes = texto.split(RegExp(r'[^0-9]+')).where((x) => x.isNotEmpty).toList();
    final d = texto.replaceAll(RegExp(r'[^0-9]'), '');
    int? mes, dia, anio;
    if (partes.length == 3) {
      mes = int.tryParse(partes[0]);
      dia = int.tryParse(partes[1]);
      anio = int.tryParse(partes[2]);
    } else if (d.length == 8) {
      mes = int.tryParse(d.substring(0, 2));
      dia = int.tryParse(d.substring(2, 4));
      anio = int.tryParse(d.substring(4));
    } else if (d.length == 6) {
      mes = int.tryParse(d.substring(0, 2));
      dia = int.tryParse(d.substring(2, 4));
      anio = int.tryParse(d.substring(4));
    }
    if (mes == null || dia == null || anio == null) return [];
    if (anio < 100) anio += 2000;
    final salida = <String>[];
    void agregar(int m, int dd) {
      if (m < 1 || m > 12 || dd < 1 || dd > 31) return;
      final f = DateTime(anio!, m, dd);
      if (f.month != m || f.day != dd) return;
      final t = DateFormat('dd-MM-yyyy').format(f);
      if (!salida.contains(t)) salida.add(t);
    }
    agregar(mes, dia);   // EE.UU.: mes/día/año
    agregar(dia, mes);   // por si la foto o el operador la leyó al revés
    return salida;
  }

  /// Solo INABA (Churu) imprime la fecha en formato EE.UU. (MES/DÍA/AÑO); el resto viene DÍA/MES/AÑO.
  bool _fechaCajaEnFormatoUS(Map linea) => _obtenerPrioridadMarcaPicking(linea) == 1;

  /// Fechas posibles (DD-MM-AAAA) de lo escrito por el operador, según el formato de la marca.
  /// La lectura de la marca va primero; la invertida queda solo como respaldo.
  List<String> _fechasCaja(String texto, {required bool formatoUS}) {
    if (formatoUS) return _fechasCajaUS(texto);
    final p = texto.split(RegExp(r'[^0-9]+')).where((x) => x.isNotEmpty).toList();
    final d = texto.replaceAll(RegExp(r'[^0-9]'), '');
    if (p.length == 3) return _fechasCajaUS('${p[1]}/${p[0]}/${p[2]}');
    if (d.length == 8 || d.length == 6) return _fechasCajaUS('${d.substring(2, 4)}/${d.substring(0, 2)}/${d.substring(4)}');
    return [];
  }

  /// Fecha ya normalizada (DD-MM-AAAA, ej. leída por la foto) + su versión con día y mes invertidos.
  List<String> _fechasConAlternativa(String ddmmaaaa) {
    final p = ddmmaaaa.split('-');
    if (p.length != 3) return ddmmaaaa.isEmpty ? [] : [ddmmaaaa];
    // DD-MM-AAAA leída -> probar también como si fuera MM-DD
    final alt = _fechasCajaUS('${p[1]}/${p[0]}/${p[2]}');
    return [ddmmaaaa, ...alt.where((x) => x != ddmmaaaa)];
  }

  /// Lotes ofrecidos cuyo vencimiento coincide con la primera fecha posible que tenga coincidencias.
  List<Map> _opcionesPorFechas(List opciones, List<String> fechas, String campoVenc) {
    for (final f in fechas) {
      final m = opciones
          .where((o) => normalizarFechaSql((o as Map)[campoVenc].toString().replaceAll('/', '-')) == f)
          .map((o) => o as Map)
          .toList();
      if (m.isNotEmpty) return m;
    }
    return [];
  }

  Future _abrirModalAuditarLineaPacking(Map linea, {int? cajasIni, Map<String, String>? leido}) async {
    if (_txtLpnConsolidadoPack.text.trim().isEmpty) {
      _generarLpnConsolidadoAuto();
    }

    final sku = linea['sku'].toString();
    final int idDetalle = (linea['id_detalle'] as num?)?.toInt() ?? 0;
    final int solicitado = _esperadoPacking(linea);
    final int mult = (linea['multiplo'] as num?)?.toInt() ?? 1;
    final int yaDistribuido = _cantidadSkuYaDistribuidaEnPallets(idDetalle);
    final int saldoPendiente = (solicitado - yaDistribuido).clamp(0, solicitado);

    if (saldoPendiente <= 0) {
      _notificar('El SKU $sku ya está completamente distribuido entre los pallets.', color: Colors.orange);
      return;
    }

    // Lotes: los que se PICKEARON (el inventario ya fue descontado en el picking)
    final lotesPick = ((linea['lotes_pick'] as List?) ?? []).whereType<Map>().toList();
    final opcionesLote = lotesPick.isNotEmpty
        ? lotesPick.map((o) => <String, dynamic>{
              'key': '${o['lote']}|${(o['venc'] ?? 'S/F').toString().replaceAll('-', '/')}',
              'lote': o['lote'],
              'vencimiento': (o['venc'] ?? 'S/F').toString().replaceAll('-', '/'),
              'stock': o['unidades'],
              'origen': 'PICKING',
            }).fold<Map<String, Map<String, dynamic>>>({}, (acc, o) {
              acc.putIfAbsent(o['key'] as String, () => o);
              return acc;
            }).values.toList()
        : await _cargarLotesDisponiblesPacking(sku);
    final int multiploCaja = mult < 1 ? 1 : mult;
    final int cajasSugeridas = saldoPendiente ~/ multiploCaja;
    final int displaysSugeridos = saldoPendiente % multiploCaja;
    final unaCaja = cajasIni != null;   // caja por caja: 1 caja (o el saldo si es menor a una caja)
    final txtCajas = TextEditingController(
        text: unaCaja ? (saldoPendiente >= multiploCaja ? '$cajasIni' : '0') : cajasSugeridas.toString());
    final txtDisplays = TextEditingController(
        text: unaCaja ? (saldoPendiente >= multiploCaja ? '0' : '$saldoPendiente') : displaysSugeridos.toString());
    final txtLote = TextEditingController(text: (linea['lote_auditado'] ?? 'S/L').toString());
    final txtVenc = TextEditingController(text: (linea['venc_auditado'] ?? '').toString());
    String loteSeleccionado = 'MANUAL';
    if (opcionesLote.isNotEmpty) {
      final loteActual = txtLote.text.trim().toUpperCase();
      final vencActual = normalizarFechaSql(txtVenc.text.trim())?.replaceAll('-', '/') ?? 'S/F';
      final coincidente = opcionesLote.where((o) =>
          o['lote'].toString() == loteActual && o['vencimiento'].toString() == vencActual).toList();
      final inicial = coincidente.isNotEmpty ? coincidente.first : opcionesLote.first;
      loteSeleccionado = inicial['key'].toString();
      txtLote.text = inicial['lote'].toString();
      txtVenc.text = inicial['vencimiento'] == 'S/F' ? '' : inicial['vencimiento'].toString();
    }
    void aplicarLeido(Map<String, String> r) {
      final o = _buscarOpcionLote(opcionesLote, r['lote'] ?? '', r['venc'] ?? '', 'vencimiento');
      if (o != null) {
        loteSeleccionado = o['key'].toString();
        txtLote.text = o['lote'].toString();
        txtVenc.text = o['vencimiento'] == 'S/F' ? '' : o['vencimiento'].toString();
      } else {
        loteSeleccionado = 'MANUAL';
        txtLote.text = (r['lote'] ?? '').isEmpty ? '' : r['lote']!;
        txtVenc.text = (r['venc'] ?? '').replaceAll('-', '/');
      }
    }
    if (leido != null) aplicarLeido(leido);

    // Cajas sin etiqueta: solo traen la fecha (MES/DÍA/AÑO). Con la fecha se busca el lote:
    // primero entre lo pickeado; si no está, en el stock del SKU (avisando que no fue lo pickeado).
    final txtFechaCaja = TextEditingController();
    String avisoFecha = '';
    Color colorAviso = const Color(0xFF047857);
    Future<void> resolverFechas(List<String> fechas, {String lote = ''}) async {
      if (fechas.isEmpty) {
        avisoFecha = 'Fecha no válida. Escríbala como aparece en la caja: MES/DÍA/AÑO.';
        colorAviso = Colors.red;
        return;
      }
      final porLote = lote.isNotEmpty ? _buscarOpcionLote(opcionesLote, lote, '', 'vencimiento') : null;
      final m = porLote != null ? [porLote] : _opcionesPorFechas(opcionesLote, fechas, 'vencimiento');
      if (m.isNotEmpty) {
        final o = m.first;
        loteSeleccionado = o['key'].toString();
        txtLote.text = o['lote'].toString();
        txtVenc.text = o['vencimiento'] == 'S/F' ? '' : o['vencimiento'].toString();
        avisoFecha = 'Vence ${o['vencimiento']} → lote ${o['lote']}'
            '${m.length > 1 ? ' (hay ${m.length} lotes con esa fecha: confirme cuál es)' : ''}';
        colorAviso = m.length > 1 ? Colors.orange : const Color(0xFF047857);
        return;
      }
      List<Map<String, dynamic>> stock = [];
      try {
        stock = await _cargarLotesDisponiblesPacking(sku);
      } catch (_) {}
      final s = _opcionesPorFechas(stock, fechas, 'vencimiento');
      loteSeleccionado = 'MANUAL';
      if (s.isNotEmpty) {
        txtLote.text = s.first['lote'].toString();
        txtVenc.text = s.first['vencimiento'].toString();
        avisoFecha = 'ATENCIÓN: esa fecha es del lote ${s.first['lote']} del stock, pero NO es el que se pickeó. Revise la caja.';
      } else {
        txtLote.clear();
        txtVenc.text = fechas.first.replaceAll('-', '/');
        avisoFecha = 'No hay ningún lote de $sku que venza el ${fechas.first}. Revise la fecha o escriba el lote.';
      }
      colorAviso = Colors.red;
    }

    if (!mounted) return;
    final conf = await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) => AlertDialog(
          title: Text('AUDITAR $sku - ${linea['descripcion']}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF93C5FD)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Pickeado: $solicitado UN', style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text('Ya distribuido: $yaDistribuido UN'),
                      Text('Saldo pendiente: $saldoPendiente UN',
                          style: const TextStyle(color: Color(0xFF1D4ED8), fontWeight: FontWeight.w900)),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDFA),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF99F6E4)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        multiploCaja > 1
                            ? 'Conversión de empaque: 1 caja = $multiploCaja UN'
                            : 'Producto por unidad (sin caja en MAESTRA SKU): ingrese UN en "Display / UN sueltas"',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: multiploCaja > 1 ? const Color(0xFF0F766E) : const Color(0xFFB45309),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        displaysSugeridos > 0
                            ? 'Saldo sugerido: $cajasSugeridas caja(s) + $displaysSugeridos display(s) = $saldoPendiente UN'
                            : 'Saldo sugerido: $cajasSugeridas caja(s) = $saldoPendiente UN',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF334155)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: txtCajas,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '1. Cajas completas',
                          prefixIcon: Icon(Icons.inventory_2_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: txtDisplays,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Display / UN sueltas',
                          helperText: multiploCaja > 1 ? 'Máximo ${multiploCaja - 1}' : 'Unidades',
                          prefixIcon: const Icon(Icons.view_module_outlined),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('FOTO A LA FECHA DE LA CAJA'),
                    onPressed: () async {
                      final r = await _leerLoteVencConFoto();
                      if (r == null) return;
                      await resolverFechas(_fechasConAlternativa(r['venc'] ?? ''), lote: r['lote'] ?? '');
                      setStateDialog(() {});
                    },
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: txtFechaCaja,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FechaInputFormatter()],
                  decoration: InputDecoration(
                    labelText: _fechaCajaEnFormatoUS(linea)
                        ? 'O escriba la fecha de la caja (MES/DÍA/AÑO · INABA)'
                        : 'O escriba la fecha de la caja (DÍA/MES/AÑO)',
                    helperText: _fechaCajaEnFormatoUS(linea)
                        ? 'INABA/Churu viene en formato EE.UU.: 06.10.2028 = 10 de junio de 2028'
                        : 'Como viene impresa: 27/05/2028 = 27 de mayo de 2028',
                    prefixIcon: const Icon(Icons.edit_calendar_outlined),
                  ),
                  onChanged: (v) async {
                    if (v.replaceAll(RegExp(r'[^0-9]'), '').length < 8) return;
                    await resolverFechas(_fechasCaja(v, formatoUS: _fechaCajaEnFormatoUS(linea)));
                    setStateDialog(() {});
                  },
                ),
                if (avisoFecha.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(avisoFecha, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: colorAviso)),
                  ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: loteSeleccionado,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: '2. Fecha de vencimiento y lote asignado',
                    prefixIcon: Icon(Icons.inventory_2_outlined, color: Color(0xFF0F766E)),
                  ),
                  items: [
                    ...opcionesLote.map((o) => DropdownMenuItem<String>(
                          value: o['key'].toString(),
                          child: Text(
                            'Venc: ${o['vencimiento']} | Lote: ${o['lote']} | ${o['stock']} UN | ${o['origen']}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                        )),
                    const DropdownMenuItem<String>(
                      value: 'MANUAL',
                      child: Text('OTRO LOTE / INGRESO MANUAL',
                          style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1D4ED8))),
                    ),
                  ],
                  onChanged: (valor) {
                    setStateDialog(() {
                      loteSeleccionado = valor ?? 'MANUAL';
                      if (loteSeleccionado != 'MANUAL') {
                        final opcion = opcionesLote.firstWhere((o) => o['key'] == loteSeleccionado);
                        txtLote.text = opcion['lote'].toString();
                        final venc = opcion['vencimiento'].toString();
                        txtVenc.text = venc == 'S/F' ? '' : venc;
                      } else {
                        txtLote.clear();
                        txtVenc.clear();
                      }
                    });
                  },
                ),
                if (opcionesLote.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('No se encontraron lotes programados para este SKU. Ingrese lote y fecha manualmente.',
                        style: TextStyle(fontSize: 10.5, color: Color(0xFFB45309))),
                  ),
                const SizedBox(height: 10),
                TextField(
                  controller: txtLote,
                  readOnly: loteSeleccionado != 'MANUAL',
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [UpperCaseTextFormatter()],
                  decoration: InputDecoration(
                    labelText: '3. Lote asignado a la fecha',
                    prefixIcon: const Icon(Icons.sell_outlined),
                    helperText: loteSeleccionado == 'MANUAL' ? 'Disponible para ingreso manual' : 'Cargado desde lote programado',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: txtVenc,
                  readOnly: loteSeleccionado != 'MANUAL',
                  keyboardType: TextInputType.number,
                  inputFormatters: [FechaInputFormatter()],
                  decoration: InputDecoration(
                    labelText: '4. Fecha vencimiento (DD/MM/YYYY)',
                    prefixIcon: const Icon(Icons.event_outlined),
                    suffixIcon: loteSeleccionado == 'MANUAL'
                        ? IconButton(
                            icon: const Icon(Icons.edit_calendar_rounded, color: Color(0xFF0F766E)),
                            onPressed: () async {
                              final hoy = DateTime.now();
                              final fecha = await showDatePicker(
                                context: context,
                                initialDate: hoy.add(const Duration(days: 365)),
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2045),
                                helpText: 'FECHA DE VENCIMIENTO DEL LOTE',
                              );
                              if (fecha != null) txtVenc.text = DateFormat('dd/MM/yyyy').format(fecha);
                            },
                          )
                        : const Icon(Icons.lock_outline, color: Color(0xFF64748B)),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('Cancelar', style: TextStyle(color: Colors.red)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
              icon: const Icon(Icons.check),
              label: const Text('CONFIRMAR EN PACKING'),
              onPressed: () {
                final cajas = int.tryParse(txtCajas.text.trim()) ?? 0;
                final displays = int.tryParse(txtDisplays.text.trim()) ?? 0;
                final u = (cajas * multiploCaja) + displays;
                final l = txtLote.text.trim().isEmpty ? 'S/L' : txtLote.text.trim().toUpperCase();
                final v = normalizarFechaSql(txtVenc.text.trim()) ?? 'S/F';
                if (cajas < 0 || displays < 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Cajas y displays no pueden ser negativos.'), backgroundColor: Colors.orange),
                  );
                  return;
                }
                if (displays >= multiploCaja && multiploCaja > 1) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('El saldo debe ser menor a $multiploCaja. Si llega a $multiploCaja corresponde a una caja completa.'), backgroundColor: Colors.orange),
                  );
                  return;
                }
                if (u <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Ingrese al menos una caja o un display.'), backgroundColor: Colors.orange),
                  );
                  return;
                }
                if (u > saldoPendiente) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('No puede asignar $u UN. Saldo pendiente de $sku: $saldoPendiente UN.'),
                      backgroundColor: Colors.red,
                    ),
                  );
                  return;
                }
                if (l == 'S/L' && txtVenc.text.trim().isNotEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Ingrese el lote físico asociado a la fecha de vencimiento.'), backgroundColor: Colors.orange),
                  );
                  return;
                }
                Navigator.pop(ctx, {'unid': u, 'cajas': cajas, 'displays': displays, 'lote': l, 'venc': v});
              },
            ),
          ],
        ),
      ),
    );

    if (conf == null) return;
    if (cajasIni != null) _notificar('+${(conf as Map)['unid']} UN de $sku · lote ${conf['lote']}', color: const Color(0xFF047857));

    final Map confMap = conf as Map;
    final int unidAudit = (confMap['unid'] as num).toInt();
    final int cajasAudit = (confMap['cajas'] as num?)?.toInt() ?? 0;
    final int displaysAudit = (confMap['displays'] as num?)?.toInt() ?? 0;
    final String loteAudit = confMap['lote'].toString();
    final String vencAudit = confMap['venc'].toString();

    final String lpnActual = _txtLpnConsolidadoPack.text.trim().toUpperCase();
    final String claveConsolidacion = '$lpnActual|$idDetalle|$loteAudit';
    final int nuevoTotalDistribuido = yaDistribuido + unidAudit;
    // Caja por caja: el mismo lote en el mismo pallet se suma (antes se reemplazaba)
    final previo = _lpnConsolidadoMapa[claveConsolidacion] as Map?;
    final int unidLote = ((previo?['unidades_totales'] as num?)?.toInt() ?? 0) + unidAudit;

    setState(() {
      linea['auditado_unid'] = nuevoTotalDistribuido;
      linea['lote_auditado'] = loteAudit;
      linea['venc_auditado'] = vencAudit;
      linea['distribuido_pallets'] = nuevoTotalDistribuido;
      linea['saldo_packing'] = (solicitado - nuevoTotalDistribuido).clamp(0, solicitado);
      linea['consolidado_en_lpn'] = nuevoTotalDistribuido >= solicitado;

      _lpnConsolidadoMapa[claveConsolidacion] = {
        'id_detalle': idDetalle,
        'lpn_pallet': lpnActual,
        'sku': sku,
        'descripcion': linea['descripcion'],
        'solicitado': solicitado,
        'pickeado': unidLote,
        'unidades_totales': unidLote,
        'cajas': previo == null ? cajasAudit : unidLote ~/ multiploCaja,
        'displays': previo == null ? displaysAudit : unidLote % multiploCaja,
        'multiplo_aplicado': multiploCaja,
        'lote': loteAudit,
        'fecha_vencimiento_cl': vencAudit == 'S/F' ? null : vencAudit,
      };
    });
  }

  Future _procesarEscaneoAuditoriaPacking() async {
    final scan = _txtScanAuditoriaPack.text.trim().toUpperCase();
    if (scan.isEmpty) return;
    _txtScanAuditoriaPack.clear();

    if (_lineasAuditoriaPacking.isEmpty) {
      _notificar('Busque primero una OV / OT arriba.', color: Colors.orange);
      return;
    }

    // GS1-128 de la caja: trae GTIN + lote + vencimiento
    String codigo = scan;
    Map<String, String>? leido;
    final gs1 = parsearCodigoGs1128(scan);
    if (gs1.isNotEmpty && gs1['gtin'] != null) {
      codigo = gs1['gtin'].toString().toUpperCase();
      final l = (gs1['lote'] ?? '').toString().toUpperCase();
      final v = gs1['vencimiento'] == null ? '' : (normalizarFechaSql(gs1['vencimiento'].toString()) ?? '');
      if (l.isNotEmpty || v.isNotEmpty) leido = {'lote': l, 'venc': v};
    }
    final sinCeros = codigo.replaceFirst(RegExp(r'^0+'), '');
    final candidatas = <int>[];
    for (var i = 0; i < _lineasAuditoriaPacking.length; i++) {
      final m = _lineasAuditoriaPacking[i] as Map;
      final List bList = m['barcodes'] ?? [];
      if (m['sku'] == codigo || bList.map((c) => c.toString().replaceFirst(RegExp(r'^0+'), '')).contains(sinCeros)) {
        candidatas.add(i);
      }
    }
    // Si el SKU está en varias líneas, la primera con saldo
    int idx = candidatas.isEmpty ? -1 : candidatas.firstWhere((i) {
      final m = _lineasAuditoriaPacking[i] as Map;
      final id = (m['id_detalle'] as num?)?.toInt() ?? 0;
      return _cantidadSkuYaDistribuidaEnPallets(id) < _esperadoPacking(m);
    }, orElse: () => candidatas.first);

    if (idx != -1) {
      await _abrirModalAuditarLineaPacking(_lineasAuditoriaPacking[idx] as Map,
          cajasIni: _cajaPorCajaPack ? 1 : null, leido: leido);
    } else {
      _notificar('El código $scan no pertenece a esta orden.', color: Colors.red);
    }
  }

  Future<void> _cerrarPalletActualYCrearOtro() async {
    if (_sincronizandoPacking) return;
    if (_lpnConsolidadoMapa.isEmpty) {
      _notificar('Revise al menos un SKU antes de cerrar el pallet.', color: Colors.orange);
      return;
    }
    var lpn = _txtLpnConsolidadoPack.text.trim().toUpperCase();
    if (lpn.isEmpty) {
      _generarLpnConsolidadoAuto();
      lpn = _txtLpnConsolidadoPack.text.trim().toUpperCase();
    }
    if (_palletsPackingCerrados.containsKey(lpn)) {
      _notificar('El LPN $lpn ya fue usado en esta OT.', color: Colors.red);
      return;
    }
    final lineas = _lpnConsolidadoMapa.values.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    _palletsPackingCerrados[lpn] = lineas;
    final guardado = await _guardarPalletsPackingEnSupabase('PACKING_EN_PROCESO');
    if (!guardado) {
      _palletsPackingCerrados.remove(lpn);
      _notificar('PALLET NO GUARDADO. Vuelva a intentar.', color: Colors.red);
      return;
    }
    setState(() {
      _lpnConsolidadoMapa.clear();
      _txtLpnConsolidadoPack.clear();
      _txtScanAuditoriaPack.clear();
      _pasoPackingLpn = 1;
    });
    // Etiqueta de contenido del pallet: Zebra si la estación está encendida; si no, PDF
    final ovPallet = _ovPackingCabeceraActiva ?? const {};
    final otPallet = (ovPallet['numero_ov'] ?? _txtBuscarOvPacking.text).toString().toUpperCase();
    final destinoPallet = (ovPallet['cliente_nombre'] ?? 'BODEGA CONCEPCIÓN').toString();
    final estacionPallet = await _enviarPalletAZebra(ot: otPallet, lpn: lpn, lineas: lineas,
        numero: _palletsPackingCerrados.length, destino: destinoPallet, mesa: _mesaPackingActiva);
    if (estacionPallet == null) {
      try {
        await generarPdfContenidoPalletLpn(lpn: lpn, numeroOv: otPallet, cliente: destinoPallet, comuna: 'CONCEPCIÓN', lineas: lineas);
      } catch (e) {
        _notificar('Pallet guardado, pero no se pudo imprimir su etiqueta: ${_mensajeError(e)}', color: Colors.orange);
      }
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('PALLET GENERADO Y GUARDADO', style: TextStyle(fontWeight: FontWeight.w900)),
        content: Text('$lpn\n${lineas.length} SKU guardados en Supabase.'
            '${estacionPallet != null ? '\nEtiqueta enviada a la Zebra $estacionPallet.' : ''}'),
        actions: [ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('CONTINUAR'))],
      ),
    );
  }

  /// Verificación de una línea en modo BULTOS (OV): confirma las unidades revisadas.
  String _claveLote(String lote, String venc) =>
      '${lote.trim().toUpperCase().isEmpty ? 'S/L' : lote.trim().toUpperCase()}|${venc.trim().isEmpty ? 'S/F' : venc.trim()}';

  /// Lotes pickeados de la línea con lo que falta por verificar de cada uno.
  List<Map<String, dynamic>> _lotesPickeadosPendientes(Map linea) {
    final id = (linea['id_detalle'] as num?)?.toInt() ?? 0;
    final hechos = _lotesVerificadosBultos[id] ?? {};
    final agrupado = <String, int>{};
    for (final o in ((linea['lotes_pick'] as List?) ?? []).whereType<Map>()) {
      final k = _claveLote((o['lote'] ?? '').toString(), (o['venc'] ?? '').toString());
      agrupado[k] = (agrupado[k] ?? 0) + ((o['unidades'] as num?)?.toInt() ?? 0);
    }
    return agrupado.entries.map((e) {
      final p = e.key.split('|');
      return <String, dynamic>{'clave': e.key, 'lote': p[0], 'venc': p[1], 'pickeado': e.value,
        'pendiente': (e.value - (hechos[e.key] ?? 0)).clamp(0, e.value)};
    }).toList();
  }

  /// Lotes con stock del SKU en la bodega (solo lote y vencimiento, sin ubicaciones).
  Future<List<Map<String, dynamic>>> _lotesSistemaSku(String sku) async {
    if (_cacheLotesSistemaPacking.containsKey(sku)) return _cacheLotesSistemaPacking[sku]!;
    final agrupado = <String, int>{};
    try {
      final res = await supabase
          .from('bodega_inventario_ubicacion')
          .select('lote, fecha_vencimiento_cl, cantidad_unidades, bodega')
          .inFilter('sku', [sku, '$sku-FA']);
      for (final f in (res as List)) {
        final m = f as Map;
        if (!_perteneceABodegaActiva(m)) continue;
        final venc = normalizarFechaSql((m['fecha_vencimiento_cl'] ?? '').toString()) ?? 'S/F';
        final k = _claveLote((m['lote'] ?? '').toString(), venc);
        agrupado[k] = (agrupado[k] ?? 0) + ((m['cantidad_unidades'] as num?)?.toInt() ?? 0);
      }
    } catch (_) {}
    final lista = agrupado.entries.map((e) {
      final p = e.key.split('|');
      return <String, dynamic>{'clave': e.key, 'lote': p[0], 'venc': p[1], 'stock': e.value};
    }).toList()
      ..sort((x, y) => x['clave'].toString().compareTo(y['clave'].toString()));
    _cacheLotesSistemaPacking[sku] = lista;
    return lista;
  }

  /// Suma unidades a un lote sin pasar nunca lo pickeado de la línea (evita "2 / 1 UN").
  bool _registrarLoteVerificado(int id, String clave, int cant, int esperado) {
    final actual = _verificadoBultos[id] ?? 0;
    if (actual + cant > esperado) {
      _notificar('Esa línea ya tiene $actual de $esperado UN verificadas.', color: Colors.orange);
      return false;
    }
    setState(() {
      final mapa = _lotesVerificadosBultos.putIfAbsent(id, () => {});
      mapa[clave] = (mapa[clave] ?? 0) + cant;
      _verificadoBultos[id] = mapa.values.fold<int>(0, (a, v) => a + v);
    });
    return true;
  }

  /// Verificación de una línea en modo BULTOS: unidades + lote + vencimiento.
  /// Si se escaneó un GS1-128 con lote y vencimiento que coinciden con lo pickeado, suma 1 sin preguntar.
  Future<void> _verificarLineaBultos(Map linea, {int? sugerido, String? loteEscaneado, String? vencEscaneado}) async {
    final id = (linea['id_detalle'] as num?)?.toInt() ?? 0;
    final sku = (linea['sku'] ?? '').toString().toUpperCase();
    final esperado = _esperadoPacking(linea);
    final hecho = _verificadoBultos[id] ?? 0;
    final pendiente = (esperado - hecho).clamp(0, esperado);
    if (esperado == 0) {
      _notificar('$sku no fue pickeado (quiebre): no va en este despacho.', color: Colors.orange);
      return;
    }
    if (pendiente == 0) {
      _notificar('$sku ya está verificado ($esperado UN).', color: Colors.orange);
      return;
    }

    final pickeados = _lotesPickeadosPendientes(linea);
    if (loteEscaneado != null && loteEscaneado.isNotEmpty) {
      final clave = _claveLote(loteEscaneado, vencEscaneado ?? '');
      final coincide = pickeados.where((o) => o['clave'] == clave && (o['pendiente'] as int) > 0).toList();
      if (coincide.isNotEmpty) {
        if (!_registrarLoteVerificado(id, clave, 1, esperado)) return;
        _notificar('$sku · lote ${coincide.first['lote']} · vence ${coincide.first['venc']}: correcto (+1)',
            color: const Color(0xFF047857));
        return;
      }
    }

    if (_dialogoLotePackAbierto) return;
    _dialogoLotePackAbierto = true;
    try {
      await _dialogoLoteBultos(linea, id, sku, esperado, hecho, pendiente, pickeados, sugerido, loteEscaneado, vencEscaneado);
    } finally {
      _dialogoLotePackAbierto = false;
    }
  }

  Future<void> _dialogoLoteBultos(Map linea, int id, String sku, int esperado, int hecho, int pendiente,
      List<Map<String, dynamic>> pickeados, int? sugerido, String? loteEscaneado, String? vencEscaneado) async {
    final sistema = await _lotesSistemaSku(sku);
    if (!mounted) return;
    final clavesPick = pickeados.map((o) => o['clave'] as String).toSet();
    final opciones = <Map<String, dynamic>>[
      ...pickeados.where((o) => (o['pendiente'] as int) > 0).map((o) => {...o, 'origen': 'PICKING'}),
      ...sistema.where((o) => !clavesPick.contains(o['clave'])).map((o) => {...o, 'origen': 'SISTEMA'}),
    ];
    const otro = '__OTRO__';
    String? seleccion;
    if (loteEscaneado != null && loteEscaneado.isNotEmpty) {
      final c = _claveLote(loteEscaneado, vencEscaneado ?? '');
      seleccion = opciones.any((o) => o['clave'] == c) ? c : otro;
    } else if (opciones.where((o) => o['origen'] == 'PICKING').length == 1) {
      seleccion = opciones.first['clave'] as String;
    }
    final txtLote = TextEditingController(text: seleccion == otro ? (loteEscaneado ?? '') : '');
    final txtVenc = TextEditingController(text: seleccion == otro ? (vencEscaneado ?? '') : '');
    int sugeridaPara(String? clave) {
      final o = opciones.where((x) => x['clave'] == clave && x['origen'] == 'PICKING').toList();
      final maxLote = o.isEmpty ? pendiente : (o.first['pendiente'] as int);
      return sugerido == 1 ? 1 : (maxLote < pendiente ? maxLote : pendiente);
    }
    final txtCant = TextEditingController(text: '${sugeridaPara(seleccion)}');
    // Cajas sin etiqueta: con la fecha impresa (MES/DÍA/AÑO) se elige el lote
    final txtFechaCaja = TextEditingController();
    String avisoFecha = '';
    Color colorAviso = const Color(0xFF047857);
    void aplicarFechas(List<String> fechas, {String lote = ''}) {
      if (fechas.isEmpty) {
        avisoFecha = 'Fecha no válida. Escríbala como aparece en la caja: MES/DÍA/AÑO.';
        colorAviso = Colors.red;
        return;
      }
      final porLote = lote.isNotEmpty ? _buscarOpcionLote(opciones, lote, '', 'venc') : null;
      final m = porLote != null ? [porLote] : _opcionesPorFechas(opciones, fechas, 'venc');
      if (m.isNotEmpty) {
        final pick = m.where((o) => o['origen'] == 'PICKING').toList();
        final o = pick.isNotEmpty ? pick.first : m.first;
        seleccion = o['clave'] as String;
        avisoFecha = 'Vence ${o['venc']} → lote ${o['lote']}'
            '${o['origen'] != 'PICKING' ? ' (ATENCIÓN: no es el lote pickeado)' : ''}'
            '${m.length > 1 ? ' · hay ${m.length} lotes con esa fecha: confirme' : ''}';
        colorAviso = (o['origen'] != 'PICKING' || m.length > 1) ? Colors.orange : const Color(0xFF047857);
      } else {
        seleccion = otro;
        txtLote.clear();
        txtVenc.text = fechas.first;
        avisoFecha = 'Ningún lote de $sku vence el ${fechas.first}. Revise la fecha o escriba el lote.';
        colorAviso = Colors.red;
      }
      txtCant.text = '${sugeridaPara(seleccion)}';
    }

    final resultado = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        final opcionSel = opciones.where((o) => o['clave'] == seleccion).toList();
        final esDistinto = seleccion == otro || (opcionSel.isNotEmpty && opcionSel.first['origen'] != 'PICKING');
        return AlertDialog(
          title: Text(sku, style: const TextStyle(fontWeight: FontWeight.w900)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${linea['descripcion']}', style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              Text('Pickeado: $esperado UN · verificado: $hecho UN', style: const TextStyle(fontWeight: FontWeight.bold)),
              if (pickeados.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('Se pickeó: ${pickeados.map((o) => '${o['lote']} (${o['venc']}) x${o['pickeado']}').join(', ')}',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('FOTO A LA FECHA'),
                  onPressed: () async {
                    final r = await _leerLoteVencConFoto();
                    if (r == null) return;
                    setD(() => aplicarFechas(_fechasConAlternativa(r['venc'] ?? ''), lote: r['lote'] ?? ''));
                  },
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: txtFechaCaja,
                keyboardType: TextInputType.number,
                inputFormatters: [FechaInputFormatter()],
                decoration: InputDecoration(
                  labelText: _fechaCajaEnFormatoUS(linea)
                      ? 'O escriba la fecha de la caja (MES/DÍA/AÑO · INABA)'
                      : 'O escriba la fecha de la caja (DÍA/MES/AÑO)',
                  helperText: _fechaCajaEnFormatoUS(linea)
                      ? 'INABA/Churu viene en formato EE.UU.: 06.10.2028 = 10 de junio de 2028'
                      : 'Como viene impresa: 27/05/2028 = 27 de mayo de 2028',
                  prefixIcon: const Icon(Icons.edit_calendar_outlined),
                ),
                onChanged: (v) {
                  if (v.replaceAll(RegExp(r'[^0-9]'), '').length < 8) return;
                  setD(() => aplicarFechas(_fechasCaja(v, formatoUS: _fechaCajaEnFormatoUS(linea))));
                },
              ),
              if (avisoFecha.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(avisoFecha, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: colorAviso)),
                ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: seleccion,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Lote y vencimiento del producto *'),
                items: [
                  ...opciones.map((o) => DropdownMenuItem<String>(
                        value: o['clave'] as String,
                        child: Text(
                          o['origen'] == 'PICKING'
                              ? '${o['lote']} · vence ${o['venc']}  (pickeado, faltan ${o['pendiente']})'
                              : '${o['lote']} · vence ${o['venc']}  (en sistema)',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: o['origen'] == 'PICKING' ? FontWeight.bold : FontWeight.normal),
                        ),
                      )),
                  const DropdownMenuItem<String>(value: otro, child: Text('Otro lote (escribir)')),
                ],
                onChanged: (v) => setD(() {
                  seleccion = v;
                  txtCant.text = '${sugeridaPara(v)}';
                }),
              ),
              if (seleccion == otro) ...[
                const SizedBox(height: 8),
                TextField(controller: txtLote, textCapitalization: TextCapitalization.characters,
                    inputFormatters: [UpperCaseTextFormatter()],
                    decoration: const InputDecoration(labelText: 'Lote impreso en el producto')),
                const SizedBox(height: 8),
                TextField(controller: txtVenc, keyboardType: TextInputType.datetime,
                    decoration: const InputDecoration(labelText: 'Vencimiento (DD-MM-AAAA)')),
              ],
              if (esDistinto) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(8)),
                  child: const Text('Este lote NO es el que se pickeó. Revise el producto: si confirma, quedará marcado como diferencia de lote.',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF92400E), fontWeight: FontWeight.bold)),
                ),
              ],
              const SizedBox(height: 10),
              TextField(controller: txtCant, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Unidades de este lote')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCELAR')),
            ElevatedButton(
              style: esDistinto ? ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB45309), foregroundColor: Colors.white) : null,
              onPressed: seleccion == null
                  ? null
                  : () {
                      String lote, venc;
                      if (seleccion == otro) {
                        lote = txtLote.text.trim().toUpperCase();
                        venc = normalizarFechaSql(txtVenc.text.trim()) ?? '';
                        if (lote.isEmpty || venc.isEmpty) {
                          ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                              content: Text('Escriba el lote y un vencimiento válido (DD-MM-AAAA).'), backgroundColor: Colors.red));
                          return;
                        }
                      } else {
                        final p = seleccion!.split('|');
                        lote = p[0];
                        venc = p[1];
                      }
                      Navigator.pop(ctx, {'clave': _claveLote(lote, venc), 'cant': int.tryParse(txtCant.text.trim()) ?? 0});
                    },
              child: Text(esDistinto ? 'CONFIRMAR LOTE DISTINTO' : 'CONFIRMAR'),
            ),
          ],
        );
      }),
    );
    if (resultado == null) return;
    final int cant = resultado['cant'] as int;
    final String clave = resultado['clave'] as String;
    if (cant <= 0) return;
    if (cant > pendiente) {
      _notificar('No puede empacar $cant UN de $sku: solo quedan $pendiente UN pickeadas.', color: Colors.red);
      return;
    }
    final lotePick = pickeados.where((o) => o['clave'] == clave).toList();
    if (lotePick.isNotEmpty && cant > (lotePick.first['pendiente'] as int)) {
      _notificar('Del lote ${lotePick.first['lote']} solo se pickearon ${lotePick.first['pendiente']} UN más. '
          'Si hay unidades de otro lote, regístrelas por separado.', color: Colors.red);
      return;
    }
    _registrarLoteVerificado(id, clave, cant, esperado);
  }

  Future<void> _procesarEscaneoBultos() async {
    final raw = _txtScanAuditoriaPack.text.trim().toUpperCase();
    _txtScanAuditoriaPack.clear();
    if (raw.isEmpty) return;
    // GS1-128: trae GTIN + lote + vencimiento -> se valida el lote automáticamente
    String scan = raw;
    String? loteGs1;
    String? vencGs1;
    final gs1 = parsearCodigoGs1128(raw);
    if (gs1.isNotEmpty && gs1['gtin'] != null) {
      scan = gs1['gtin'].toString().toUpperCase();
      loteGs1 = gs1['lote']?.toString().toUpperCase();
      vencGs1 = gs1['vencimiento'] == null ? null : normalizarFechaSql(gs1['vencimiento'].toString());
    }
    final sinCeros = scan.replaceFirst(RegExp(r'^0+'), '');
    final candidatas = _lineasAuditoriaPacking.where((el) {
      final m = el as Map;
      final codigos = ((m['barcodes'] as List?) ?? []).map((c) => c.toString().replaceFirst(RegExp(r'^0+'), '')).toList();
      return m['sku'] == scan || codigos.contains(sinCeros);
    }).toList();
    if (candidatas.isEmpty) {
      _notificar('El código $raw NO pertenece a esta orden.', color: Colors.red);
      return;
    }
    // Si el SKU aparece en varias líneas, usar la primera con saldo
    final linea = candidatas.firstWhere((raw) {
      final l = raw as Map;
      return (_verificadoBultos[(l['id_detalle'] as num?)?.toInt() ?? 0] ?? 0) < _esperadoPacking(l);
    }, orElse: () => candidatas.first) as Map;
    await _verificarLineaBultos(linea, sugerido: 1, loteEscaneado: loteGs1, vencEscaneado: vencGs1);
  }

  /// Ítems del packing en modo BULTOS: un ítem por cada lote confirmado de cada línea.
  List<Map<String, dynamic>> _detallePackingBultos() {
    final salida = <Map<String, dynamic>>[];
    for (final raw in _lineasAuditoriaPacking) {
      final l = raw as Map;
      final id = (l['id_detalle'] as num?)?.toInt() ?? 0;
      final clavesPick = _lotesPickeadosPendientes(l).map((o) => o['clave']).toSet();
      final base = <String, dynamic>{
        'id_detalle': id, 'sku': l['sku'], 'descripcion': l['descripcion'],
        'solicitado': l['solicitado'], 'multiplo_aplicado': l['multiplo'],
        'peso_unit_kg': l['peso_unit_kg'], '_estado_packing': 'PACKING_COMPLETO',
      };
      (_lotesVerificadosBultos[id] ?? {}).forEach((clave, un) {
        if (un <= 0) return;
        final p = clave.split('|');
        final venc = p[1];
        salida.add({...base, 'unidades_totales': un, 'pickeado': un, 'lote': p[0],
          'fecha_vencimiento_cl': venc == 'S/F' ? null : venc,
          'lote_distinto_al_picking': clavesPick.isNotEmpty && !clavesPick.contains(clave),
          'lotes': '${p[0]} / $venc ($un UN)'});
      });
    }
    return salida;
  }

  /// Líneas cuyo lote confirmado no coincide con el pickeado.
  List<String> _diferenciasLotePacking() => _detallePackingBultos()
      .where((i) => i['lote_distinto_al_picking'] == true)
      .map((i) => '${i['sku']}: lote ${i['lote']} (${i['fecha_vencimiento_cl'] ?? 'S/F'})')
      .toList();

  /// Cierre del packing en UNA transacción del servidor (wms_cerrar_packing).
  /// BULTOS (OV): exige N° de bultos y todo lo pickeado verificado.
  /// PALLETS (OT a Concepción): cada producto en un pallet con LPN.
  Future _cerrarPackingYConsolidarLpn({required bool soloEtiquetaLpn}) async {
    final Map ovMap = _ovPackingCabeceraActiva ?? {};
    final int? ordenId = int.tryParse('${ovMap['id'] ?? ''}');
    if (ordenId == null) {
      _notificar('Cargue primero la orden.', color: Colors.orange);
      return;
    }
    final String numOvStr = (ovMap['numero_ov'] ?? 'S/OV').toString().toUpperCase();
    final String clienteStr = (ovMap['cliente_nombre'] ?? 'CLIENTE').toString().toUpperCase();
    final String comunaStr = _txtComunaDespachoPack.text.trim().isEmpty ? 'SANTIAGO' : _txtComunaDespachoPack.text.trim().toUpperCase();

    final pendientes = _skusPendientesPacking();
    if (pendientes > 0 && _motivoFaltantePack == null) {
      _notificar(_packingEsTraslado
          ? 'Quedan $pendientes SKU sin asignar a un pallet. Si no hay más producto use "Cerrar con faltante".'
          : 'Quedan $pendientes SKU sin verificar. Escanee todos los productos pickeados.', color: Colors.red);
      return;
    }

    List<Map<String, dynamic>> detalle;
    int bultos;
    String lpnMaster = '';
    if (_packingEsTraslado) {
      if (_lpnConsolidadoMapa.isNotEmpty) {
        _notificar('Cierre primero el pallet actual (${_txtLpnConsolidadoPack.text}).', color: Colors.orange);
        return;
      }
      detalle = [];
      for (final entry in _palletsPackingCerrados.entries) {
        for (final item in entry.value) {
          detalle.add({...item, 'lpn_pallet': entry.key, 'lpn_consolidado': entry.key, '_estado_packing': 'PACKING_COMPLETO',
            'lotes': '[${entry.key}] ${item['lote'] ?? 'S/L'} / ${item['fecha_vencimiento_cl'] ?? 'S/F'} (${item['unidades_totales']} UN)'});
        }
      }
      bultos = _palletsPackingCerrados.length;
      lpnMaster = _palletsPackingCerrados.keys.isNotEmpty ? _palletsPackingCerrados.keys.first : '';
    } else {
      bultos = int.tryParse(_txtCantidadBultosPack.text.trim()) ?? 0;
      if (bultos < 1 || bultos > 200) {
        _notificar('Indique cuántos bultos salen (1 a 200).', color: Colors.red);
        return;
      }
      detalle = _detallePackingBultos();
      final difs = _diferenciasLotePacking();
      if (difs.isNotEmpty && mounted) {
        final seguir = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Lotes distintos al picking', style: TextStyle(fontWeight: FontWeight.bold)),
            content: Text('Estos productos se empacaron con un lote distinto al pickeado:\n\n${difs.join('\n')}\n\n'
                'Quedará registrado en el packing list. Avise a inventario para revisar el stock.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('REVISAR')),
              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CERRAR IGUAL')),
            ],
          ),
        );
        if (seguir != true) return;
      }
    }
    if (detalle.isEmpty) {
      _notificar('No hay productos empacados.', color: Colors.orange);
      return;
    }
    final pesoEsperado = _pesoEsperadoPackingKg();
    final pesoReal = double.tryParse(_txtPesoRealPack.text.trim().replaceAll(',', '.'));

    // Diferencia de peso relevante: pedir confirmación (posible producto de más / de menos)
    if (!_packingEsTraslado && pesoReal != null && pesoEsperado > 0) {
      final dif = (pesoReal - pesoEsperado).abs() / pesoEsperado;
      if (dif > 0.25 && mounted) {
        final seguir = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Diferencia de peso', style: TextStyle(fontWeight: FontWeight.bold)),
            content: Text('Aproximado ${pesoEsperado.toStringAsFixed(2)} kg · pesado ${pesoReal.toStringAsFixed(2)} kg '
                '(${(dif * 100).toStringAsFixed(0)}%).\n\nRevise los bultos antes de cerrar.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('REVISAR')),
              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CERRAR IGUAL')),
            ],
          ),
        );
        if (seguir != true) return;
      }
    }

    setState(() => _guardandoPackingLpn = true);
    try {
      await supabase.rpc('wms_cerrar_packing', params: {
        'p_orden_id': ordenId,
        'p_modo': _packingEsTraslado ? 'PALLETS' : 'BULTOS',
        'p_detalle': detalle,
        'p_bultos': bultos,
        'p_tipo_empaque': _tipoEmpaquePack,
        'p_comuna': comunaStr,
        'p_lpn': lpnMaster.isEmpty ? null : lpnMaster,
        'p_peso_esperado_kg': pesoEsperado > 0 ? double.parse(pesoEsperado.toStringAsFixed(3)) : null,
        'p_peso_real_kg': pesoReal,
        'p_borrador_id': _packingDraftId,
        'p_usuario': _usuarioRf(),
        if (_motivoFaltantePack != null) 'p_motivo_faltante': _motivoFaltantePack,
      });
    } catch (e) {
      if (mounted) setState(() {
        _guardandoPackingLpn = false;
        // En traslado el faltante se confirma justo antes de cerrar: si falla, se vuelve a pedir
        if (_packingEsTraslado) _motivoFaltantePack = null;
      });
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('El packing NO se cerró', style: TextStyle(fontWeight: FontWeight.bold)),
            content: Text('${_mensajeError(e)}\n\nNo se perdió nada: revise y vuelva a presionar CERRAR PACKING.'),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ENTENDIDO'))],
          ),
        );
      }
      return;
    }

    // Etiquetas 15x10: directo a la Zebra si la Estación de impresión está encendida (script 87);
    // si no, el PDF de siempre. El error de impresión nunca deshace el cierre.
    final lpnEtiqueta = lpnMaster.isNotEmpty ? lpnMaster : 'PK-${numOvStr.replaceAll(' ', '')}';
    // Traslados: cada pallet ya imprimió su etiqueta de contenido al cerrarlo → no se repiten aquí
    bool enZebra = _packingEsTraslado;
    String avisoZebra = '';
    if (!_packingEsTraslado) {
      try {
        final r = await supabase.rpc('wms_impresion_packing', params: {
          'p_ov': numOvStr,
          'p_lpn': lpnEtiqueta,
          'p_cliente': clienteStr,
          'p_comuna': comunaStr,
          'p_tipo': _tipoEmpaquePack,
          'p_bultos': bultos,
          'p_mesa': _mesaPackingActiva,
          'p_usuario': _usuarioRf(),
        });
        enZebra = r is Map && r['encolado'] == true;
        if (enZebra) avisoZebra = ' Etiquetas enviadas a la Zebra ${r['estacion'] ?? ''}.';
      } catch (_) {
        enZebra = false;   // sin script 87 o sin conexión: PDF
      }
    }
    if (!enZebra) {
      try {
        await generarPdfEtiquetaPackingBultos15x10(
          lpn: lpnEtiqueta,
          numeroOv: numOvStr,
          cliente: clienteStr,
          comuna: comunaStr,
          tipoEmpaque: _tipoEmpaquePack,
          totalBultos: bultos,
        );
      } catch (e) {
        _notificar('Packing cerrado, pero no se pudieron imprimir las etiquetas: ${_mensajeError(e)}', color: Colors.orange);
      }
    }

    _notificar(
      (_packingEsTraslado
          ? (_motivoFaltantePack != null
              ? 'Packing cerrado CON FALTANTE. $numOvStr quedó LISTA PARA CARGA ($bultos pallets); el PC verá la alerta.'
              : '¡Packing cerrado! $numOvStr quedó LISTA PARA CARGA ($bultos pallets). Súbala en Carga de camión.')
          : (_motivoFaltantePack != null
              ? 'Packing cerrado CON FALTANTE. OV $numOvStr: $bultos bultos a facturación; el PC verá la alerta.'
              : '¡Packing cerrado! OV $numOvStr: $bultos bultos enviados a FACTURACIÓN.')) + avisoZebra,
      color: const Color(0xFF047857),
    );
    if (mounted) {
      setState(() => _guardandoPackingLpn = false);
      _cambiarOrdenPacking();
    }
  }

  /// Pide el motivo para cerrar con faltante y pasa a los datos del despacho.
  Future<void> _pedirCierreConFaltante() async {
    final faltantes = _lineasAuditoriaPacking.map((raw) {
      final l = raw as Map;
      final id = (l['id_detalle'] as num?)?.toInt() ?? 0;
      final hecho = _packingEsTraslado ? _cantidadSkuYaDistribuidaEnPallets(id) : (_verificadoBultos[id] ?? 0);
      final f = _esperadoPacking(l) - hecho;
      return f > 0 ? '${l['sku']}: faltan $f de ${_esperadoPacking(l)} UN' : null;
    }).whereType<String>().toList();
    if (_packingEsTraslado && _lpnConsolidadoMapa.isNotEmpty) {
      _notificar('Cierre primero el pallet actual (${_txtLpnConsolidadoPack.text}).', color: Colors.orange);
      return;
    }
    if (_packingEsTraslado && _palletsPackingCerrados.isEmpty) {
      _notificar('No hay pallets cerrados: arme al menos un pallet antes de cerrar.', color: Colors.orange);
      return;
    }
    final totalFaltante = _saldoUnidadesPacking();
    const motivos = ['No estaba en lo pickeado', 'Producto dañado', 'Producto vencido o lote incorrecto', 'Otro'];
    String? motivo;
    final txtOtro = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: const Text('Cerrar con faltante', style: TextStyle(fontWeight: FontWeight.bold)),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Faltan $totalFaltante UN en ${faltantes.length} SKU'
              '${_packingEsTraslado ? ' · salen ${_palletsPackingCerrados.length} pallet(s)' : ''}:',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          ...faltantes.map((f) => Text('• $f', style: const TextStyle(fontSize: 12.5))),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: motivo, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Motivo *'),
            items: motivos.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
            onChanged: (v) => setD(() => motivo = v),
          ),
          if (motivo == 'Otro') TextField(controller: txtOtro, decoration: const InputDecoration(labelText: 'Detalle del motivo')),
          const SizedBox(height: 10),
          const Text('La orden saldrá incompleta y el PC lo mostrará como alerta para revisar el stock.',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF92400E))),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCELAR')),
          ElevatedButton(
            onPressed: motivo == null ? null : () {
              final m = motivo == 'Otro' ? txtOtro.text.trim() : motivo!;
              if (m.isEmpty) return;
              Navigator.pop(ctx, m);
            },
            child: const Text('CONTINUAR CON FALTANTE'),
          ),
        ],
      )),
    );
    if (res == null) return;
    if (_packingEsTraslado) {
      // Traslado: no hay paso de datos de despacho; se cierra con los pallets armados
      setState(() => _motivoFaltantePack = res);
      await _cerrarPackingYConsolidarLpn(soloEtiquetaLpn: false);
      return;
    }
    setState(() {
      _motivoFaltantePack = res;
      _pasoPackingLpn = 4;
    });
  }

  /// Packing por BULTOS en dos pasos: 1) verificar productos  2) datos del despacho y cierre.
  Widget _construirVistaPackingBultos(Widget cabecera) {
    final saldo = _saldoUnidadesPacking();
    final pendientes = _skusPendientesPacking();
    final totalEsperado = _lineasAuditoriaPacking.fold<int>(0, (a, r) => a + _esperadoPacking(r as Map));
    final verificadas = totalEsperado - saldo;

    if (_pasoPackingLpn == 3) {
      final completo = pendientes == 0 && totalEsperado > 0;
      return Column(children: [
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 12), children: [
          cabecera, const SizedBox(height: 10),
          _TarjetaMovil(borderColor: const Color(0xFF14B8A6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('PASO 1 DE 2 · VERIFICAR PRODUCTOS  ($verificadas/$totalEsperado UN)',
                style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF0F766E))),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: totalEsperado == 0 ? 0.0 : verificadas / totalEsperado, minHeight: 6,
                color: const Color(0xFF0F766E), backgroundColor: const Color(0xFFE2E8F0)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: TextField(controller: _txtScanAuditoriaPack, autofocus: true,
                textCapitalization: TextCapitalization.characters, inputFormatters: [UpperCaseTextFormatter()],
                onSubmitted: (_) => _procesarEscaneoBultos(),
                decoration: const InputDecoration(labelText: 'Escanear SKU / EAN / GS1', prefixIcon: Icon(Icons.barcode_reader)))),
              const SizedBox(width: 8),
              ElevatedButton(onPressed: () async {
                await _escanearParaCampo(_txtScanAuditoriaPack, 'Escanear producto');
                if (_txtScanAuditoriaPack.text.isNotEmpty) await _procesarEscaneoBultos();
              }, child: const Icon(Icons.qr_code_scanner)),
            ]),
            const SizedBox(height: 8),
        ..._lineasAuditoriaPacking.map((raw) {
          final l = raw as Map;
          final id = (l['id_detalle'] as num?)?.toInt() ?? 0;
          final esp = _esperadoPacking(l);
          final ver = _verificadoBultos[id] ?? 0;
          final ok = esp > 0 && ver >= esp;
          final quiebre = esp == 0;
          final color = quiebre ? const Color(0xFF94A3B8) : ok ? const Color(0xFF047857) : const Color(0xFFB45309);
          return InkWell(
            onTap: quiebre ? null : () => _avisarSoloEscaneo((l['sku'] ?? '').toString()),
            onLongPress: ver > 0 ? () => setState(() { _verificadoBultos.remove(id); _lotesVerificadosBultos.remove(id); }) : null,
            child: Container(
              margin: const EdgeInsets.only(bottom: 6), padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(color: ok ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8), border: Border.all(color: color.withOpacity(.5))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(quiebre ? Icons.remove_circle_outline : ok ? Icons.check_circle : Icons.radio_button_unchecked, color: color, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${l['sku']} · ${l['descripcion']}', maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold))),
                  Text(quiebre ? 'QUIEBRE' : '$ver / $esp UN', style: TextStyle(fontWeight: FontWeight.w900, color: color, fontSize: 11.5)),
                ]),
                // Lotes confirmados (en ámbar si no coinciden con lo pickeado)
                if ((_lotesVerificadosBultos[id] ?? {}).isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 4, children: (_lotesVerificadosBultos[id] ?? {}).entries.map((e) {
                    final p = e.key.split('|');
                    final distinto = !_lotesPickeadosPendientes(l).any((o) => o['clave'] == e.key);
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: distinto ? const Color(0xFFFEF3C7) : const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text('${distinto ? '⚠ ' : ''}Lote ${p[0]} · vence ${p[1]} · ${e.value} UN',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold,
                              color: distinto ? const Color(0xFF92400E) : const Color(0xFF166534))),
                    );
                  }).toList()),
                ],
              ]),
            ),
          );
        }),
            const Text('Toque una línea para confirmar lote, vencimiento y cantidad · mantenga presionado para reiniciarla.',
                style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
          ])),
        ])),
        // Barra fija de acciones del paso 1
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
          decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 6)]),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: double.infinity, height: 50, child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFFCBD5E1)),
              onPressed: completo ? () => setState(() { _motivoFaltantePack = null; _pasoPackingLpn = 4; }) : null,
              icon: const Icon(Icons.arrow_forward_rounded),
              label: Text(completo ? 'CONTINUAR A DATOS DEL DESPACHO' : 'FALTAN $saldo UN POR VERIFICAR'),
            )),
            if (!completo && verificadas > 0)
              TextButton.icon(
                onPressed: _pedirCierreConFaltante,
                icon: const Icon(Icons.report_problem_outlined, color: Color(0xFFB45309)),
                label: const Text('Cerrar con faltante…', style: TextStyle(color: Color(0xFFB45309), fontWeight: FontWeight.bold)),
              ),
          ]),
        ),
      ]);
    }

    // ---------- PASO 2: datos del despacho ----------
    final pesoEsperado = _pesoEsperadoPackingKg();
    final sinPeso = _lineasSinPeso();
    final pesoReal = double.tryParse(_txtPesoRealPack.text.trim().replaceAll(',', '.'));
    final bultos = int.tryParse(_txtCantidadBultosPack.text.trim()) ?? 0;
    final listo = bultos >= 1 && !_guardandoPackingLpn;
    final skuVerificados = _lineasAuditoriaPacking.where((r) => (_verificadoBultos[((r as Map)['id_detalle'] as num?)?.toInt() ?? 0] ?? 0) > 0).length;
    String? avisoPeso;
    if (pesoReal != null && pesoEsperado > 0) {
      final dif = (pesoReal - pesoEsperado) / pesoEsperado * 100;
      if (dif.abs() > 25) avisoPeso = 'Diferencia de ${dif.toStringAsFixed(0)}% con el peso aproximado';
    }
    return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 86), children: [
      cabecera, const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _motivoFaltantePack != null ? const Color(0xFFFEF3C7) : const Color(0xFFF0FDF4),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _motivoFaltantePack != null ? const Color(0xFFF59E0B) : const Color(0xFF22C55E)),
        ),
        child: Row(children: [
          Icon(_motivoFaltantePack != null ? Icons.report_problem_outlined : Icons.verified_rounded,
              color: _motivoFaltantePack != null ? const Color(0xFFB45309) : const Color(0xFF15803D)),
          const SizedBox(width: 10),
          Expanded(child: Text(
            _motivoFaltantePack != null
                ? 'PASO 2 DE 2 · $verificadas de $totalEsperado UN ($skuVerificados SKU). Sale CON FALTANTE: $_motivoFaltantePack'
                : 'PASO 2 DE 2 · $verificadas UN verificadas ($skuVerificados SKU)',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5))),
          TextButton(onPressed: () => setState(() => _pasoPackingLpn = 3), child: const Text('VOLVER')),
        ]),
      ),
      const SizedBox(height: 10),
      // 2. Datos del despacho
      _TarjetaMovil(borderColor: const Color(0xFF0284C7), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('DATOS DEL DESPACHO', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF0369A1))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: TextField(controller: _txtCantidadBultosPack, keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'N° de bultos *', prefixIcon: Icon(Icons.all_inbox_rounded)))),
          const SizedBox(width: 8),
          Expanded(child: DropdownButtonFormField<String>(
            value: const ['CAJA', 'BOLSA', 'SOBRE', 'BULTO', 'PALLET'].contains(_tipoEmpaquePack) ? _tipoEmpaquePack : 'CAJA',
            decoration: const InputDecoration(labelText: 'Tipo de empaque'),
            items: const ['CAJA', 'BOLSA', 'SOBRE', 'BULTO', 'PALLET']
                .map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
            onChanged: (v) => setState(() => _tipoEmpaquePack = v ?? 'CAJA'),
          )),
        ]),
        const SizedBox(height: 8),
        TextField(controller: _txtComunaDespachoPack, textCapitalization: TextCapitalization.characters,
            inputFormatters: [UpperCaseTextFormatter()],
            decoration: const InputDecoration(labelText: 'Comuna de destino', prefixIcon: Icon(Icons.place_outlined))),
        const SizedBox(height: 10),
        Container(
          width: double.infinity, padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(8)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(pesoEsperado > 0 ? 'Peso esperado aprox.: ${pesoEsperado.toStringAsFixed(2)} kg' : 'Peso esperado: sin datos',
                style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
            const Text('Referencial: se calcula con el peso de la Maestra SKU.',
                style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
            if (sinPeso) const Text('Hay SKU sin peso en la Maestra; el esperado puede quedar bajo.',
                style: TextStyle(fontSize: 10.5, color: Color(0xFFB45309))),
          ]),
        ),
        const SizedBox(height: 8),
        TextField(controller: _txtPesoRealPack, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: 'Peso en balanza (kg, opcional)', prefixIcon: const Icon(Icons.scale_outlined),
            helperText: avisoPeso, helperStyle: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold))),
      ])),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, height: 52, child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
            backgroundColor: _motivoFaltantePack != null ? const Color(0xFFB45309) : const Color(0xFF047857),
            foregroundColor: Colors.white, disabledBackgroundColor: const Color(0xFFCBD5E1)),
        onPressed: listo ? () => _cerrarPackingYConsolidarLpn(soloEtiquetaLpn: false) : null,
        icon: _guardandoPackingLpn
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.verified),
        label: Text(bultos < 1
            ? 'INDIQUE N° DE BULTOS'
            : (_motivoFaltantePack != null ? 'CERRAR CON FALTANTE E IMPRIMIR $bultos ETIQ.' : 'CERRAR PACKING E IMPRIMIR $bultos ETIQUETA(S)')),
      )),
    ]);
  }

  Widget _construirVistaAuditoriaPackingLpn() {
    final saldo = _saldoUnidadesPacking();
    final pendientes = _skusPendientesPacking();
    final ov = (_ovPackingCabeceraActiva?['numero_ov'] ?? '').toString().toUpperCase();
    final cliente = (_ovPackingCabeceraActiva?['cliente_nombre'] ?? 'CLIENTE').toString().toUpperCase();

    Widget cabecera() => Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        const Icon(Icons.inventory_2_rounded, color: Color(0xFF5EEAD4)), const SizedBox(width: 9),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ov, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
          Text('${(_ovPackingCabeceraActiva?['mesa_packing'] ?? '').toString().isNotEmpty ? '${_ovPackingCabeceraActiva?['mesa_packing']} · ' : ''}$cliente',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10)),
          Text('${_packingEsTraslado ? 'TRASLADO · PALLETS CON LPN' : 'DESPACHO · BULTOS'}  |  $pendientes SKU · $saldo UN pendientes',
              style: const TextStyle(color: Color(0xFF5EEAD4), fontSize: 10, fontWeight: FontWeight.bold)),
        ])),
        TextButton.icon(onPressed: _cambiarOrdenPacking, icon: const Icon(Icons.swap_horiz, color: Colors.white),
          label: const Text('CAMBIAR OV', style: TextStyle(color: Colors.white, fontSize: 10))),
      ]),
    );

    if (_pasoPackingLpn == 3 || _pasoPackingLpn == 4) return _construirVistaPackingBultos(cabecera());

    if (_pasoPackingLpn == 0) {
      return ListView(padding: const EdgeInsets.fromLTRB(12,12,12,86), children: [
        // 1. Por mesa: el picker deja cada pedido en una mesa (QR "Mesa N")
        _TarjetaMovil(borderColor: const Color(0xFF0F766E), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('MESA DE PACKING', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0F766E))),
          const SizedBox(height: 4),
          const Text('Escanee el QR de su mesa para ver los pedidos que esperan ahí.', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
          const SizedBox(height: 10),
          SizedBox(width: double.infinity, height: 50, child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
            onPressed: _cargandoMesa ? null : _escanearMesaParaPacking,
            icon: _cargandoMesa
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.table_restaurant_rounded),
            label: Text(_mesaPackingActiva == null ? 'ESCANEAR MESA' : 'CAMBIAR MESA ($_mesaPackingActiva)'),
          )),
          if (_mesaPackingActiva != null && _ordenesEnMesa.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('${_ordenesEnMesa.length} pedido(s) en $_mesaPackingActiva:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
            ..._ordenesEnMesa.map((o) => Card(
              margin: const EdgeInsets.only(top: 6),
              child: ListTile(
                dense: true,
                title: Text((o['numero_ov'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w900)),
                subtitle: Text('${o['cliente_nombre'] ?? ''}\n${o['lineas'] ?? 0} SKU · ${o['unidades'] ?? 0} UN',
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                isThreeLine: true,
                trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                onTap: () async {
                  _txtBuscarOvPacking.text = (o['numero_ov'] ?? '').toString();
                  await _buscarOrdenParaPackingPorTexto();
                },
              ),
            )),
          ],
        ])),
        const SizedBox(height: 10),
        _TarjetaMovil(borderColor: const Color(0xFF0D9488), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('O BUSCAR POR N° DE ORDEN', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0F766E))),
          const SizedBox(height: 6),
          const Text('OV: se verifican los productos y se indican bultos y peso.  OT a Concepción: cada pallet con su LPN.', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
          const SizedBox(height: 12),
          TextField(controller: _txtBuscarOvPacking, textCapitalization: TextCapitalization.characters,
            inputFormatters: [UpperCaseTextFormatter()], onSubmitted: (_) => _buscarOrdenParaPackingPorTexto(),
            decoration: InputDecoration(labelText: 'N° OV / OT', prefixIcon: const Icon(Icons.local_shipping_outlined),
              suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: () async {
                await _escanearParaCampo(_txtBuscarOvPacking, 'Escanear OV / OT');
                if (_txtBuscarOvPacking.text.isNotEmpty) await _buscarOrdenParaPackingPorTexto();
              }))),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, height: 48, child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
            onPressed: _cargandoAuditoriaPack ? null : _buscarOrdenParaPackingPorTexto,
            icon: const Icon(Icons.arrow_forward_rounded), label: const Text('CARGAR ORDEN Y CONTINUAR'))),
        ])),
      ]);
    }

    if (_pasoPackingLpn == 1) {
      return ListView(padding: const EdgeInsets.fromLTRB(12,12,12,86), children: [
        cabecera(), const SizedBox(height: 10),
        _TarjetaMovil(borderColor: const Color(0xFF14B8A6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(saldo > 0 ? 'INGRESAR LPN DEL SIGUIENTE PALLET' : 'ORDEN COMPLETAMENTE DISTRIBUIDA',
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0F766E))),
          const SizedBox(height: 6),
          if (saldo > 0) ...[
            TextField(controller: _txtLpnConsolidadoPack, autofocus: true, textCapitalization: TextCapitalization.characters,
              inputFormatters: [UpperCaseTextFormatter()], onSubmitted: (_) => _iniciarPalletPacking(),
              decoration: InputDecoration(labelText: 'Escanear / ingresar LPN', prefixIcon: const Icon(Icons.qr_code_2),
                suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner),
                  onPressed: () => _escanearParaCampo(_txtLpnConsolidadoPack, 'Escanear LPN')))),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _generarLpnConsolidadoAuto, icon: const Icon(Icons.auto_awesome), label: const Text('LPN AUTO'))),
              const SizedBox(width: 8),
              Expanded(child: ElevatedButton.icon(style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
                onPressed: _iniciarPalletPacking, icon: const Icon(Icons.inventory_2), label: const Text('INICIAR PALLET'))),
            ]),
            if (_palletsPackingCerrados.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, height: 46, child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(side: const BorderSide(color: Color(0xFFB45309), width: 1.4)),
                onPressed: _guardandoPackingLpn ? null : _pedirCierreConFaltante,
                icon: _guardandoPackingLpn
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.report_problem_outlined, color: Color(0xFFB45309)),
                label: Text('NO HAY MÁS PRODUCTO · CERRAR CON FALTANTE ($saldo UN)',
                    style: const TextStyle(color: Color(0xFFB45309), fontWeight: FontWeight.bold, fontSize: 12)),
              )),
            ],
          ] else ...[
            Text('Todos los productos están en ${_palletsPackingCerrados.length} pallet(s). Cierre el packing para dejar la OT en tránsito a Concepción.'),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, height: 48, child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
              onPressed: _guardandoPackingLpn ? null : () => _cerrarPackingYConsolidarLpn(soloEtiquetaLpn: false),
              icon: const Icon(Icons.verified), label: const Text('CERRAR PACKING (EN TRÁNSITO A CONCEPCIÓN)'))),
          ],
          if (_palletsPackingCerrados.isNotEmpty) ...[
            const Divider(height: 24),
            Text('PALLETS CERRADOS: ${_palletsPackingCerrados.length}', style: const TextStyle(fontWeight: FontWeight.bold)),
            ..._palletsPackingCerrados.entries.map((e) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check_circle, color: Color(0xFF047857)), title: Text(e.key),
              subtitle: Text('${e.value.length} SKU | ${e.value.fold<int>(0,(a,i)=>a+((i['unidades_totales'] as num?)?.toInt()??0))} UN'),
              trailing: IconButton(icon: const Icon(Icons.picture_as_pdf, color: Colors.red), onPressed: () => generarPdfContenidoPalletLpn(
                lpn: e.key, numeroOv: ov, cliente: cliente, comuna: _txtComunaDespachoPack.text, lineas: e.value)))),
          ],
        ])),
      ]);
    }

    final lpn = _txtLpnConsolidadoPack.text.trim().toUpperCase();
    return ListView(padding: const EdgeInsets.fromLTRB(12,12,12,86), children: [
      cabecera(), const SizedBox(height: 10),
      _TarjetaMovil(borderColor: const Color(0xFF14B8A6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Icon(Icons.inventory_2, color: Color(0xFF0F766E)), const SizedBox(width: 8),
          Expanded(child: Text('PALLET ACTUAL: $lpn', style: const TextStyle(fontWeight: FontWeight.w900))),
          TextButton(onPressed: _lpnConsolidadoMapa.isEmpty ? () => setState(() => _pasoPackingLpn = 1) : null, child: const Text('CAMBIAR LPN'))]),
        const SizedBox(height: 8),
        Row(children: [Expanded(child: TextField(controller: _txtScanAuditoriaPack, autofocus: true,
          textCapitalization: TextCapitalization.characters, inputFormatters: [UpperCaseTextFormatter()],
          onSubmitted: (_) => _procesarEscaneoAuditoriaPacking(),
          decoration: const InputDecoration(labelText: 'Escanear SKU / EAN para agregar', prefixIcon: Icon(Icons.barcode_reader)))),
          const SizedBox(width: 8), ElevatedButton(onPressed: () async {
            await _escanearParaCampo(_txtScanAuditoriaPack, 'Escanear producto');
            if (_txtScanAuditoriaPack.text.isNotEmpty) await _procesarEscaneoAuditoriaPacking();
          }, child: const Icon(Icons.qr_code_scanner))]),
        SwitchListTile(
          dense: true, contentPadding: EdgeInsets.zero,
          value: _cajaPorCajaPack,
          onChanged: (v) => setState(() => _cajaPorCajaPack = v),
          title: const Text('Caja por caja', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          subtitle: Text(_cajaPorCajaPack
              ? 'Cada caja escaneada suma 1 caja. Confirme su fecha (o sáquele una foto) y el lote se toma solo.'
              : 'Al escanear se propone todo el saldo del SKU de una vez.', style: const TextStyle(fontSize: 11)),
        ),
      ])),
      const SizedBox(height: 10),
      _TarjetaMovil(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('PRODUCTOS PENDIENTES', style: TextStyle(fontWeight: FontWeight.bold)), const SizedBox(height: 8),
        ..._lineasAuditoriaPacking.map((raw) {
          final l = raw as Map; final id=(l['id_detalle'] as num?)?.toInt()??0; final sol=_esperadoPacking(l);
          final dist=_cantidadSkuYaDistribuidaEnPallets(id); final pend=(sol-dist).clamp(0,sol);
          if (pend<=0) return const SizedBox.shrink();
          return InkWell(onTap: () => _avisarSoloEscaneo((l['sku'] ?? '').toString()), child: Container(margin: const EdgeInsets.only(bottom: 7), padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFCBD5E1))),
            child: Row(children: [const Icon(Icons.qr_code_scanner, color: Color(0xFF0F766E)), const SizedBox(width: 8),
              Expanded(child: Text('${l['sku']} - ${l['descripcion']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
              Text('SALDO $pend UN', style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFFB45309), fontSize: 11))])));
        }),
        if (_lpnConsolidadoMapa.isNotEmpty) ...[
          const Divider(height: 22), const Text('CONTENIDO DEL PALLET', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF047857))),
          ..._lpnConsolidadoMapa.values.map((raw) { final i=raw as Map; return ListTile(dense:true, contentPadding:EdgeInsets.zero,
            leading:const Icon(Icons.check_circle_outline,color:Color(0xFF047857)), title:Text('${i['sku']} - ${i['descripcion']}',style:const TextStyle(fontSize:11,fontWeight:FontWeight.bold)),
            subtitle:Text(
              ((i['displays'] as num?)?.toInt() ?? 0) > 0
                  ? '${i['cajas'] ?? 0} caja(s) + ${i['displays']} display(s) | ${i['unidades_totales']} UN | Lote ${i['lote']} | Venc: ${i['fecha_vencimiento_cl'] ?? 'S/F'}'
                  : '${i['cajas'] ?? 0} caja(s) | ${i['unidades_totales']} UN | Lote ${i['lote']} | Venc: ${i['fecha_vencimiento_cl'] ?? 'S/F'}',
              style:const TextStyle(fontSize:10))); }),
        ],
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, height: 48, child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
          onPressed: _lpnConsolidadoMapa.isEmpty ? null : _cerrarPalletActualYCrearOtro,
          icon: const Icon(Icons.print), label: const Text('CERRAR PALLET, IMPRIMIR ETIQUETA Y PEDIR OTRO LPN'))),
      ])),
    ]);
  }
}
