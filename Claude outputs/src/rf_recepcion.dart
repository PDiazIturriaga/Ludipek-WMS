// ignore_for_file: invalid_use_of_protected_member
// Recepción: maestra de ubicaciones, escáner, SKU y pallets.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfRecepcion on _TerminalRfScreenState {
  // ===================================================================
  // CARGA Y VALIDACIÓN VISUAL DE UBICACIONES EN MAESTRA
  // ===================================================================
  Future<void> _cargarMaestraUbicaciones() async {
    try {
      final res = await leerTodoPaginado((d, h) => supabase
          .from('bodega_ubicaciones')
          .select('codigo_ubicacion')
          .eq('bodega', bodegaActiva)
          .order('codigo_ubicacion')
          .range(d, h));

      final List<String> lista = [];
      for (final fila in res) {
        final cod = (fila['codigo_ubicacion'] ?? '').toString().toUpperCase().trim();
        if (cod.isNotEmpty) {
          lista.add(cod);
        }
      }

      if (mounted) {
        setState(() {
          _maestraUbicaciones = lista;
        });
      }
    } catch (e) {
      debugPrint('Error cargando maestra de ubicaciones: $e');
    }
  }

  void _validarUbicacionPutaway(String val) {
    final ubi = _normalizarRackOCodigo(val);
    if (ubi.isEmpty) {
      setState(() {
        _colorBordeUbiPutaway = const Color(0xFFCBD5E1);
        _msjUbiPutaway = 'Escanee o digite (Ej: C01N1)';
      });
      return;
    }
    if (ubi.length >= 6) { 
      if (_maestraUbicaciones.contains(ubi)) {
        setState(() {
          _colorBordeUbiPutaway = const Color(0xFF047857); 
          _msjUbiPutaway = '✓ UBICACIÓN VÁLIDA';
        });
      } else {
        setState(() {
          _colorBordeUbiPutaway = const Color(0xFFDC2626); 
          _msjUbiPutaway = '⚠ UBICACIÓN NO EXISTE EN MAESTRA';
        });
      }
    } else {
      setState(() {
        _colorBordeUbiPutaway = const Color(0xFFD97706); 
        _msjUbiPutaway = 'Faltan caracteres (Ej: C-01-N1)';
      });
    }
  }

  void _validarUbicacionCiclico(String val) {
    final ubi = val.trim().toUpperCase();
    if (ubi.isEmpty) {
      setState(() {
        _colorBordeUbiCiclico = const Color(0xFFCBD5E1);
        _msjUbiCiclico = 'Escanee o digite (Ej: C01N1)';
      });
      return;
    }
    if (ubi.length >= 6) { 
      if (_maestraUbicaciones.contains(ubi)) {
        setState(() {
          _colorBordeUbiCiclico = const Color(0xFF047857);
          _msjUbiCiclico = '✓ UBICACIÓN VÁLIDA';
        });
      } else {
        setState(() {
          _colorBordeUbiCiclico = const Color(0xFFDC2626);
          _msjUbiCiclico = '⚠ UBICACIÓN NO EXISTE EN MAESTRA';
        });
      }
    } else {
      setState(() {
        _colorBordeUbiCiclico = const Color(0xFFD97706);
        _msjUbiCiclico = 'Faltan caracteres (Ej: C-01-N1)';
      });
    }
  }

  // Normaliza cualquier lectura de rack ("A0102", "A-1-2", "A 01 02", "RACK A-01-02") -> "A-01-02"
  // Si es un LPN o un SKU, lo conserva intacto.
  String _normalizarRackOCodigo(String raw) {
    String s = raw.trim().toUpperCase();
    if (s.isEmpty) return '';
    // Estante provisorio de Giwi (script 41): "ESTANTE GIWI", "estante_giwi" -> "ESTANTE-GIWI"
    if (s.replaceAll(RegExp(r'[\s\-_\.]'), '') == 'ESTANTEGIWI') return 'ESTANTE-GIWI';

    if (!s.startsWith('LPN') && !s.startsWith('SSCC')) {
      s = s.replaceFirst(RegExp(r'^(RACK|UBICACION|UBI|POSICION|POS)[\s:\-_]*'), '').trim();
    }

    // Ej: "A0102" o "A01N2" -> "A-01-02"
    final matchCompacto = RegExp(r'^([A-Z])(\d{2})N?(\d{1,2})$').firstMatch(s);
    if (matchCompacto != null) {
      final zona = matchCompacto.group(1)!;
      final rack = matchCompacto.group(2)!.padLeft(2, '0');
      final nivel = matchCompacto.group(3)!.padLeft(2, '0');
      return '$zona-$rack-$nivel';
    }

    // Ej: "A-01-02", "A 01 02", "A-1-2", "A-01-N2" -> "A-01-02"
    final matchSeparado = RegExp(r'^([A-Z])[\s\-_\.]+(\d{1,2})[\s\-_\.]+N?(\d{1,2})$').firstMatch(s);
    if (matchSeparado != null) {
      final zona = matchSeparado.group(1)!;
      final rack = matchSeparado.group(2)!.padLeft(2, '0');
      final nivel = matchSeparado.group(3)!.padLeft(2, '0');
      return '$zona-$rack-$nivel';
    }

    // Mezclas: "B25-01", "B-2501", "B 2501" -> "B-25-01"
    final matchMixto = RegExp(r'^([A-Z])[\s\-_\.]*(\d{2})[\s\-_\.]*N?(\d{2})$').firstMatch(s);
    if (matchMixto != null) {
      return '${matchMixto.group(1)}-${matchMixto.group(2)}-${matchMixto.group(3)}';
    }

    // Arena: "BE0312", "BE 03 12" -> "BE-03-12"
    final matchArena = RegExp(r'^(MK|ME|BE)[\s\-_\.]*(\d{2})[\s\-_\.]*(\d{2})$').firstMatch(s);
    if (matchArena != null) {
      return '${matchArena.group(1)}-${matchArena.group(2)}-${matchArena.group(3)}';
    }

    // Ej: búsqueda por rack completo "A01" o "A 01" -> "A-01"
    final matchRack = RegExp(r'^([A-Z])[\s\-_]*(\d{2})$').firstMatch(s);
    if (matchRack != null && !_maestraUbicaciones.any((u) => u == s)) {
      return '${matchRack.group(1)}-${matchRack.group(2)}';
    }

    return s;
  }

  Future<void> _escanearUbicacion(TextEditingController ctrl, bool esPutaway) async {
    final cod = await showDialog<String>(
      context: context,
      builder: (_) => const _DialogoEscanerVivo(titulo: 'Escanear Ubicación (Ej: A-01-02)'),
    );
    if (cod != null && cod.trim().isNotEmpty) {
      final String ubiLimpia = _normalizarRackOCodigo(cod);
      setState(() {
        ctrl.text = ubiLimpia;
      });
      if (esPutaway) {
        _validarUbicacionPutaway(ubiLimpia);
      } else {
        _validarUbicacionCiclico(ubiLimpia);
      }
    }
  }

  // ===================================================================
  // DIÁLOGO DE CONFIRMACIÓN PARA MANTENER DATOS
  // ===================================================================
  Future<bool> _preguntarMantenerDatos({
    required String tituloMovimiento,
    required String detalleMovimiento,
    required String camposQueSeMantienen,
  }) async {
    _notificar(tituloMovimiento, color: const Color(0xFF047857));
    final respuesta = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: Color(0xFF047857), size: 26),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tituloMovimiento,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              detalleMovimiento,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Text(
                '¿El siguiente movimiento/pallet de al lado tiene los mismos datos?\n($camposQueSeMantienen)',
                style: const TextStyle(fontSize: 12, color: Color(0xFF1E3A8A)),
              ),
            ),
          ],
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFDC2626),
              side: const BorderSide(color: Color(0xFFDC2626)),
            ),
            onPressed: () => Navigator.of(ctx).pop(false),
            icon: const Icon(Icons.cleaning_services_outlined, size: 18),
            label: const Text('LIMPIAR (NUEVO)'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF047857),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.copy_all_rounded, size: 18),
            label: const Text('MANTENER DATOS'),
          ),
        ],
      ),
    );
    return respuesta ?? false;
  }

  void _actualizarSaldoCajasAsnEnVivo() {
    final skuActual = _txtSkuDirecto.text.trim().toUpperCase();
    if (_asnActualId == null || skuActual.isEmpty) {
      _txtCajasTotalesASN.text = '0';
      return;
    }

    final linea = _lineasAsnActual.firstWhere(
      (l) => l['sku'].toString().toUpperCase() == skuActual,
      orElse: () => {},
    );

    if (linea.isEmpty) {
      _cajasEsperadasSkuActual = 0;
      _txtCajasTotalesASN.text = '0';
      return;
    }

    _cajasEsperadasSkuActual = (linea['cajas_esperadas'] as num?)?.toInt() ?? 0;
    final cajasEnBd = _cajasRecibidasBdPorSku[skuActual] ?? 0;
    final cajasEnPalletArmado = _palletEnConstruccion
        .where((item) => item['sku'].toString().toUpperCase() == skuActual)
        .fold<int>(0, (sum, item) => sum + ((item['cajas'] as int?) ?? 0));
    final cajasDigitadasAhora = int.tryParse(_txtCantAIngresar.text.trim()) ?? 0;

    final saldoRestante = _cajasEsperadasSkuActual - cajasEnBd - cajasEnPalletArmado - cajasDigitadasAhora;

    _txtCajasTotalesASN.text = saldoRestante.toString();
  }

  void _recalcularUnidadesEnVivo() {
    final cantAgregar = int.tryParse(_txtCantAIngresar.text.trim()) ?? 0;
    final mVal = (int.tryParse(_txtMultiplo.text.trim()) ?? 1).clamp(1, 999999);
    final totVal = cantAgregar * mVal;

    final pesoUnit = (_infoMedidasActiva['peso_kg'] as num?)?.toDouble() ?? 0.0;
    final alto = (_infoMedidasActiva['alto_cm'] as num?)?.toDouble() ?? 0.0;
    final ancho = (_infoMedidasActiva['ancho_cm'] as num?)?.toDouble() ?? 0.0;
    final largo = (_infoMedidasActiva['largo_cm'] as num?)?.toDouble() ?? 0.0;

    final pesoTot = (cantAgregar * pesoUnit);
    final volTot = (cantAgregar * (alto * ancho * largo)) / 1000000.0;

    var extra = '';
    if (pesoTot > 0 || volTot > 0) {
      extra = '\n📦 Peso: ${pesoTot.toStringAsFixed(2)} kg | Vol: ${volTot.toStringAsFixed(4)} m³';
    }

    setState(() {
      _actualizarSaldoCajasAsnEnVivo();
      _calculoEnVivo = 'Total a Almacenar: $totVal UN ($cantAgregar Bultos x $mVal UN)$extra';
    });
  }

  void _onChangedBusquedaSkuRecepcion(String valor) {
    _debounceSku?.cancel();
    _debounceSku = Timer(const Duration(milliseconds: 200), () {
      _buscarSugerenciasSku(valor, esRecepcion: true);
      _sincronizarSkuConMaestra(fijarSkuEnCampo: false);
    });
  }

  void _onChangedBusquedaSkuCiclico(String valor) {
    _debounceSku?.cancel();
    _debounceSku = Timer(const Duration(milliseconds: 250), () {
      _buscarSugerenciasSku(valor, esRecepcion: false);
      _sincronizarSkuCiclicoConMaestra(fijarSkuEnCampo: false);
    });
  }

  Future<void> _buscarSugerenciasSku(String rawQuery, {required bool esRecepcion}) async {
    final q = rawQuery.trim().toUpperCase();
    if (q.length < 2) {
      setState(() {
        if (esRecepcion) {
          _sugerenciasSkuRecepcion = [];
        } else {
          _sugerenciasSkuCiclico = [];
        }
      });
      return;
    }

    final Map<String, Map<String, dynamic>> mapaResultados = {};

    for (final l in _lineasAsnActual) {
      final skuAsn = (l['sku'] ?? '').toString().toUpperCase();
      final descAsn = (l['descripcion_proveedor'] ?? '').toString().toUpperCase();
      if (skuAsn.contains(q) || descAsn.contains(q)) {
        mapaResultados[skuAsn] = {
          'sku': skuAsn,
          'descripcion': descAsn.isNotEmpty ? descAsn : 'ARTÍCULO EN ASN',
          'multiplo': (l['multiplo_empaque'] as num?)?.toInt() ?? 1,
          'cajas_asn': (l['cajas_esperadas'] as num?)?.toInt() ?? 0,
          'en_asn': true,
          'termina_con': skuAsn.endsWith(q),
        };
      }
    }

    try {
      final resMaestra = await supabase
          .from('maestra_sku')
          .select('sku, codigo_barras, descripcion, multiplo')
          .or('sku.ilike.%$q%,codigo_barras.ilike.%$q%,descripcion.ilike.%$q%')
          .limit(15);

      for (final fila in resMaestra) {
        final skuM = (fila['sku'] ?? '').toString().toUpperCase();
        final descM = (fila['descripcion'] ?? '').toString().toUpperCase();
        final multM = (fila['multiplo'] as num?)?.toInt() ?? 1;

        if (mapaResultados.containsKey(skuM)) {
          if (descM.isNotEmpty) {
            mapaResultados[skuM]!['descripcion'] = descM;
          }
          mapaResultados[skuM]!['multiplo'] = multM;
        } else {
          mapaResultados[skuM] = {
            'sku': skuM,
            'descripcion': descM,
            'multiplo': multM,
            'cajas_asn': 0,
            'en_asn': false,
            'termina_con': skuM.endsWith(q),
          };
        }
      }
    } catch (_) {}

    final listaOrdenada = mapaResultados.values.toList();
    if (listaOrdenada.length == 1 && listaOrdenada.first['sku'] == q) {
      setState(() {
        if (esRecepcion) {
          _sugerenciasSkuRecepcion = [];
        } else {
          _sugerenciasSkuCiclico = [];
        }
      });
      return;
    }

    listaOrdenada.sort((a, b) {
      final aTermina = a['termina_con'] == true ? 1 : 0;
      final bTermina = b['termina_con'] == true ? 1 : 0;
      if (aTermina != bTermina) return bTermina.compareTo(aTermina);

      final aAsn = a['en_asn'] == true ? 1 : 0;
      final bAsn = b['en_asn'] == true ? 1 : 0;
      if (aAsn != bAsn) return bAsn.compareTo(aAsn);

      return a['sku'].toString().compareTo(b['sku'].toString());
    });

    if (!mounted) return;
    setState(() {
      if (esRecepcion) {
        _sugerenciasSkuRecepcion = listaOrdenada.take(6).toList();
      } else {
        _sugerenciasSkuCiclico = listaOrdenada.take(6).toList();
      }
    });
  }

  Future<void> _seleccionarSugerenciaSku(Map<String, dynamic> sug, {required bool esRecepcion}) async {
    final skuElegido = sug['sku'].toString().toUpperCase();
    if (esRecepcion) {
      setState(() {
        _txtSkuDirecto.text = skuElegido;
        _sugerenciasSkuRecepcion = [];
      });
      await _sincronizarSkuConMaestra(fijarSkuEnCampo: true);
    } else {
      setState(() {
        _cicloSkuCtrl.text = skuElegido;
        _sugerenciasSkuCiclico = [];
      });
      await _sincronizarSkuCiclicoConMaestra(fijarSkuEnCampo: true);
    }
  }

  Map<String, dynamic> _empaquetarFilaMaestra(Map<String, dynamic> fila) {
    return {
      'sku': (fila['sku'] ?? '').toString().toUpperCase(),
      'codigo_barras': (fila['codigo_barras'] ?? '').toString().toUpperCase(),
      'multiplo': ((fila['multiplo'] as num?)?.toInt() ?? 1).clamp(1, 999999),
      'unidad_medida': (fila['unidad_medida'] ?? 'UNIDAD').toString().toUpperCase(),
      'descripcion': (fila['descripcion'] ?? 'ARTÍCULO EN MAESTRA').toString().toUpperCase(),
      'peso_kg': (fila['peso_kg'] as num?)?.toDouble() ?? 0.0,
      'alto_cm': (fila['alto_cm'] as num?)?.toDouble() ?? 0.0,
      'ancho_cm': (fila['ancho_cm'] as num?)?.toDouble() ?? 0.0,
      'largo_cm': (fila['largo_cm'] as num?)?.toDouble() ?? 0.0,
      'encontrado': true,
    };
  }

  Future< Map<String, dynamic> > _resolverSkuDesdeCodigoOGtin(String rawVal) async {
    final limpio = rawVal.trim().toUpperCase();
    if (limpio.isEmpty) {
      return {'encontrado': false};
    }

    final candidatos = <String>{limpio};
    if (RegExp(r'^\d+$').hasMatch(limpio)) {
      final sinCeros = limpio.replaceFirst(RegExp(r'^0+'), '');
      if (sinCeros.isNotEmpty) {
        candidatos.add(sinCeros);
        candidatos.add(sinCeros.padLeft(13, '0'));
        candidatos.add(sinCeros.padLeft(14, '0'));
      }
    }

    // 1) SKU exacto: "7380" es el SKU 7380, aunque algún código de barras contenga "7380"
    //    (antes se buscaba primero dentro de los códigos y devolvía otro producto, ej. USA605)
    try {
      final resExacto = await supabase
          .from('maestra_sku')
          .select()
          .inFilter('sku', [limpio, '$limpio-FA'])
          .order('multiplo', ascending: false)
          .limit(1);
      if (resExacto.isNotEmpty) return _empaquetarFilaMaestra(resExacto.first);
    } catch (_) {}

    // 2) Código de barras exacto (EAN-13, DUN-14, con o sin ceros a la izquierda)
    try {
      final resCbExacto = await supabase
          .from('maestra_sku')
          .select()
          .inFilter('codigo_barras', candidatos.toList())
          .limit(1);
      if (resCbExacto.isNotEmpty) return _empaquetarFilaMaestra(resCbExacto.first);
    } catch (_) {}

    // 3) Código parcial solo si es largo (un código escaneado con dígitos extra); nunca con 3-7 caracteres
    if (limpio.length >= 8) {
      for (final cand in candidatos) {
        try {
          final resCb = await supabase
              .from('maestra_sku')
              .select()
              .ilike('codigo_barras', '%$cand%')
              .limit(1);
          if (resCb.isNotEmpty) return _empaquetarFilaMaestra(resCb.first);
        } catch (_) {}
      }
    }

    final skuBase = limpio.split('-').first.trim();
    for (final cand in {limpio, skuBase}) {
      if (cand.isEmpty) continue;
      try {
        final resSku = await supabase
            .from('maestra_sku')
            .select()
            .ilike('sku', '$cand%')
            .order('multiplo', ascending: false)
            .limit(1);
        if (resSku.isNotEmpty) return _empaquetarFilaMaestra(resSku.first);
      } catch (_) {}
    }

    return {
      'sku': limpio,
      'codigo_barras': '',
      'multiplo': 1,
      'unidad_medida': 'UNIDAD',
      'descripcion': 'NO REGISTRADO EN MAESTRA SKU',
      'peso_kg': 0.0,
      'alto_cm': 0.0,
      'ancho_cm': 0.0,
      'largo_cm': 0.0,
      'encontrado': false,
    };
  }

  Future<void> _cargarSugerenciasDeAsn(int asnId, String sku) async {
    try {
      final response = await supabase
          .from('asn_detalle')
          .select('lote_sugerido, vencimiento_sugerido_cl')
          .eq('asn_id', asnId)
          .eq('sku', sku)
          .maybeSingle();

      if (response != null && mounted) {
        final regEsFecha = RegExp(r'^\d{1,4}[\-\/\.]\d{1,2}[\-\/\.]\d{1,4}$');

        setState(() {
          _opcionesLote.clear();
          _opcionesVencimiento.clear();

          if (response['lote_sugerido'] != null && response['lote_sugerido'].toString().isNotEmpty) {
            final posiblesLotes = response['lote_sugerido']
                .toString()
                .toUpperCase()
                .split(RegExp(r'[,|]'));

            for (var item in posiblesLotes) {
              final limpio = item.trim();
              if (limpio.isEmpty || limpio == 'S/L' || limpio == 'NONE' || limpio == 'NULL') {
                continue;
              }
              // Si el dato tiene formato de fecha, pasarlo a Vencimiento y NO a Lote
              if (regEsFecha.hasMatch(limpio)) {
                final fechaNorm = (normalizarFechaSql(limpio) ?? limpio).replaceAll('-', '/');
                if (!_opcionesVencimiento.contains(fechaNorm)) {
                  _opcionesVencimiento.add(fechaNorm);
                }
              } else {
                if (!_opcionesLote.contains(limpio)) {
                  _opcionesLote.add(limpio);
                }
              }
            }
          }

          if (response['vencimiento_sugerido_cl'] != null && response['vencimiento_sugerido_cl'].toString().isNotEmpty) {
            final vencs = response['vencimiento_sugerido_cl'].toString().split(RegExp(r'[,|]'));
            for (var v in vencs) {
              v = v.trim();
              if (v.isEmpty || v == 'S/F' || v == 'NONE' || v == 'NULL') continue;
              final norm = (normalizarFechaSql(v) ?? v).replaceAll('-', '/');
              if (!_opcionesVencimiento.contains(norm)) {
                _opcionesVencimiento.add(norm);
              }
            }
          }

          // El lote lo ingresa el operador manualmente (limpiamos 'S/L' para escribir directo)
          if (_txtLote.text.trim() == 'S/L' || regEsFecha.hasMatch(_txtLote.text.trim())) {
            _txtLote.clear();
          }

          // Pre-llenar fecha de vencimiento sugerida si está disponible
          if (_opcionesVencimiento.isNotEmpty) {
            _txtVencimiento.text = _opcionesVencimiento.first;
          }
        });
      }
    } catch (e) {
      debugPrint('Error al cargar sugerencias: $e');
    }
  }

  Future<void> _sincronizarSkuCiclicoConMaestra({bool fijarSkuEnCampo = false}) async {
    final rawCodigo = _cicloSkuCtrl.text.trim().toUpperCase();
    if (rawCodigo.length < 2) {
      setState(() => _colorBordeSkuCiclico = const Color(0xFFCBD5E1));
      return;
    }

    final info = await _resolverSkuDesdeCodigoOGtin(rawCodigo);
    final esEanNumerico = RegExp(r'^\d{8,14}$').hasMatch(rawCodigo);

    if (info['encontrado'] == true) {
      if (fijarSkuEnCampo || esEanNumerico || (info['codigo_barras'].toString().isNotEmpty && rawCodigo == info['codigo_barras'])) {
        _cicloSkuCtrl.text = info['sku'];
        _sugerenciasSkuCiclico = [];
      }
      setState(() {
        _colorBordeSkuCiclico = const Color(0xFF047857);
      });
    } else {
      setState(() {
        _colorBordeSkuCiclico = const Color(0xFFD97706);
      });
    }
  }

  Future<void> _sincronizarSkuConMaestra({bool fijarSkuEnCampo = false}) async {
    final rawCodigo = _txtSkuDirecto.text.trim().toUpperCase();
    if (rawCodigo.length < 2) {
      setState(() => _colorBordeSku = const Color(0xFFCBD5E1));
      return;
    }

    final info = await _resolverSkuDesdeCodigoOGtin(rawCodigo);
    final esEanNumerico = RegExp(r'^\d{8,14}$').hasMatch(rawCodigo);

    if (info['encontrado'] == true) {
      if (fijarSkuEnCampo || esEanNumerico || (info['codigo_barras'].toString().isNotEmpty && rawCodigo == info['codigo_barras'])) {
        _txtSkuDirecto.text = info['sku'];
        _sugerenciasSkuRecepcion = [];
      }

      _infoMedidasActiva = {
        'peso_kg': info['peso_kg'],
        'alto_cm': info['alto_cm'],
        'ancho_cm': info['ancho_cm'],
        'largo_cm': info['largo_cm'],
        'unidad_medida': info['unidad_medida'],
        'descripcion': info['descripcion'],
      };

      _txtMultiplo.text = info['multiplo'].toString();
      setState(() {
        _colorBordeSku = const Color(0xFF047857);
        _infoSkuTitulo = 'SKU ${info['sku']} (${info['unidad_medida']} x${info['multiplo']})';
        _infoSkuSub = info['descripcion'].toString().length > 45
            ? info['descripcion'].toString().substring(0, 45)
            : info['descripcion'].toString();
      });

      if (_asnActualId != null) {
        await _cargarSugerenciasDeAsn(_asnActualId!, info['sku']);
      }
      _recalcularUnidadesEnVivo();
    } else {
      _infoMedidasActiva = {
        'peso_kg': 0.0,
        'alto_cm': 0.0,
        'ancho_cm': 0.0,
        'largo_cm': 0.0,
        'unidad_medida': 'UNIDAD',
        'descripcion': 'INGRESO DIRECTO',
      };
      setState(() {
        _colorBordeSku = const Color(0xFFD97706);
        _infoSkuTitulo = 'BUSCANDO / CÓDIGO: $rawCodigo';
        _infoSkuSub = 'Toque una sugerencia arriba o ingrese múltiplo manual.';
      });
      _recalcularUnidadesEnVivo();
    }
  }

  Future<void> _escanearParaCampo(TextEditingController ctrl, String titulo) async {
    final cod = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoEscanerVivo(titulo: titulo),
    );
    if (cod != null && cod.trim().isNotEmpty) {
      setState(() => ctrl.text = cod.trim().toUpperCase());
    }
  }

  Future<void> _abrirEscanerCodigoEnVivo({required String modo}) async {
    final codigoLeido = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _DialogoEscanerVivo(
        titulo: modo == 'SOLO_LPN' ? 'Escanear QR / Código de LPN' : 'Escanear QR / GS1-128 / EAN',
      ),
    );

    if (codigoLeido == null || codigoLeido.trim().isEmpty) return;
    final limpio = codigoLeido.trim().toUpperCase();

    if (modo == 'SOLO_LPN') {
      final lpnFinal = (limpio.length == 18 && RegExp(r'^\d+$').hasMatch(limpio)) ? 'SSCC-$limpio' : limpio;
      setState(() => _txtLpnManual.text = lpnFinal);
      
      // Lanzamos la validación automática
      final usado = await _validarLpnYaUsado(lpnFinal);
      if (!usado) {
        setState(() {
          _estadoGs1 = 'LPN capturado y disponible: $lpnFinal';
          _colorEstadoGs1 = const Color(0xFF047857);
        });
        _notificar('LPN validado y disponible: $lpnFinal', color: const Color(0xFF047857));
        if (_pasoRecepcion == 2) setState(() => _pasoRecepcion = 3);
      }
    } else {
      _txtScanGs1.text = limpio;
      await _procesarPistoleoGs1OEan();
    }
  }

  Future<void> _capturarEtiquetaCompletaVisionIA() async {
    try {
      final picker = ImagePicker();
      final foto = await picker.pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 1600);
      if (foto == null) return;

      setState(() {
        _estadoGs1 = 'Analizando etiqueta completa con Visión IA...';
        _colorEstadoGs1 = const Color(0xFF1D4ED8);
      });

      final bytes = await foto.readAsBytes();
      final b64 = base64Encode(bytes);
      final sesion = await asegurarSesionSupabase();

      final resp = await supabase.functions.invoke(
        kGeminiEdgeFunction,
        headers: {if (sesion != null) 'Authorization': 'Bearer ${sesion.accessToken}'},
        body: {'image_base64': b64, 'mime_type': 'image/jpeg'},
      );

      final Map<String, dynamic> bodyData = resp.data is Map<String, dynamic> ? resp.data : jsonDecode(resp.data.toString());
      if (bodyData['ok'] != true || bodyData['data'] is! Map) {
        throw Exception(bodyData['error'] ?? 'Respuesta inválida del servidor.');
      }

      final Map<String, dynamic> datos = Map<String, dynamic>.from(bodyData['data']);
      final sscc = (datos['sscc'] ?? '').toString().trim().toUpperCase();
      if (sscc.isNotEmpty && _txtLpnManual.text.isEmpty) {
        _txtLpnManual.text = 'SSCC-$sscc';
      }
      if (datos['cajas_count'] != null) {
        _txtCantAIngresar.text = (num.tryParse(datos['cajas_count'].toString())?.toInt() ?? 1).toString();
      }
      final gtin = (datos['gtin'] ?? datos['content_gtin'] ?? datos['codigo_articulo'] ?? '').toString().trim().toUpperCase();
      if (gtin.isNotEmpty) {
        _txtSkuDirecto.text = gtin;
        await _sincronizarSkuConMaestra(fijarSkuEnCampo: true);
      }
      final lote = (datos['lote'] ?? '').toString().trim().toUpperCase();
      if (lote.isNotEmpty) _txtLote.text = lote;

      final venc = (datos['vencimiento_yyyy_mm_dd'] ?? '').toString().trim();
      if (venc.isNotEmpty) {
        _txtVencimiento.text = normalizarFechaSql(venc) ?? '';
      }
      _recalcularUnidadesEnVivo();
      _notificar('Etiqueta procesada con Visión IA.', color: const Color(0xFF047857));
    } catch (ex) {
      _notificar('Error en Visión IA: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    }
  }

  Future<void> _procesarPistoleoGs1OEan() async {
    final raw = _txtScanGs1.text.trim().toUpperCase();
    if (raw.isEmpty) return;

    final datosGs1 = parsearCodigoGs1128(raw);
    if (datosGs1.isNotEmpty) {
      final campos = <String>[];
      if (datosGs1['sscc'] != null) {
        _txtLpnManual.text = 'SSCC-${datosGs1['sscc']}';
        campos.add('SSCC:${datosGs1['sscc']}');
      }
      if (datosGs1['cajas'] != null) {
        _txtCantAIngresar.text = datosGs1['cajas'].toString();
        campos.add('Cant:${datosGs1['cajas']}');
      }
      if (datosGs1['gtin'] != null) {
        _txtSkuDirecto.text = datosGs1['gtin'].toString().toUpperCase();
        await _sincronizarSkuConMaestra(fijarSkuEnCampo: true);
        campos.add('SKU:${_txtSkuDirecto.text}');
      }
      if (datosGs1['lote'] != null) {
        _txtLote.text = datosGs1['lote'].toString().toUpperCase();
        campos.add('Lote:${_txtLote.text}');
      }
      if (datosGs1['vencimiento'] != null) {
        _txtVencimiento.text = normalizarFechaSql(datosGs1['vencimiento']) ?? '';
        campos.add('Venc:${_txtVencimiento.text}');
      }
      _txtScanGs1.clear();
      _recalcularUnidadesEnVivo();
      setState(() {
        _estadoGs1 = 'GS1-128 decodificado: ${campos.join(' | ')}';
        _colorEstadoGs1 = const Color(0xFF047857);
      });
      return;
    }

    if (raw.length == 18 && RegExp(r'^\d+$').hasMatch(raw)) {
      _txtLpnManual.text = 'SSCC-$raw';
      _txtScanGs1.clear();
      _notificar('SSCC asignado a LPN: SSCC-$raw', color: const Color(0xFF047857));
      return;
    }

    _txtSkuDirecto.text = raw;
    _txtScanGs1.clear();
    await _sincronizarSkuConMaestra(fijarSkuEnCampo: true);
  }

  Future<void> _cargarAsnsActivos() async {
    try {
      final res = await supabase
          .from('asn_cabecera')
          .select()
          .neq('estado', 'COMPLETADO')
          .order('id', ascending: false)
          .limit(60);
      final filtrados = List< Map<String, dynamic> >.from(res)
          .where((r) => _perteneceABodegaActiva(r))
          .take(25)
          .toList();
      final idsDisp = {'SIN_ASN', ...filtrados.map((r) => r['id'].toString())};
      setState(() {
        _asnsCabecera = filtrados;
        if (!idsDisp.contains(_asnSeleccionadoKey)) {
          _asnSeleccionadoKey = 'SIN_ASN';
          _asnActualId = null;
          _lineasAsnActual = [];
          _cajasRecibidasBdPorSku = {};
          _resumenAsn = 'Modo Recepción Libre activo ($bodegaActiva).';
        }
      });
    } catch (ex) {
      _notificar('Error cargando ASNs: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    }
  }

  Future<void> _cargarCajasRecibidasDelAsn(int asnId) async {
    try {
      final resRec = await supabase.from('registro_recepcion').select('sku, cajas').eq('asn_id', asnId);
      final Map<String, int> mapa = {};
      for (final r in resRec) {
        final s = (r['sku'] ?? '').toString().trim().toUpperCase();
        final c = (r['cajas'] as num?)?.toInt() ?? 0;
        mapa[s] = (mapa[s] ?? 0) + c;
      }
      setState(() {
        _cajasRecibidasBdPorSku = mapa;
      });
    } catch (_) {}
  }

  Future<void> _seleccionarAsn(String? key) async {
    if (key == null) return;
    setState(() => _asnSeleccionadoKey = key);

    _limpiarFormularioRecepcion();

    setState(() {
      _txtContenedorManual.clear();
      _contenedoresOc = [];
    });
    if (key == 'SIN_ASN') {
      setState(() {
        _asnActualId = null;
        _lineasAsnActual = [];
        _cajasRecibidasBdPorSku = {};
        _resumenAsn = 'Modo Recepción Libre activo.';
      });
      return;
    }
    final id = int.tryParse(key);
    if (id == null) return;
    _asnActualId = id;
    _cargarContenedoresOc(id);
    try {
      final resDet = await supabase.from('asn_detalle').select().eq('asn_id', id).order('sku');
      await _cargarCajasRecibidasDelAsn(id);
      setState(() {
        _lineasAsnActual = List< Map<String, dynamic> >.from(resDet);
        _resumenAsn = 'Embarque activo: ${_lineasAsnActual.length} SKUs registrados.';
      });
    } catch (ex) {
      _notificar('Error leyendo ASN: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    }
  }

  /// Contenedores de la OC (uno por packing list) para elegir cuál se está recibiendo. Script 48.
  Future<void> _cargarContenedoresOc(int asnId) async {
    setState(() => _cargandoContenedoresOc = true);
    try {
      final res = await supabase.rpc('wms_app_contenedores_oc', params: {'p_asn_id': asnId});
      final lista = res is List ? res.map((e) => Map<String, dynamic>.from(e as Map)).toList() : <Map<String, dynamic>>[];
      if (!mounted || _asnActualId != asnId) return;
      setState(() {
        _contenedoresOc = lista;
        // si la OC trae un solo contenedor, queda elegido
        if (lista.length == 1 && _txtContenedorManual.text.trim().isEmpty) {
          _txtContenedorManual.text = (lista.first['contenedor'] ?? '').toString();
        }
      });
    } catch (_) {
      // sin el script 48 la recepción con OC funciona igual (contenedor escrito a mano)
    } finally {
      if (mounted) setState(() => _cargandoContenedoresOc = false);
    }
  }

  void _irPasoRecepcion(int paso) {
    if (paso >= 2) {
      final cont = _txtContenedorManual.text.trim();
      if (cont.isEmpty) {
        _notificar(
            _contenedoresOc.length > 1
                ? 'Esta OC trae ${_contenedoresOc.length} contenedores: elija cuál está recibiendo.'
                : 'Escriba el N° de contenedor o, si no lo tiene, el N° de guía de despacho.',
            color: const Color(0xFFD97706));
        return;
      }
    }
    if (paso == 4 && _palletEnConstruccion.isEmpty) {
      _notificar('Agregue al menos una línea al pallet.', color: const Color(0xFFD97706));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _pasoRecepcion = paso);
  }

  Future<void> _siguienteDesdeLpn() async {
    final lpn = _txtLpnManual.text.trim().toUpperCase();
    if (lpn.isNotEmpty && await _validarLpnYaUsado(lpn)) return;
    _irPasoRecepcion(3);
  }

  Color _colorEstadoContenedor(String estado) {
    switch (estado) {
      case 'RECIBIDO': return const Color(0xFF047857);
      case 'EN_RECEPCION': return const Color(0xFFB45309);
      case 'AGENDADO': return const Color(0xFF6D28D9);
      case 'CITA_VENCIDA': return const Color(0xFFDC2626);
      case 'PL_CARGADO': return const Color(0xFF0369A1);
      default: return const Color(0xFF64748B);
    }
  }

  String _textoEstadoContenedor(String estado) {
    switch (estado) {
      case 'RECIBIDO': return 'Recibido';
      case 'EN_RECEPCION': return 'En recepción';
      case 'AGENDADO': return 'Agendado';
      case 'CITA_VENCIDA': return 'Cita vencida';
      case 'PL_CARGADO': return 'PL cargado';
      default: return 'Sin PL';
    }
  }

  Widget _indicadorPasosRecepcion() {
    const titulos = ['OC', 'LPN', 'Productos', 'Cerrar'];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          for (var i = 0; i < titulos.length; i++) ...[
            Expanded(
              child: InkWell(
                onTap: (i + 1) < _pasoRecepcion ? () => _irPasoRecepcion(i + 1) : null,
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 13,
                      backgroundColor: _pasoRecepcion == i + 1
                          ? const Color(0xFF10B981)
                          : (_pasoRecepcion > i + 1 ? const Color(0xFF1D4ED8) : const Color(0xFF334155)),
                      child: _pasoRecepcion > i + 1
                          ? const Icon(Icons.check, size: 14, color: Colors.white)
                          : Text('${i + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                    ),
                    const SizedBox(height: 4),
                    Text(titulos[i], style: TextStyle(color: _pasoRecepcion == i + 1 ? Colors.white : const Color(0xFF94A3B8), fontSize: 11, fontWeight: _pasoRecepcion == i + 1 ? FontWeight.bold : FontWeight.normal)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Resumen fijo arriba de cada pantalla: qué OC, contenedor y LPN se están recibiendo
  Widget _resumenRecepcionActual() {
    final asn = _asnsCabecera.where((r) => r['id'].toString() == _asnSeleccionadoKey).toList();
    final oc = _asnActualId == null ? 'RECEPCIÓN LIBRE' : 'OC ${asn.isNotEmpty ? (asn.first['numero_oc'] ?? asn.first['codigo_asn'] ?? '') : _asnActualId}';
    final cont = _txtContenedorManual.text.trim().isEmpty ? 'sin contenedor' : _txtContenedorManual.text.trim().toUpperCase();
    final lpn = _txtLpnManual.text.trim().isEmpty ? 'LPN automático' : _txtLpnManual.text.trim().toUpperCase();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFBFDBFE))),
      child: Text(
        '$oc  ·  $cont${_pasoRecepcion >= 3 ? '  ·  $lpn' : ''}${_palletEnConstruccion.isNotEmpty ? '  ·  ${_palletEnConstruccion.length} línea(s) en el pallet' : ''}',
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A)),
      ),
    );
  }

  Widget _botonesNavRecepcion({VoidCallback? atras, String? textoAtras, VoidCallback? siguiente, String? textoSiguiente, IconData iconoSiguiente = Icons.arrow_forward_rounded}) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          if (atras != null)
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: atras,
                icon: const Icon(Icons.arrow_back_rounded),
                label: Text(textoAtras ?? 'ATRÁS'),
              ),
            ),
          if (atras != null && siguiente != null) const SizedBox(width: 8),
          if (siguiente != null)
            Expanded(
              flex: 2,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white, minimumSize: const Size(0, 48)),
                onPressed: siguiente,
                icon: Icon(iconoSiguiente),
                label: Text(textoSiguiente ?? 'SIGUIENTE'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _botonFinalizarRecepcion() {
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF0369A1), side: const BorderSide(color: Color(0xFF0369A1))),
        onPressed: (_finalizandoRecepcion || _guardandoPallet || _palletEnConstruccion.isNotEmpty) ? null : _finalizarRecepcionYEnviarReporte,
        icon: const Icon(Icons.forward_to_inbox_outlined),
        label: Text(_finalizandoRecepcion ? 'FINALIZANDO...' : 'TERMINÉ EL CONTENEDOR: FINALIZAR Y ENVIAR REPORTE'),
      ),
    );
  }

  void _limpiarFormularioRecepcion() {
    setState(() {
      _txtSkuDirecto.clear();
      _txtLote.text = 'S/L';
      _txtVencimiento.clear();
      _cajasEsperadasSkuActual = 0;
      _txtCajasTotalesASN.text = '0';
      _txtCantAIngresar.text = '1';
      _opcionesLote.clear();
      _opcionesVencimiento.clear();
      _sugerenciasSkuRecepcion.clear();
      _colorBordeSku = const Color(0xFFCBD5E1);
      _infoSkuTitulo = 'Esperando lectura de artículo.';
      _infoSkuSub = 'Escriba los últimos 3-4 dígitos del SKU o escanee el código.';
      _recalcularUnidadesEnVivo();
    });
  }

  Future<bool> _validarLpnYaUsado(String lpnRaw) async {
    final lpn = lpnRaw.trim().toUpperCase();
    if (lpn.isEmpty) return false;

    try {
      // Cruzamos con Recepciones y con Inventario activo
      final resRec = await supabase.from('registro_recepcion').select('lpn').eq('lpn', lpn).limit(1);
      final resInv = await supabase.from('bodega_inventario_ubicacion').select('lpn').eq('lpn', lpn).limit(1);

      if (resRec.isNotEmpty || resInv.isNotEmpty) {
        _notificar('BLOQUEO: El LPN $lpn ya fue ingresado antes. Por favor, destruya esa etiqueta y use una nueva.', color: const Color(0xFFDC2626));
        setState(() {
          _txtLpnManual.clear(); // Se lo borramos automáticamente para que no pueda seguir
          _estadoGs1 = 'Error Crítico: LPN $lpn ya está en uso.';
          _colorEstadoGs1 = const Color(0xFFDC2626);
        });
        return true; // Sí, está usado
      }
    } catch (_) {}
    return false; // Libre para usar
  }

  Future<void> _agregarLineaAlPallet() async {
    final skuUsar = _txtSkuDirecto.text.trim().toUpperCase();
    if (skuUsar.isEmpty) {
      _notificar('Escanee o ingrese un SKU válido.', color: const Color(0xFFD97706));
      return;
    }

    // Contenedor o guía obligatorio en toda recepción (con o sin OC): así cada LPN queda asociado a su contenedor
    if (_txtContenedorManual.text.trim().isEmpty) {
      _notificar('Ingrese el N° de contenedor o de guía antes de agregar productos.', color: const Color(0xFFD97706));
      return;
    }

    // BLOQUEO 1: No permitir mezclar SKUs distintos en el mismo LPN (Pallet Mono-SKU)
    final bool tieneOtroSku = _palletEnConstruccion.any(
      (item) => item['sku'].toString().trim().toUpperCase() != skuUsar,
    );
    if (tieneOtroSku) {
      final skuExistente = _palletEnConstruccion.first['sku'];
      _notificar(
        'BLOQUEO: No se permite mezclar SKUs en el mismo LPN. Este pallet ya contiene $skuExistente.',
        color: const Color(0xFFDC2626),
      );
      return;
    }

    final loteBase = _txtLote.text.trim().isEmpty ? 'S/L' : _txtLote.text.trim().toUpperCase();

    // BLOQUEO 2: Permitir varios lotes del mismo SKU, bloqueando solo si repite el MISMO Lote
    final bool loteDuplicado = _palletEnConstruccion.any((item) {
      final skuItem = item['sku'].toString().trim().toUpperCase();
      final loteItemLimpio = item['lote'].toString().split('|').first.trim().toUpperCase();
      return skuItem == skuUsar && loteItemLimpio == loteBase;
    });
    if (loteDuplicado) {
      _notificar(
        'BLOQUEO: El Lote $loteBase del SKU $skuUsar ya fue agregado a este LPN. Ingrese el otro lote o elimine la línea inferior si desea corregir la cantidad.',
        color: const Color(0xFFDC2626),
      );
      return;
    }

    if (!_embalajeOk && _estadoCalidad == 'LIBERADO') {
      _notificar('Si el embalaje tiene daños, seleccione CUARENTENA o RECHAZADO.', color: const Color(0xFFD97706));
      return;
    }

    final cantAgregar = int.tryParse(_txtCantAIngresar.text.trim()) ?? 0;
    final multInt = (int.tryParse(_txtMultiplo.text.trim()) ?? 1).clamp(1, 999999);
    final unidTotales = cantAgregar * multInt;

    if (unidTotales <= 0) {
      _notificar('La cantidad de cajas debe ser mayor a 0.', color: const Color(0xFFD97706));
      return;
    }

    final loteFinal = _estadoCalidad == 'LIBERADO' ? loteBase : '$loteBase|QA:$_estadoCalidad';
    final vencStr = normalizarFechaSql(_txtVencimiento.text);
    final descActiva = (_infoMedidasActiva['descripcion'] ?? 'INGRESO DIRECTO').toString().toUpperCase();

    setState(() {
      _palletEnConstruccion.add({
        'asn_id': _asnActualId,
        'sku': skuUsar,
        'codigo_barras_escaneado': skuUsar,
        'lote': loteFinal,
        'fecha_vencimiento_cl': vencStr,
        'multiplo_aplicado': multInt,
        'cajas': cantAgregar,
        'unidades_sueltas': 0,
        'unidades_totales': unidTotales,
        'descripcion_pdf': descActiva,
      });
      // Dejar el campo Lote limpio por si necesitas digitar un segundo lote del mismo SKU
      _txtLote.clear();
    });

    _recalcularUnidadesEnVivo();
    _notificar(
      'Lote $loteBase agregado ($skuUsar - $unidTotales UN). Puede agregar otro lote del mismo SKU o cerrar el pallet.',
      color: const Color(0xFF047857),
    );
  }

  /// Fin del contenedor: el reporte de recepción física sale solo por correo a los destinatarios
  /// configurados en el PC (Recepción > Panel de recepciones). Script 46.
  Future<void> _finalizarRecepcionYEnviarReporte() async {
    if (_finalizandoRecepcion) return;
    final contenedor = _txtContenedorManual.text.trim().toUpperCase();
    if (_asnActualId == null && contenedor.isEmpty) {
      _notificar('Ingrese el N° de contenedor de la recepción libre.', color: const Color(0xFFD97706));
      return;
    }
    if (_palletEnConstruccion.isNotEmpty) {
      _notificar('Primero cierre el pallet que está armando.', color: const Color(0xFFD97706));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Finalizar recepción'),
        content: Text(_asnActualId != null
            ? '¿Terminó de recibir todo lo de esta OC/PL? Se enviará el reporte de recepción física por correo.'
            : '¿Terminó de recibir el contenedor $contenedor? Se enviará el reporte de recepción física por correo.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('FINALIZAR Y ENVIAR')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _finalizandoRecepcion = true);
    try {
      final res = await supabase.rpc('wms_recepcion_finalizar', params: {
        'p_bodega': bodegaActiva,
        'p_asn_id': _asnActualId,
        'p_contenedor': _asnActualId == null ? contenedor : null,
        'p_usuario': _usuarioRf(),
      });
      final m = res is Map ? res : <String, dynamic>{};
      final dest = int.tryParse('${m['destinatarios'] ?? 0}') ?? 0;
      _notificar(
          dest > 0
              ? 'Recepción finalizada (${m['pallets'] ?? 0} pallets). El reporte se enviará a $dest destinatario(s).'
              : 'Recepción finalizada. El reporte queda en cola: falta agregar destinatarios en el PC.',
          color: dest > 0 ? const Color(0xFF047857) : const Color(0xFFD97706));
    } catch (e) {
      final t = e.toString();
      _notificar(
          t.contains('PGRST202') || t.contains('Could not find')
              ? 'Falta actualizar la base (script 46). Avise al administrador.'
              : 'No se pudo finalizar: ${t.replaceAll('WMS: ', '')}',
          color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _finalizandoRecepcion = false);
    }
  }

  Future<void> _confirmarYCerrarPallet() async {
    if (_palletEnConstruccion.isEmpty || _guardandoPallet) return;
    setState(() => _guardandoPallet = true);
    try {
      await _confirmarYCerrarPalletInterno();
    } finally {
      if (mounted) setState(() => _guardandoPallet = false);
    }
  }

  Future<void> _confirmarYCerrarPalletInterno() async {
    if (_txtContenedorManual.text.trim().isEmpty) {
      _notificar('Ingrese el N° de contenedor o de guía antes de cerrar el pallet.', color: const Color(0xFFD97706));
      return;
    }

    final lpnEscrito = _txtLpnManual.text.trim().toUpperCase();
    // El LPN pre-impreso se validaba solo al presionar Enter: ahora se valida siempre al cerrar
    if (lpnEscrito.isNotEmpty && await _validarLpnYaUsado(lpnEscrito)) return;
    final nuevoLpn = lpnEscrito.isNotEmpty
        ? lpnEscrito
        : 'LPN-${DateFormat('yyMMdd-HHmmss').format(DateTime.now())}';

    // Contenedor o guía escrito/elegido por el operador (obligatorio; ya no se genera 'PO-id' automático)
    final contenedorStr = _txtContenedorManual.text.trim().toUpperCase();

    final ultimaLinea = Map<String, dynamic>.from(_palletEnConstruccion.last);
    final lineas = _palletEnConstruccion.map((item) => {
      'sku': item['sku'],
      'lote': item['lote'],
      'fecha_vencimiento': item['fecha_vencimiento_cl'],
      'cajas': item['cajas'],
      'multiplo': item['multiplo_aplicado'],
      'unidades_sueltas': item['unidades_sueltas'] ?? 0,
      'unidades_totales': item['unidades_totales'],
      'codigo_barras': item['codigo_barras_escaneado'],
    }).toList();

    try {
      // UNA transacción en el servidor: valida LPN único, SKU en maestra, fechas y cantidades,
      // registra la recepción, escribe el kardex y actualiza el avance de la OC (trigger).
      await supabase.rpc('wms_cerrar_pallet_recepcion', params: {
        'p_bodega': bodegaActiva,
        'p_lpn': nuevoLpn,
        'p_lineas': lineas,
        'p_asn_id': _asnActualId,
        'p_contenedor': contenedorStr,
        'p_usuario': _usuarioRf(),
      });
      for (final item in _palletEnConstruccion) {
        item['lpn'] = nuevoLpn;
      }
      if (_asnActualId != null) {
        await _cargarCajasRecibidasDelAsn(_asnActualId!);
      }

      final copiaPdf = List< Map<String, dynamic> >.from(_palletEnConstruccion);

      setState(() {
        _palletEnConstruccion.clear();
        _txtLpnManual.clear();
      });

      await generarPdfRecepcion15x10(nuevoLpn, copiaPdf);

      if (!mounted) return;
      final mantener = await _preguntarMantenerDatos(
        tituloMovimiento: 'Pallet $nuevoLpn Cerrado ($contenedorStr)',
        detalleMovimiento: 'LPN $nuevoLpn registrado el ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}.\nSKU: ${ultimaLinea['sku']} (${ultimaLinea['cajas']} Cj)',
        camposQueSeMantienen: 'Contenedor ($contenedorStr), SKU ${ultimaLinea['sku']}, Lote y Vencimiento',
      );

      if (mounted) setState(() => _pasoRecepcion = 2);   // siguiente pallet: escanear el próximo LPN
      if (_asnActualId != null) _cargarContenedoresOc(_asnActualId!);
      if (mantener) {
        setState(() {
          _txtSkuDirecto.text = ultimaLinea['sku'].toString();
          _txtCantAIngresar.text = ultimaLinea['cajas'].toString();
          _txtMultiplo.text = ultimaLinea['multiplo_aplicado'].toString();
          // El estado QA se separa con "|"; cortar por "-" truncaba lotes como "L-2024"
          _txtLote.text = ultimaLinea['lote'].toString().split('|').first;
          _txtVencimiento.text = (ultimaLinea['fecha_vencimiento_cl'] ?? '').toString();
        });
        await _sincronizarSkuConMaestra(fijarSkuEnCampo: true);
      } else {
        _limpiarFormularioRecepcion();
      }
    } catch (ex) {
      _notificar('No se guardó el pallet: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    }
  }
}
