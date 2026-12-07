// ignore_for_file: invalid_use_of_protected_member
// Picking normal, farmacia y OT a Concepción.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfPicking on _TerminalRfScreenState {
  // Ordenador oficial por Marca: 1° Churu/Inaba -> 2° Ferall -> 3° Giwi -> 4° Arenas -> 5° Resto (y SKU de menor a mayor)
  int _obtenerPrioridadMarcaPicking(Map linea) {
    final sku = (linea['sku'] ?? '').toString().toUpperCase().trim();
    final marca = (linea['marca'] ?? '').toString().toUpperCase().trim();
    final desc = (linea['descripcion'] ?? '').toString().toUpperCase().trim();
    final texto = '$sku $marca $desc';

    if (texto.contains('CHURU') || texto.contains('INABA') || sku.startsWith('USA') || sku.startsWith('USD')) {
      return 1;
    }
    if (texto.contains('FERALL') || sku.startsWith('FER')) {
      return 2;
    }
    if (texto.contains('GIGWI') || texto.contains('GIWI') || sku.startsWith('GIG') || sku.startsWith('GIW')) {
      return 3;
    }
    if (texto.contains('ARENA') || texto.contains('SANITARIA') || texto.contains('LITTER')) {
      return 4;
    }
    return 5;
  }

  String _etiquetaGrupoMarca(Map linea) {
    final p = _obtenerPrioridadMarcaPicking(linea);
    if (p == 1) return '1. CHURU / INABA';
    if (p == 2) return '2. FERALL';
    if (p == 3) return '3. GIWI / GIGWI';
    if (p == 4) return '4. ARENAS';
    return '5. OTRAS MARCAS';
  }

  /// [tramo, posición, nivel] en la ruta; null si la ubicación no es de los racks A..H
  List<int>? _claveRutaPicking(Map linea) {
    final u = (linea['ubicacion_picking'] ?? '').toString().trim().toUpperCase();
    final m = _TerminalRfScreenState._reUbicRack.firstMatch(u);
    if (m == null) return null;
    final rack = _TerminalRfScreenState._rutaRacks.indexOf(m.group(1)!);
    final pos = int.parse(m.group(2)!);
    final nivel = int.parse(m.group(3)!);
    final subiendo = rack % 2 == 0;            // H, F, D, B se recorren subiendo; G, E, C, A bajando
    return [rack, subiendo ? pos : -pos, nivel];
  }

  /// Ordena la lista según el recorrido de la bodega. Lo que no está en los racks A..H
  /// (farmacia, arena, otras zonas o sin ubicación) va al final, por marca y SKU.
  void _ordenarLineasPorRuta(List lista) {
    if (!bodegaActiva.toUpperCase().contains('SANTIAGO')) {
      _ordenarLineasPorMarcaYSku(lista);
      return;
    }
    _ordenarLineasPorMarcaYSku(lista);              // desempate estable: marca y SKU
    final indice = <Object, int>{for (int i = 0; i < lista.length; i++) lista[i] as Object: i};
    lista.sort((a, b) {
      final kA = _claveRutaPicking(a as Map);
      final kB = _claveRutaPicking(b as Map);
      if (kA == null && kB == null) return indice[a]!.compareTo(indice[b]!);
      if (kA == null) return 1;
      if (kB == null) return -1;
      for (int i = 0; i < 3; i++) {
        if (kA[i] != kB[i]) return kA[i].compareTo(kB[i]);
      }
      return indice[a]!.compareTo(indice[b]!);
    });
  }

  void _ordenarLineasPorMarcaYSku(List lista) {
    lista.sort((a, b) {
      final mA = a as Map;
      final mB = b as Map;
      final pA = _obtenerPrioridadMarcaPicking(mA);
      final pB = _obtenerPrioridadMarcaPicking(mB);
      if (pA != pB) return pA.compareTo(pB);
      final sA = (mA['sku'] ?? '').toString().toUpperCase().trim();
      final sB = (mB['sku'] ?? '').toString().toUpperCase().trim();
      return sA.compareTo(sB);
    });
  }

  Future _cargarOVsPendientes() async {
    try {
      final res = await supabase
          .from('netsuite_ordenes_venta')
          .select()
          .order('id', ascending: false)
          .limit(250);
      final List todas = res as List;
      final List activas = todas
          .where((rawOv) {
            final ov = Map.from(rawOv as Map);
            if (!_perteneceABodegaActiva(ov)) return false;
            final estado = (ov['estado_ns'] ?? ov['estado'] ?? '').toString().toUpperCase();
            return estado != 'PENDIENTE_FACTURACION' &&
                estado != 'FACTURADO' &&
                estado != 'DESPACHADO' &&
                estado != 'ANULADO' &&
                estado != 'CERRADO';
          })
          .map((rawOv) => Map.from(rawOv as Map))
          .toList();
      if (mounted) {
        setState(() => _ovsCabecera = activas);
      }
    } catch (_) {}
  }

  Future _cargarOvAsignadaAutomaticamente({required bool modoFarmacia, bool mostrarAlertaFin = false}) async {
    final codUsuario = (usuarioActivo?['usuario'] ?? '').toString().trim().toUpperCase();
    final nomUsuario = (usuarioActivo?['nombre_completo'] ?? '').toString().trim().toUpperCase();

    try {
      final res = await supabase
          .from('netsuite_ordenes_venta')
          .select()
          .or('estado_ns.eq.PENDIENTE_PICKING,estado_ns.is.null')
          .order('id', ascending: true)
          .limit(500);

      final List candidatas = (res as List).where((rawOv) {
        final ov = Map.from(rawOv as Map);
        if (!_perteneceABodegaActiva(ov)) return false;

        final estado = (ov['estado_ns'] ?? ov['estado'] ?? 'PENDIENTE_PICKING').toString().toUpperCase();
        if (estado != 'PENDIENTE_PICKING') return false;

        final opAsig = (ov['operador_asignado'] ?? '').toString().trim().toUpperCase();
        final perteneceAUsuario = (codUsuario.isNotEmpty && opAsig == codUsuario) ||
            (nomUsuario.isNotEmpty && opAsig == nomUsuario);
        if (!perteneceAUsuario) return false;

        // Solo las órdenes de este módulo (OT, farmacia o normal)
        return _moduloPickingDeOrden(ov) == (modoFarmacia ? (_tabActual == 12 ? 12 : 5) : 9);
      }).toList();

      if (candidatas.isNotEmpty) {
        final Map primeraOv = Map.from(candidatas.first as Map);
        final String numOvSiguiente = (primeraOv['numero_ov'] ?? '').toString().toUpperCase();

        if (mostrarAlertaFin && mounted) {
          await showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: const Text('Siguiente OV en Cola', style: TextStyle(fontWeight: FontWeight.bold)),
              content: Text('Tienes otra OV para procesar ($numOvSiguiente).'),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('CARGAR OV'),
                ),
              ],
            ),
          );
        }

        if (mounted) {
          setState(() {
            _txtBuscarOvPicking.text = numOvSiguiente;
            _ovCabeceraActiva = primeraOv;
          });
        }
        await _seleccionarOvFarmacia(primeraOv['id'].toString());
        _notificar('OV $numOvSiguiente cargada automáticamente.', color: const Color(0xFF0284C7));
      } else {
        if (mostrarAlertaFin && mounted) {
          await showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: const Text('Cola de Picking Finalizada', style: TextStyle(fontWeight: FontWeight.bold)),
              content: const Text('Sin OV para pickear.'),
              actions: [
                ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('ACEPTAR'),
                ),
              ],
            ),
          );
        }
      }
    } catch (e) {
      print('[WARN] Error verificando OV asignada: $e');
    }
  }

  Future _buscarYCargarOvPorNumero({required bool modoFarmacia}) async {
    final textoBuscado = _txtBuscarOvPicking.text.trim().toUpperCase().replaceAll('OV ', '').trim();
    if (textoBuscado.isEmpty) {
      _notificar('Escriba o escanee el número de la OV / OT.', color: Colors.orange);
      return;
    }

    setState(() {
      _cargandoOv = true;
      _lineasOvFarmacia = [];
      _ovCabeceraActiva = null;
      _ovSeleccionadaKey = 'SIN_OV';
    });

    try {
      final sinFa = textoBuscado.replaceAll('-FA', '').trim();
      final conFa = '$sinFa-FA';

      final resCab = await supabase
          .from('netsuite_ordenes_venta')
          .select()
          .or('numero_ov.ilike.%$sinFa%,numero_ov.eq.$textoBuscado,numero_ov.eq.$conFa')
          .order('id', ascending: false)
          .limit(10);

      final List candidatas = (resCab as List)
          .map((e) => Map.from(e as Map))
          .where((r) => _perteneceABodegaActiva(r))
          .toList();

      // Cada tipo de orden en su módulo: OT -> Picking OT, -FA -> Picking farmacia, resto -> Picking normal
      final int moduloActual = modoFarmacia ? (_tabActual == 12 ? 12 : 5) : 9;
      Map? elegida;
      for (final rawC in candidatas) {
        final c = rawC as Map;
        if (_moduloPickingDeOrden(c) == moduloActual) {
          elegida = c;
          break;
        }
      }

      if (elegida == null && candidatas.isNotEmpty) {
        final primera = candidatas.first as Map;
        final numOvP = (primera['numero_ov'] ?? '').toString().toUpperCase();
        _notificar('La orden $numOvP se pickea en ${_nombreModuloPicking(_moduloPickingDeOrden(primera))}. Ábrala en ese módulo.',
            color: Colors.orange);
        setState(() => _cargandoOv = false);
        return;
      }

      if (elegida == null) {
        _notificar('No se encontró la OV "$textoBuscado" en $bodegaActiva.', color: Colors.red);
        setState(() => _cargandoOv = false);
        return;
      }

      final estadoActual = (elegida['estado_ns'] ?? elegida['estado'] ?? 'PENDIENTE_PICKING').toString().toUpperCase();
      if ((elegida['numero_ov'] ?? '').toString().toUpperCase().startsWith('OT-') &&
          const ['LISTA_PARA_CARGA', 'EN_TRANSITO_CCP', 'RECEPCION_CCP_EN_PROCESO', 'RECIBIDO_CCP', 'RECIBIDO_CCP_CON_DIFERENCIAS']
              .contains(estadoActual)) {
        _notificar(estadoActual == 'LISTA_PARA_CARGA'
            ? 'La ${elegida['numero_ov']} ya está pickeada y LISTA PARA CARGA. Si hay que cambiarla, pida en el PC: Cargas › Reabrir a picking.'
            : 'La ${elegida['numero_ov']} ya salió de Santiago ($estadoActual).', color: Colors.orange);
        setState(() => _cargandoOv = false);
        return;
      }
      if (estadoActual == 'PENDIENTE_FACTURACION' || estadoActual == 'FACTURADO') {
        _notificar('La OV ${elegida['numero_ov']} ya fue empacada y enviada a Facturación.', color: Colors.orange);
        setState(() => _cargandoOv = false);
        return;
      }

      _ovCabeceraActiva = elegida;
      await _seleccionarOvFarmacia(elegida['id'].toString());
    } catch (e) {
      _notificar('Error buscando OV: ${_mensajeError(e)}', color: Colors.red);
      if (mounted) setState(() => _cargandoOv = false);
    }
  }

  /// Lee de maestra_sku solo los SKU indicados (incluye la variante -FA), en bloques de 100.
  Future<List<Map<String, dynamic>>> _leerMaestraPorSkus(List<String> skus) async {
    final buscar = <String>{for (final x in skus) ...[x, '$x-FA']}.toList();
    final List<Map<String, dynamic>> salida = [];
    for (int i = 0; i < buscar.length; i += 100) {
      final fin = (i + 100) > buscar.length ? buscar.length : i + 100;
      final res = await supabase
          .from('maestra_sku')
          .select('sku, descripcion, multiplo, codigo_barras, marca, peso_kg, peso_gr')
          .inFilter('sku', buscar.sublist(i, fin));
      for (final f in (res as List)) {
        salida.add(Map<String, dynamic>.from(f as Map));
      }
    }
    return salida;
  }

  Future _seleccionarOvFarmacia(String? key) async {
    if (key == null || key == 'SIN_OV') {
      setState(() => _cargandoOv = false);
      return;
    }
    setState(() {
      _ovSeleccionadaKey = key;
      _lineasOvFarmacia = [];
      _cargandoOv = true;
    });

    try {
      final idNumeric = int.tryParse(key) ?? 0;
      final resDetalle = await supabase
          .from('netsuite_detalle_ov')
          .select()
          .eq('orden_id', idNumeric);

      if ((resDetalle as List).isNotEmpty) {
        final resMaestra = await _leerMaestraPorSkus(
          resDetalle.map((d) => skuBase((d as Map)['sku'])).where((x) => x.isNotEmpty).toSet().toList(),
        );

        final List lineasCargadas = [];

        for (var det in resDetalle) {
          final skuOv = (det['sku'] ?? '').toString().trim().toUpperCase();
          final skuOvLimpio = skuBase(skuOv);

          // Coincidencia EXACTA de SKU: la búsqueda por subcadena mezclaba productos (ej. USA60 con USA601)
          final matchesMaestra = resMaestra.where((m) => skuBase(m['sku']) == skuOvLimpio).toList();

          List barcodesInfo = [];
          String descProducto = (det['descripcion'] ?? 'ARTÍCULO ($skuOv)').toString().toUpperCase();
          String marcaProd = 'ESTANDAR';

          if (matchesMaestra.isNotEmpty) {
            final mBase = matchesMaestra.first;
            if ((mBase['descripcion'] ?? '').toString().trim().isNotEmpty) {
              descProducto = mBase['descripcion'].toString().toUpperCase();
            }
            marcaProd = (mBase['marca'] ?? 'ESTANDAR').toString().toUpperCase();
            for (var m in matchesMaestra) {
              barcodesInfo.add({
                'codigo_barras': (m['codigo_barras'] ?? '').toString().toUpperCase(),
                'multiplo': (m['multiplo'] as num?)?.toInt() ?? 1,
              });
            }
          } else {
            barcodesInfo.add({'codigo_barras': skuOvLimpio, 'multiplo': 1});
          }

          final int cantYaPickeada = (det['cantidad_pickeada'] as num?)?.toInt() ?? 0;
          // lotes_pickeados = "LOTE / VENC (N UN) | LOTE2 / VENC (M UN)". Antes se usaba el texto
          // completo como clave y cada guardado agregaba otro "(N UN)" al final.
          final Map lotesPrevios = {};
          final rawLotes = (det['lotes_pickeados'] ?? '').toString().trim();
          if (rawLotes.isNotEmpty) {
            for (final parte in rawLotes.split(' | ')) {
              var texto = parte.trim();
              int cantParte = 0;
              final m = RegExp(r'^(.*?)\s*\((\d+) UN\)(\s*\(\d+ UN\))*\s*$').firstMatch(texto);
              if (m != null) {
                texto = (m.group(1) ?? '').trim();
                cantParte = int.tryParse(m.group(2) ?? '') ?? 0;
              }
              if (texto.isEmpty) texto = 'S/L';
              lotesPrevios[texto] = ((lotesPrevios[texto] as int?) ?? 0) + cantParte;
            }
            final int sumaPrev = lotesPrevios.values.fold<int>(0, (acc, v) => acc + (v as int));
            if (sumaPrev != cantYaPickeada && lotesPrevios.length == 1) {
              lotesPrevios[lotesPrevios.keys.first] = cantYaPickeada;
            }
          }

          lineasCargadas.add({
            'id_detalle': det['id'],
            'sku': skuOvLimpio,
            'marca': marcaProd,
            'descripcion': descProducto,
            'barcodes': barcodesInfo,
            'multiplo': 1,
            'solicitado': (det['cantidad_pedida'] as num?)?.toInt() ?? 0,
            'pickeado': cantYaPickeada,
            'lotes_pickeados': lotesPrevios,
            // Picks de esta sesión (lote + ubicación) pendientes de descontar del inventario
            'picks_nuevos': [],
          });
        }

        // Ubicación de picking asignada a cada SKU (la lista dirige al operador ahí)
        try {
          final fijas = await rpcLectura('wms_picking_fijo_skus', {
            'p_bodega': bodegaActiva,
            'p_skus': lineasCargadas.map((l) => (l as Map)['sku'].toString()).toSet().toList(),
          });
          final mapa = {for (final f in (fijas as List)) (f as Map)['sku'].toString(): (f['ubicacion'] ?? '').toString()};
          for (final l in lineasCargadas) {
            (l as Map)['ubicacion_picking'] = mapa[l['sku'].toString()] ?? '';
          }
        } catch (_) {}

        _ordenarLineasPorRuta(lineasCargadas);

        setState(() {
          _lineasOvFarmacia = lineasCargadas;
        });
        await _cargarEstadoOt();
        _restaurarAvanceOtDesdeCajas();
      }
    } catch (e) {
      _notificar('Error cargando detalle OV: ${_mensajeError(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _cargandoOv = false);
    }
  }

  Widget _construirPantallaPickingUnificada({required bool esModoFarmacia}) {
    final bool moduloOt = esModoFarmacia && _tabActual == 12;
    final Color colorTema = moduloOt
        ? const Color(0xFF6D28D9)
        : (esModoFarmacia ? const Color(0xFFE11D48) : const Color(0xFF1D4ED8));
    final Color colorBorde = moduloOt
        ? const Color(0xFFC4B5FD)
        : (esModoFarmacia ? const Color(0xFFFDA4AF) : const Color(0xFF93C5FD));
    final String tituloMod = moduloOt
        ? '1. PICKING OT (TRASLADO A CONCEPCIÓN)'
        : (esModoFarmacia ? '1. PICKING FARMACIA (-FA)' : '1. PICKING ESTÁNDAR (OV NORMAL)');

    int totalSolicitado = 0;
    int totalPickeado = 0;
    for (final elem in _lineasOvFarmacia) {
      final m = elem as Map;
      totalSolicitado += (m['solicitado'] as num?)?.toInt() ?? 0;
      totalPickeado += (m['pickeado'] as num?)?.toInt() ?? 0;
    }
    double progreso = totalSolicitado > 0 ? (totalPickeado / totalSolicitado) : 0.0;

    // Picking OT por pasos (solo módulo OT): 1 OT → 2 pallet → 3 productos
    final int pasoOt = moduloOt ? _pasoOt : 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        if (moduloOt) _indicadorPasosOt(),
        if (moduloOt && pasoOt >= 2)
          _TarjetaMovil(
            borderColor: colorBorde,
            child: Row(children: [
              Icon(Icons.local_shipping_outlined, color: colorTema),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${_ovCabeceraActiva?['numero_ov'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                Text('${_ovCabeceraActiva?['cliente_nombre'] ?? ''}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
              ])),
              TextButton(
                onPressed: () => setState(() { _otBuscarOtra = true; _txtBuscarOvPicking.clear(); }),
                child: const Text('CAMBIAR OT', style: TextStyle(fontSize: 11)),
              ),
            ]),
          ),
        if (moduloOt && pasoOt == 2) ...[
          const SizedBox(height: 10),
          _pasoPalletOt(totalPickeado),
        ],
        if (!moduloOt || pasoOt == 1)
        _TarjetaMovil(
          borderColor: colorBorde,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tituloMod, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: colorTema)),
              const SizedBox(height: 4),
              const Text(
                'Digite o escanee el N° de OV. La lista sigue la ruta: sube H, baja G, sube F, baja E… hasta A. Lo que no está en racks va al final.',
                style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _txtBuscarOvPicking,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [UpperCaseTextFormatter()],
                      onSubmitted: (_) => _buscarYCargarOvPorNumero(modoFarmacia: esModoFarmacia),
                      decoration: InputDecoration(
                        labelText: moduloOt
                            ? 'Escribir N° OT (Ej: OT-CCP-0102)'
                            : (esModoFarmacia ? 'Escribir N° OV Farmacia (Ej: 132945)' : 'Escribir N° OV Normal (Ej: 132719)'),
                        prefixIcon: Icon(Icons.receipt_long_rounded, color: colorTema),
                        suffixIcon: IconButton(
                          icon: Icon(Icons.qr_code_scanner, color: colorTema),
                          onPressed: () async {
                            await _escanearParaCampo(_txtBuscarOvPicking, 'Escanear N° de OV');
                            if (_txtBuscarOvPicking.text.trim().isNotEmpty) {
                              await _buscarYCargarOvPorNumero(modoFarmacia: esModoFarmacia);
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorTema,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 46),
                    ),
                    onPressed: _cargandoOv ? null : () => _buscarYCargarOvPorNumero(modoFarmacia: esModoFarmacia),
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('LLAMAR OV', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              if (_ovCabeceraActiva != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: colorBorde),
                  ),
                  child: Text(
                    'OV ACTIVA: ${_ovCabeceraActiva!['numero_ov']}  |  CLIENTE: ${_ovCabeceraActiva!['cliente_nombre'] ?? 'CLIENTE'}',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                ),
                if (esModoFarmacia && _ovActivaEsOt && _otEstado != null && !moduloOt) _tarjetaPalletOt(),
              ],
            ],
          ),
        ),
        if (_cargandoOv)
          const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (!_cargandoOv && _lineasOvFarmacia.isNotEmpty && (!moduloOt || pasoOt == 3)) ...[
          if (moduloOt) _tarjetaPalletOt(),
          const SizedBox(height: 10),
          _TarjetaMovil(
            borderColor: colorTema,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('2. ESCANEO DE PRODUCTO Y ASIGNACIÓN DE LOTE', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _txtScanFarmacia,
                        autofocus: true,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [UpperCaseTextFormatter()],
                        onSubmitted: (_) => _procesarEscaneoFarmacia(),
                        decoration: InputDecoration(
                          labelText: 'Escanear o Digitar SKU / EAN',
                          prefixIcon: Icon(Icons.barcode_reader, color: colorTema),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: colorTema, foregroundColor: Colors.white, minimumSize: const Size(0, 48)),
                      onPressed: () async {
                        await _escanearParaCampo(_txtScanFarmacia, 'Escanear Producto');
                        if (_txtScanFarmacia.text.isNotEmpty) _procesarEscaneoFarmacia();
                      },
                      child: const Icon(Icons.qr_code_scanner_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: progreso,
                    minHeight: 12,
                    backgroundColor: const Color(0xFFF1F5F9),
                    color: progreso >= 1.0 ? const Color(0xFF047857) : colorTema,
                  ),
                ),
                const SizedBox(height: 6),
                Center(child: Text('Avance Picking: $totalPickeado / $totalSolicitado UN', style: const TextStyle(fontWeight: FontWeight.bold))),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _TarjetaMovil(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('SECUENCIA DE PICKING ORDENADA POR MARCA Y SKU:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 8),
                ..._lineasOvFarmacia.map((rawLin) {
                  final l = rawLin as Map;
                  final int pickVal = (l['pickeado'] as num?)?.toInt() ?? 0;
                  final int solVal = (l['solicitado'] as num?)?.toInt() ?? 0;
                  final bool completo = pickVal >= solVal && solVal > 0;
                  final String grupoMarca = _etiquetaGrupoMarca(l);
                  return InkWell(
                    // El producto se confirma SOLO escaneándolo (no tocando la tarjeta)
                    onTap: () => _avisarSoloEscaneo((l['sku'] ?? '').toString()),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: completo ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: completo ? const Color(0xFF10B981) : const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  grupoMarca,
                                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: colorTema),
                                ),
                                Text(
                                  '${l['sku']} - ${l['descripcion']}',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, decoration: completo ? TextDecoration.lineThrough : null),
                                ),
                                if ((l['ubicacion_picking'] ?? '').toString().isNotEmpty)
                                  Row(children: [
                                    const Icon(Icons.place_rounded, size: 13, color: Color(0xFFB91C1C)),
                                    const SizedBox(width: 2),
                                    Text('Ir a ${l['ubicacion_picking']}',
                                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: Color(0xFFB91C1C))),
                                  ]),
                                if (_ovActivaEsOt && _multCajaLinea(l) > 1)
                                  Text('Pickear ${_textoCajas(solVal, _multCajaLinea(l))} (caja de ${_multCajaLinea(l)})'
                                      '${pickVal > 0 && !completo ? ' · faltan ${_textoCajas(solVal - pickVal, _multCajaLinea(l))}' : ''}',
                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: Color(0xFF9A3412))),
                                Builder(
                                  builder: (context) {
                                    final Map lotesMap = (l['lotes_pickeados'] as Map?) ?? {};
                                    if (lotesMap.isEmpty) {
                                      return const Text('Escanee el producto para confirmar extracción', style: TextStyle(fontSize: 10, color: Color(0xFF475569)));
                                    }
                                    final strLotes = lotesMap.entries.map((e) => '${e.key} (${e.value} UN)').join(' | ');
                                    return Text('Lotes: $strLotes', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF047857)));
                                  },
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(color: completo ? const Color(0xFF047857) : colorTema, borderRadius: BorderRadius.circular(6)),
                            child: Text('$pickVal / $solVal', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
                    onPressed: (totalPickeado == 0 || _finalizandoPicking)
                        ? null
                        : () => _finalizarPickingOv(esModoFarmacia: esModoFarmacia),
                    icon: const Icon(Icons.check_circle_outline_rounded),
                    label: const Text('FINALIZAR PICKING -> PASAR A PACKING', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// Cierra el picking de la OV activa: guarda lotes, descuenta stock y pasa la OV a PACKING.
  Future<void> _finalizarPickingOv({required bool esModoFarmacia}) async {
    if (_finalizandoPicking) return;

    // Control de quiebre: avisar si hay líneas con faltante antes de cerrar
    final incompletas = _lineasOvFarmacia.where((raw) {
      final l = raw as Map;
      return ((l['pickeado'] as num?)?.toInt() ?? 0) < ((l['solicitado'] as num?)?.toInt() ?? 0);
    }).length;
    if (incompletas > 0) {
      final seguir = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Picking incompleto', style: TextStyle(fontWeight: FontWeight.bold)),
          content: Text('Hay $incompletas línea(s) con unidades faltantes. ¿Cerrar el picking igualmente (quiebre de stock)?'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('SEGUIR PICKEANDO')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB45309), foregroundColor: Colors.white),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('CERRAR CON FALTANTE'),
            ),
          ],
        ),
      );
      if (seguir != true) return;
    }

    // Pedido de farmacia (-FA, no OT): no pasa por packing. Queda en la MESA FARMACIA y va
    // directo a facturación (script 37). Las OT de traslado y los pedidos normales sí van a packing.
    final String numeroOvCierre = ((_ovCabeceraActiva ?? const {})['numero_ov'] ?? _txtBuscarOvPicking.text)
        .toString().trim().toUpperCase();
    final bool directoAFacturacion = numeroOvCierre.endsWith('-FA') && !numeroOvCierre.startsWith('OT-');
    // OT a Concepción armada por pallets en el picking (script 38): queda consolidada y en tránsito, sin packing
    final bool otSinPacking = esModoFarmacia && numeroOvCierre.startsWith('OT-') && _otEstado != null;
    final String lpnAbiertoAlCerrar = (_otEstado?['lpn_abierto'] ?? '').toString();

    // El pedido queda físicamente en una mesa de packing: se registra cuál
    final String? mesaPacking = directoAFacturacion
        ? 'MESA FARMACIA'
        : otSinPacking
        ? 'PALLETS'
        : await _pedirMesaPacking(
            titulo: '¿En qué mesa deja el pedido?',
            subtitulo: 'Escanee el QR pegado en la mesa de packing donde dejó la OV.',
          );
    if (mesaPacking == null) {
      _notificar('Indique la mesa de packing para cerrar el picking.', color: Colors.orange);
      return;
    }

    setState(() => _finalizandoPicking = true);
    try {
      final Map ovMapPrevio = _ovCabeceraActiva ?? {'numero_ov': _txtBuscarOvPicking.text.trim().toUpperCase()};
      final String numeroOvPrevio = (ovMapPrevio['numero_ov'] ?? 'S/OV').toString().toUpperCase();

      // 1) Descontar del inventario lo efectivamente pickeado (antes el stock nunca bajaba).
      //    Si falla la conexión, NO se cierra la OV: se puede reintentar sin descontar dos veces.
      List<String> avisosStock = [];
      if (kDescontarStockAlPickear) {
        avisosStock = await _descontarStockPicking(numeroOvPrevio);
        if (avisosStock.any((a) => a.startsWith('ERROR'))) {
          if (mounted) {
            await showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('No se pudo descontar el stock', style: TextStyle(fontWeight: FontWeight.bold)),
                content: SingleChildScrollView(
                  child: Text('La OV sigue abierta. Revise la conexión y presione FINALIZAR otra vez.\n\n${avisosStock.join('\n')}'),
                ),
                actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('ENTENDIDO'))],
              ),
            );
          }
          return;
        }
      }

      // 2) Guardar líneas + cambiar estado en UNA transacción del servidor (wms_cerrar_picking).
      //    Antes eran escrituras sueltas con errores silenciados: el celular decía "pasó a PACKING"
      //    aunque Supabase no cambiara el estado (caso OV 133409-FA).
      final Map ovMap = _ovCabeceraActiva ??
          {
            'id': int.tryParse(_ovSeleccionadaKey),
            'numero_ov': _txtBuscarOvPicking.text.trim().toUpperCase(),
            'cliente_nombre': 'CLIENTE',
          };
      final String numeroOv = (ovMap['numero_ov'] ?? 'S/OV').toString().toUpperCase();
      final int? ordenId = int.tryParse('${ovMap['id'] ?? ''}');
      if (ordenId == null) {
        _notificar('No se identificó la OV en Supabase. Vuelva a cargarla.', color: Colors.red);
        return;
      }
      final lineasPayload = _lineasOvFarmacia.map((rawL) {
        final l = rawL as Map;
        final Map lotesMap = (l['lotes_pickeados'] as Map?) ?? {};
        return {
          'id': (l['id_detalle'] as num).toInt(),
          'cantidad_pickeada': (l['pickeado'] as num?)?.toInt() ?? 0,
          'lotes_pickeados': lotesMap.entries.map((e) => '${e.key} (${e.value} UN)').join(' | '),
        };
      }).toList();
      bool pasoAFacturacion = false;
      Map? cierreOt;
      try {
        if (otSinPacking) {
          try {
            cierreOt = await supabase.rpc('wms_cerrar_picking_ot', params: {
              'p_orden_id': ordenId,
              'p_lineas': lineasPayload,
              'p_usuario': _usuarioRf(),
            }) as Map?;
          } on PostgrestException catch (e) {
            if (e.message.contains('wms_cerrar_picking_ot') || e.code == 'PGRST202') {
              throw 'WMS: falta ejecutar 38_ot_picking_pallets_fotos.sql en Supabase.';
            }
            rethrow;
          }
        } else if (directoAFacturacion) {
          try {
            await supabase.rpc('wms_cerrar_picking_farmacia', params: {
              'p_orden_id': ordenId,
              'p_lineas': lineasPayload,
              'p_usuario': _usuarioRf(),
            });
            pasoAFacturacion = true;
          } on PostgrestException catch (e) {
            if (e.message.contains('wms_cerrar_picking_farmacia') || e.code == 'PGRST202') {
              throw 'WMS: falta ejecutar 37_farmacia.sql en Supabase (cierre de farmacia sin packing).';
            }
            rethrow;
          }
        } else {
          await supabase.rpc('wms_cerrar_picking', params: {
            'p_orden_id': ordenId,
            'p_lineas': lineasPayload,
            'p_usuario': _usuarioRf(),
            'p_mesa': mesaPacking,
          });
        }
      } catch (e) {
        if (mounted) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(directoAFacturacion || otSinPacking ? 'La OV NO se cerró' : 'La OV NO pasó a packing', style: const TextStyle(fontWeight: FontWeight.bold)),
              content: Text('${_mensajeError(e)}\n\nEl stock ya descontado no se vuelve a descontar. '
                  'Revise la conexión y presione FINALIZAR otra vez.'),
              actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('ENTENDIDO'))],
            ),
          );
        }
        return;
      }

      if (cierreOt != null) {
        final pallets = ((cierreOt['pallets'] as List?) ?? const []).map((p) => p as Map).toList();
        // Etiqueta del último pallet (los anteriores se imprimieron al cerrarlos)
        for (final p in pallets.where((p) => p['lpn'] == lpnAbiertoAlCerrar)) {
          await _imprimirPalletOt(p);
        }
        if (mounted) setState(() => _otEstado = null);
        final lpnsOt = pallets.map((p) => p['lpn']).join(', ');
        _notificar('¡Picking completado! La $numeroOv quedó consolidada en ${pallets.length} pallet(s) '
            '($lpnsOt) y LISTA PARA CARGA. Súbala al camión en el módulo Carga de camión.', color: const Color(0xFF047857));
      } else {
      _notificar(
          pasoAFacturacion
              ? '¡Picking completado! La OV $numeroOv quedó en la MESA FARMACIA y pasó directo a facturación.'
              : '¡Picking completado! La OV $numeroOv quedó en $mesaPacking para packing.',
          color: const Color(0xFF047857));
      }
      setState(() {
        _lineasOvFarmacia = [];
        _ovCabeceraActiva = null;
        _txtBuscarOvPicking.clear();
      });

      if (avisosStock.isNotEmpty && mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Diferencias de stock en WMS', style: TextStyle(fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(child: Text(avisosStock.join('\n'))),
            actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('ENTENDIDO'))],
          ),
        );
      }

      await _cargarOVsPendientes();
      // Cargar la siguiente OV asignada al operador (o avisar que la cola terminó)
      await _cargarOvAsignadaAutomaticamente(modoFarmacia: esModoFarmacia, mostrarAlertaFin: true);
    } catch (e) {
      _notificar('Error cerrando picking: ${_mensajeError(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _finalizandoPicking = false);
    }
  }

  /// Descuenta del inventario los picks nuevos de la OV y registra SALIDA_PICKING en el kardex.
  /// Prioridad: misma ubicación del pick -> picking nivel 01 -> otras ubicaciones del lote (FEFO).
  Future<List<String>> _descontarStockPicking(String numeroOv) async {
    final List<String> avisos = [];
    for (final rawL in _lineasOvFarmacia) {
      final l = rawL as Map;
      final List picks = (l['picks_nuevos'] as List?) ?? [];
      if (picks.isEmpty) continue;
      final sku = skuBase(l['sku']);
      final List pendientes = [];
      for (final rawP in picks) {
        final p = rawP as Map;
        final cant = (p['cantidad'] as num?)?.toInt() ?? 0;
        if (cant <= 0) continue;
        final lote = (p['lote_venc'] ?? 'S/L').toString().split(' / ').first.trim().toUpperCase();
        try {
          // Transacción en el servidor con bloqueo de filas: dos operadores no descuentan el mismo stock
          final dynamic res = await supabase.rpc('wms_salida_picking', params: {
            'p_bodega': bodegaActiva,
            'p_sku': sku,
            'p_lote': lote,
            'p_unidades': cant,
            'p_numero_ov': numeroOv,
            'p_usuario': _usuarioRf(),
            'p_ubicacion': p['ubicacion'],
          });
          final r = Map<String, dynamic>.from(res as Map);
          final faltante = (r['faltante'] as num?)?.toInt() ?? 0;
          if (faltante > 0) {
            avisos.add('$sku lote $lote: $faltante UN pickeadas sin stock registrado en el WMS (revisar con conteo cíclico).');
          }
        } catch (e) {
          // Se conserva para reintentar: lo ya descontado no se vuelve a descontar
          pendientes.add(p);
          avisos.add('ERROR $sku lote $lote: ${_mensajeError(e)}');
        }
      }
      l['picks_nuevos'] = pendientes;
    }
    return avisos;
  }

  Widget _construirVistaPickingNormal() {
    return _construirPantallaPickingUnificada(esModoFarmacia: false);
  }

  Widget _construirVistaPickingFarmacia() {
    return _construirPantallaPickingUnificada(esModoFarmacia: true);
  }

  /// Picking OT (traslados a Concepción): misma pantalla, con foto de la fecha y pallets LPN
  Widget _construirVistaPickingOt() {
    return _construirPantallaPickingUnificada(esModoFarmacia: true);
  }

  /// Picking y packing: el producto se confirma escaneando su código, nunca tocando la tarjeta.
  void _avisarSoloEscaneo(String sku) {
    _notificar('Escanee el código de barras de $sku para confirmarlo. No se puede confirmar tocando la tarjeta.',
        color: const Color(0xFFB45309));
  }

  // Solo en el módulo Picking OT (índice 12)
  bool get _ovActivaEsOt =>
      _tabActual == 12 &&
      ((_ovCabeceraActiva ?? const {})['numero_ov'] ?? '').toString().trim().toUpperCase().startsWith('OT-');

  int? get _ordenActivaId => int.tryParse((_ovCabeceraActiva ?? const {})['id']?.toString() ?? _ovSeleccionadaKey ?? '');

  Future<void> _cargarEstadoOt() async {
    if (!_ovActivaEsOt) {
      if (_otEstado != null && mounted) setState(() => _otEstado = null);
      return;
    }
    final id = _ordenActivaId;
    if (id == null) return;
    try {
      final r = await supabase.rpc('wms_ot_estado', params: {'p_orden_id': id, 'p_usuario': _usuarioRf()});
      if (mounted) setState(() { _otEstado = Map<String, dynamic>.from(r as Map); _otBuscarOtra = false; });
    } catch (e) {
      if (mounted) setState(() => _otEstado = null);
      final m = e.toString();
      _notificar(m.contains('wms_ot_estado') && (m.contains('PGRST202') || m.contains('Could not find'))
          ? 'Falta ejecutar 38_ot_picking_pallets_fotos.sql en Supabase.'
          : 'No se pudo abrir el pallet de la OT: ${_mensajeError(e)}', color: Colors.red);
    }
  }

  /// OT a Concepción: al abrir la OT (por ejemplo después de reiniciar la app) el avance de cada SKU se
  /// reconstruye con las cajas ya registradas en los pallets. Antes el avance vivía solo en la memoria del
  /// celular: al reiniciar los SKU volvían a 0 y, al cerrar, el servidor anulaba las cajas "sobrantes".
  /// También se rearma lo pendiente de descontar del stock (se descuenta recién al FINALIZAR).
  void _restaurarAvanceOtDesdeCajas() {
    if (!_ovActivaEsOt || _otEstado == null) return;
    final Map<String, Map<String, int>> porSku = {};
    for (final p in ((_otEstado!['pallets'] as List?) ?? const [])) {
      for (final rawL in (((p as Map)['lineas'] as List?) ?? const [])) {
        final m = rawL as Map;
        final sku = skuBase(m['sku']);
        final lote = (m['lote'] ?? '').toString().trim().toUpperCase();
        final venc = (m['fecha_vencimiento_cl'] ?? '').toString().trim();
        final clave = venc.isEmpty ? (lote.isEmpty ? 'S/L' : lote) : '${lote.isEmpty ? 'S/L' : lote} / $venc';
        final un = (m['unidades_totales'] as num?)?.toInt() ?? 0;
        if (un <= 0) continue;
        final lotes = porSku.putIfAbsent(sku, () => {});
        lotes[clave] = (lotes[clave] ?? 0) + un;
      }
    }
    if (porSku.isEmpty) return;
    int restauradas = 0;
    setState(() {
      for (final rawL in _lineasOvFarmacia) {
        final l = rawL as Map;
        final lotes = porSku[skuBase(l['sku'])];
        if (lotes == null || lotes.isEmpty) continue;
        final int solicitado = (l['solicitado'] as num?)?.toInt() ?? 0;
        final int previo = (l['pickeado'] as num?)?.toInt() ?? 0;
        // Se toma de las cajas lo que corresponde a esta línea (si el SKU se repite en otra línea, sigue ahí)
        final Map<String, int> tomado = {};
        int total = 0;
        for (final k in lotes.keys.toList()) {
          if (total >= solicitado) break;
          final t = (lotes[k]! < solicitado - total) ? lotes[k]! : solicitado - total;
          if (t <= 0) continue;
          tomado[k] = t;
          total += t;
          lotes[k] = lotes[k]! - t;
          if (lotes[k] == 0) lotes.remove(k);
        }
        if (total <= previo) continue;   // lo guardado ya está al día
        l['pickeado'] = total;
        l['lotes_pickeados'] = Map<dynamic, dynamic>.from(tomado);
        if (previo == 0) {
          l['picks_nuevos'] = tomado.entries
              .map((e) => {'lote_venc': e.key, 'cantidad': e.value, 'ubicacion': null})
              .toList();
        }
        restauradas += total - previo;
      }
    });
    if (restauradas > 0) {
      _notificar('Avance recuperado de los pallets: $restauradas UN ya registradas.', color: const Color(0xFF047857));
    }
  }

  Map<String, dynamic>? _palletOt(String? lpn) {
    for (final p in ((_otEstado?['pallets'] as List?) ?? const [])) {
      if ((p as Map)['lpn'] == lpn) return Map<String, dynamic>.from(p);
    }
    return null;
  }

  /// Etiqueta de contenido del pallet directo a la Zebra (script 88). Devuelve la estación o null
  /// (estación de impresión apagada, sin script 88 o sin conexión) para usar el PDF de respaldo.
  Future<String?> _enviarPalletAZebra({required String ot, required String lpn, required List<Map<String, dynamic>> lineas,
                                       int? numero, String? destino, String? mesa}) async {
    try {
      final r = await supabase.rpc('wms_impresion_pallet', params: {
        'p_ot': ot,
        'p_lpn': lpn,
        'p_lineas': lineas.map((l) => {
              'sku': l['sku'],
              'descripcion': l['descripcion'],
              'lote': l['lote'],
              'fecha_vencimiento_cl': l['fecha_vencimiento_cl'] ?? l['vencimiento'],
              'cajas': l['cajas'] ?? 0,
              'unidades_totales': l['unidades_totales'] ?? l['unidades'] ?? 0,
            }).toList(),
        'p_numero': numero,
        'p_destino': destino,
        'p_mesa': mesa,
        'p_usuario': _usuarioRf(),
      });
      if (r is Map && r['encolado'] == true) return (r['estacion'] ?? 'ZEBRA').toString();
    } catch (_) {}
    return null;
  }

  Future<void> _imprimirPalletOt(Map pallet) async {
    final lpn = pallet['lpn'].toString();
    final numeroOv = ((_ovCabeceraActiva ?? const {})['numero_ov'] ?? '').toString();
    final destino = ((_ovCabeceraActiva ?? const {})['cliente_nombre'] ?? 'BODEGA CONCEPCIÓN').toString();
    final lineas = ((pallet['lineas'] as List?) ?? const []).map((x) => Map<String, dynamic>.from(x as Map)).toList();
    // El servidor (wms_ot_estado) no manda la descripción: se completa con la de las líneas de la OT (maestra)
    final descPorSku = <String, String>{
      for (final l in _lineasOvFarmacia)
        if (l is Map && (l['descripcion'] ?? '').toString().trim().isNotEmpty) skuBase(l['sku']): l['descripcion'].toString(),
    };
    for (final l in lineas) {
      if ((l['descripcion'] ?? '').toString().trim().isEmpty) l['descripcion'] = descPorSku[skuBase(l['sku'])] ?? '';
    }
    final pallets = (_otEstado?['pallets'] as List?) ?? const [];
    final idx = pallets.indexWhere((p) => p is Map && p['lpn'] == lpn);
    final estacion = await _enviarPalletAZebra(ot: numeroOv, lpn: lpn, lineas: lineas,
        numero: idx >= 0 ? idx + 1 : null, destino: destino);
    if (estacion != null) {
      _notificar('Etiqueta del pallet $lpn enviada a la Zebra $estacion.', color: const Color(0xFF047857));
      return;
    }
    try {
      await generarPdfContenidoPalletLpn(
        lpn: lpn,
        numeroOv: numeroOv,
        cliente: destino,
        comuna: 'CONCEPCIÓN',
        lineas: lineas,
      );
    } catch (e) {
      _notificar('No se pudo imprimir la etiqueta del pallet: ${_mensajeError(e)}', color: Colors.orange);
    }
  }

  Future<void> _cerrarPalletOt() async {
    final id = _ordenActivaId;
    if (id == null || _otOcupado) return;
    final lpn = (_otEstado?['lpn_abierto'] ?? '').toString();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Cerrar el pallet $lpn?', style: const TextStyle(fontWeight: FontWeight.bold)),
        content: const Text('Se imprime su etiqueta de contenido. Para seguir, escanee la etiqueta LPN del próximo pallet.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CERRAR PALLET')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _otOcupado = true);
    try {
      final r = Map<String, dynamic>.from(await supabase.rpc('wms_ot_cerrar_pallet',
          params: {'p_orden_id': id, 'p_usuario': _usuarioRf()}) as Map);
      await _cargarEstadoOt();
      _notificar('Pallet ${r['lpn_cerrado']} cerrado. Escanee la etiqueta LPN del próximo pallet.', color: const Color(0xFF047857));
      if (r['pallet'] is Map) await _imprimirPalletOt(r['pallet'] as Map);
    } catch (e) {
      _notificar('No se cerró el pallet: ${_mensajeError(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _otOcupado = false);
    }
  }

  /// Sube la foto (si hay) y registra la caja en el pallet abierto. Si no se registra, el pick no se suma.
  /// Unidades por caja de la línea: el mayor múltiplo entre sus códigos de barra (la caja / DUN14).
  int _multCajaLinea(Map linea) {
    int m = 1;
    for (final b in ((linea['barcodes'] as List?) ?? const [])) {
      final v = ((b as Map)['multiplo'] as num?)?.toInt() ?? 1;
      if (v > m) m = v;
    }
    return m;
  }

  /// 130 UN con caja de 48 → "2 cj + 34 UN".
  String _textoCajas(int unidades, int mult) {
    if (mult <= 1) return '$unidades UN';
    final cj = unidades ~/ mult, su = unidades % mult;
    if (cj == 0) return '$su UN';
    return su == 0 ? '$cj cj' : '$cj cj + $su UN';
  }

  /// OT a Concepción: abre el pallet con la etiqueta LPN escaneada (script 90).
  Future<void> _abrirPalletOt(String codigo) async {
    final id = _ordenActivaId;
    if (id == null || _otOcupado) return;
    setState(() => _otOcupado = true);
    try {
      final r = Map<String, dynamic>.from(await supabase.rpc('wms_ot_abrir_pallet',
          params: {'p_orden_id': id, 'p_lpn': codigo, 'p_usuario': _usuarioRf()}) as Map);
      await _cargarEstadoOt();
      _notificar(r['nuevo'] == true
              ? 'Pallet ${r['lpn']} abierto. Ya puede pickear.'
              : 'El pallet ${r['lpn']} ya estaba abierto.',
          color: const Color(0xFF047857));
    } catch (e) {
      final m = e.toString();
      _notificar(m.contains('wms_ot_abrir_pallet') && (m.contains('PGRST202') || m.contains('Could not find'))
          ? 'Falta ejecutar 90_ot_lpn_escaneado.sql en Supabase.'
          : _mensajeError(e), color: Colors.red);
    } finally {
      if (mounted) setState(() => _otOcupado = false);
    }
  }

  /// Carpeta de las fotos de la OT activa en el bucket fotos-picking.
  String _carpetaFotosOt() =>
      ((_ovCabeceraActiva ?? const {})['numero_ov'] ?? 'OT').toString().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');

  /// Empieza a subir la foto de la OT en segundo plano (mientras la IA lee la fecha) y devuelve su ruta.
  String _iniciarSubidaFotoOt(List<int> bytes) {
    final ruta = '${_carpetaFotosOt()}/foto_${DateTime.now().millisecondsSinceEpoch}.jpg';
    _otSubidasFoto[ruta] = supabase.storage
        .from('fotos-picking')
        .uploadBinary(ruta, Uint8List.fromList(bytes), fileOptions: const FileOptions(contentType: 'image/jpeg'))
        .then((_) => true)
        .catchError((_) => false);
    return ruta;
  }

  /// Clave de la foto por SKU + lote + fecha dentro de la OT activa ("LOTE / DD-MM-AAAA" como en el picking).
  String _claveFotoOt(Map linea, String loteVenc) {
    final partes = loteVenc.split(' [Rack:').first.split(' / ');
    final lote = partes.first.trim().isEmpty ? 'S/L' : partes.first.trim().toUpperCase();
    final venc = partes.length > 1 ? partes.sublist(1).join(' / ').trim() : '';
    return '$_ordenActivaId|${linea['sku']}|$lote|$venc';
  }

  /// Registra en el pallet abierto una caja por registro (piezas = unidades de cada caja), todas con la
  /// misma foto de la fecha. La foto se pide una vez por SKU + lote + fecha en la OT: si ese lote ya tiene
  /// foto guardada, se usa la misma. Sin ninguna foto guardada no se registra nada.
  /// Devuelve las unidades registradas (0 si no se registró ninguna).
  Future<int> _registrarCajaOt(Map linea, String loteVenc, List<int> piezas, Map<String, String>? foto, String? ubicacion) async {
    final id = _ordenActivaId;
    if (id == null || piezas.isEmpty) return 0;
    final numero = ((_ovCabeceraActiva ?? const {})['numero_ov'] ?? 'OT').toString().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');
    final partes = loteVenc.split(' / ');
    final lote = partes.first.trim().isEmpty ? 'S/L' : partes.first.trim().toUpperCase();
    final venc = partes.length > 1 ? partes.sublist(1).join(' / ').trim() : '';
    final clave = _claveFotoOt(linea, loteVenc);
    final fotoNueva = foto;
    String ruta;
    if (fotoNueva == null || (fotoNueva['b64'] ?? '').isEmpty) {
      final previa = _otFotoPorLote[clave];
      if (previa == null) {
        _notificar('Falta la foto de la fecha: la caja NO se registró.', color: Colors.red);
        return 0;
      }
      ruta = previa;   // este SKU + lote + fecha ya tiene foto en la OT
    } else {
      // La subida empezó al tomar la foto; normalmente ya terminó. Si falló, se reintenta una vez aquí.
      final foto = fotoNueva;
      final enCurso = (foto['ruta'] ?? '').isEmpty ? null : _otSubidasFoto[foto['ruta']];
      final yaSubida = enCurso != null && await enCurso;
      ruta = yaSubida ? foto['ruta']! : '$numero/${linea['id_detalle']}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      if (!yaSubida) {
        try {
          await supabase.storage.from('fotos-picking').uploadBinary(
                ruta,
                base64Decode(foto['b64']!),
                fileOptions: const FileOptions(contentType: 'image/jpeg'),
              );
        } catch (e) {
          _notificar('La foto no se pudo guardar, la caja NO se registró. Revise la señal y confirme de nuevo: ${_mensajeError(e)}',
              color: Colors.red);
          return 0;
        }
      }
      _otSubidasFoto.remove(foto['ruta']);
    }
    int registradas = 0;
    for (final un in piezas) {
      try {
        await supabase.rpc('wms_ot_registrar_caja', params: {
          'p_orden_id': id,
          'p_id_detalle': (linea['id_detalle'] as num).toInt(),
          'p_lote': lote,
          'p_vencimiento': venc.isEmpty ? null : venc,
          'p_unidades': un,
          'p_fecha_leida': foto?['venc'],
          'p_foto_path': ruta,
          'p_ubicacion': ubicacion,
          'p_usuario': _usuarioRf(),
        });
        registradas += un;
        _otFotoPorLote[clave] = ruta;
      } catch (e) {
        _notificar('Se registraron $registradas UN; el resto NO: ${_mensajeError(e)}', color: Colors.red);
        break;
      }
    }
    await _cargarEstadoOt();
    return registradas;
  }

  /// Paso actual del picking OT: 1 OT, 2 pallet, 3 productos.
  int get _pasoOt {
    if (!_ovActivaEsOt || _otEstado == null || _otBuscarOtra) return 1;
    return (_otEstado?['lpn_abierto'] ?? '').toString().isEmpty ? 2 : 3;
  }

  Widget _indicadorPasosOt() {
    // Mismo formato que Recepción: barra oscura, círculos numerados, check en los pasos hechos
    const titulos = ['OT', 'LPN', 'Productos'];
    final paso = _pasoOt;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          for (var i = 0; i < titulos.length; i++)
            Expanded(
              child: InkWell(
                // Volver a un paso hecho: 1 = cambiar OT · 2 = cambiar el LPN (solo si el pallet no tiene cajas)
                onTap: (i + 1) < paso
                    ? () {
                        if (i == 0) {
                          setState(() { _otBuscarOtra = true; _txtBuscarOvPicking.clear(); });
                        } else {
                          _liberarPalletOt();
                        }
                      }
                    : null,
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 13,
                      backgroundColor: paso == i + 1
                          ? const Color(0xFF10B981)
                          : (paso > i + 1 ? const Color(0xFF1D4ED8) : const Color(0xFF334155)),
                      child: paso > i + 1
                          ? const Icon(Icons.check, size: 14, color: Colors.white)
                          : Text('${i + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                    ),
                    const SizedBox(height: 4),
                    Text(titulos[i], style: TextStyle(color: paso == i + 1 ? Colors.white : const Color(0xFF94A3B8), fontSize: 11, fontWeight: paso == i + 1 ? FontWeight.bold : FontWeight.normal)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Suelta el pallet abierto que todavía no tiene cajas (etiqueta equivocada o quedó tomada al salir):
  /// la etiqueta queda libre y se vuelve al paso 2 para escanear otra.
  Future<void> _liberarPalletOt() async {
    final id = _ordenActivaId;
    final lpn = (_otEstado?['lpn_abierto'] ?? '').toString();
    if (id == null || lpn.isEmpty || _otOcupado) return;
    final cajas = ((_palletOt(lpn)?['cajas'] as num?) ?? 0).toInt();
    if (cajas > 0) {
      _notificar('El pallet $lpn ya tiene $cajas caja(s): ciérrelo con CERRAR PALLET.', color: Colors.orange);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cambiar etiqueta LPN', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text('El pallet $lpn no tiene cajas.\n\nSe suelta y esa etiqueta queda libre para usarla después. '
            'Luego escanee la etiqueta LPN del pallet que va a armar.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('NO')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEA580C), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('SÍ, CAMBIAR LPN'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _otOcupado = true);
    try {
      await supabase.rpc('wms_ot_liberar_pallet', params: {'p_orden_id': id, 'p_usuario': _usuarioRf()});
      await _cargarEstadoOt();
      _notificar('$lpn liberado. Escanee la etiqueta LPN del pallet.', color: const Color(0xFF047857));
    } catch (e) {
      final m = e.toString();
      _notificar(m.contains('wms_ot_liberar_pallet') && (m.contains('PGRST202') || m.contains('Could not find'))
          ? 'Falta ejecutar 94_invgen_ciego_liberar_lpn.sql en Supabase.'
          : _mensajeError(e), color: Colors.red);
    } finally {
      if (mounted) setState(() => _otOcupado = false);
    }
  }

  /// Paso 2: escanear la etiqueta LPN del pallet (campo propio, cámara o pistola).
  Widget _pasoPalletOt(int totalPickeado) {
    final cerrados = ((_otEstado?['pallets'] as List?) ?? const [])
        .where((p) => (p as Map)['estado'] != 'ABIERTO').map((p) => p as Map).toList();
    Future<void> abrir() async {
      final cod = _txtLpnOt.text.trim().toUpperCase();
      if (cod.isEmpty) return;
      _txtLpnOt.clear();
      await _abrirPalletOt(cod);
    }
    return _TarjetaMovil(
      borderColor: const Color(0xFFEA580C),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('2. ESCANEE LA ETIQUETA LPN DEL PALLET',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF9A3412))),
        const SizedBox(height: 4),
        Text(cerrados.isEmpty
                ? 'Pegue una etiqueta LPN en el pallet vacío y escanéela para empezar.'
                : 'Pallet anterior cerrado. Escanee la etiqueta LPN del próximo pallet.',
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF7C2D12))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: TextField(
            controller: _txtLpnOt,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [UpperCaseTextFormatter()],
            onSubmitted: (_) => abrir(),
            decoration: const InputDecoration(
              labelText: 'Etiqueta LPN (ej: LPN-CCP-0001)',
              prefixIcon: Icon(Icons.pallet, color: Color(0xFFEA580C)),
              border: OutlineInputBorder(),
            ),
          )),
          const SizedBox(width: 8),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEA580C), foregroundColor: Colors.white, minimumSize: const Size(0, 52)),
            onPressed: _otOcupado ? null : () async {
              await _escanearParaCampo(_txtLpnOt, 'Escanear etiqueta LPN');
              await abrir();
            },
            child: const Icon(Icons.qr_code_scanner_rounded),
          ),
        ]),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, height: 46, child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEA580C), foregroundColor: Colors.white),
          onPressed: _otOcupado ? null : abrir,
          icon: const Icon(Icons.check),
          label: Text(_otOcupado ? 'ABRIENDO...' : 'ABRIR PALLET', style: const TextStyle(fontWeight: FontWeight.bold)),
        )),
        if (cerrados.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('${cerrados.length} pallet(s) cerrado(s) · toque uno para reimprimir su etiqueta:',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 4, children: cerrados.map((p) => ActionChip(
                avatar: const Icon(Icons.check_circle, size: 16, color: Color(0xFF047857)),
                label: Text('${p['lpn']} · ${p['cajas']} cj', style: const TextStyle(fontSize: 11)),
                onPressed: () => _imprimirPalletOt(p),
              )).toList()),
        ],
        if (totalPickeado > 0) ...[
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, height: 48, child: OutlinedButton.icon(
            onPressed: _finalizandoPicking ? null : () => _finalizarPickingOv(esModoFarmacia: true),
            icon: const Icon(Icons.check_circle_outline_rounded, color: Color(0xFF047857)),
            label: const Text('TERMINÉ LA OT: FINALIZAR PICKING', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF047857))),
          )),
        ],
      ]),
    );
  }

  Widget _tarjetaPalletOt() {
    final lpn = (_otEstado?['lpn_abierto'] ?? '').toString();
    final actual = _palletOt(lpn);
    final cerrados = ((_otEstado?['pallets'] as List?) ?? const [])
        .where((p) => (p as Map)['estado'] != 'ABIERTO').map((p) => p as Map).toList();
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFEA580C), width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.pallet, color: Color(0xFFEA580C)),
          const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('PALLET EN ARMADO (OT A CONCEPCIÓN)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF9A3412))),
            Text(lpn.isEmpty ? 'ESCANEE LA ETIQUETA LPN' : lpn,
                style: TextStyle(fontSize: lpn.isEmpty ? 16 : 20, fontWeight: FontWeight.w900,
                    color: lpn.isEmpty ? const Color(0xFFB91C1C) : null)),
            Text(lpn.isEmpty
                    ? 'Escanee en el campo de producto la etiqueta LPN del pallet que va a armar.'
                    : '${actual?['cajas'] ?? 0} cajas · ${actual?['unidades'] ?? 0} UN · 1 foto de la fecha por cada lote / fecha',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF7C2D12))),
          ])),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEA580C), foregroundColor: Colors.white),
            onPressed: _otOcupado || ((actual?['cajas'] as num?) ?? 0) == 0 ? null : _cerrarPalletOt,
            icon: const Icon(Icons.inventory_2_outlined),
            label: const Text('CERRAR PALLET', style: TextStyle(fontSize: 12)),
          )),
          if (lpn.isNotEmpty && ((actual?['cajas'] as num?) ?? 0) == 0) ...[
            const SizedBox(width: 6),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF9A3412), side: const BorderSide(color: Color(0xFFEA580C))),
              onPressed: _otOcupado ? null : _liberarPalletOt,
              icon: const Icon(Icons.swap_horiz_rounded, size: 18),
              label: const Text('CAMBIAR LPN', style: TextStyle(fontSize: 12)),
            ),
          ],
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Imprimir contenido del pallet actual',
            onPressed: actual == null ? null : () => _imprimirPalletOt(actual),
            icon: const Icon(Icons.print_outlined),
          ),
        ]),
        if (cerrados.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: cerrados.map((p) => ActionChip(
                avatar: const Icon(Icons.check_circle, size: 16, color: Color(0xFF047857)),
                label: Text('${p['lpn']} · ${p['cajas']} cj', style: const TextStyle(fontSize: 11)),
                onPressed: () => _imprimirPalletOt(p),
              )).toList()),
        ],
      ]),
    );
  }

  Future _procesarEscaneoFarmacia() async {
    final rawScan = _txtScanFarmacia.text.trim().toUpperCase();
    if (rawScan.isEmpty) return;
    _txtScanFarmacia.clear();

    // OT a Concepción: la etiqueta LPN escaneada abre el pallet (el WMS ya no genera LPN solo)
    if (_ovActivaEsOt && RegExp(r'^LPN-?(CCP-?)?\d+$').hasMatch(rawScan)) {
      await _abrirPalletOt(rawScan);
      return;
    }

    if (_lineasOvFarmacia.isEmpty) {
      _notificar('Primero llame una OV escribiendo su número arriba.', color: Colors.orange);
      return;
    }

    int indexMatch = _lineasOvFarmacia.indexWhere((rawL) {
      final l = rawL as Map;
      if (l['sku'] == rawScan) return true;
      final List barcodes = l['barcodes'] ?? [];
      return barcodes.any((b) => (b as Map)['codigo_barras'] == rawScan);
    });

    if (indexMatch != -1) {
      final Map linea = _lineasOvFarmacia[indexMatch] as Map;
      final int cantSolicitada = (linea['solicitado'] as num?)?.toInt() ?? 0;
      final int cantPickeada = (linea['pickeado'] as num?)?.toInt() ?? 0;

      int multiplo = 1;
      if (linea['sku'] == rawScan) {
        multiplo = 1;
      } else {
        final List barcodes = linea['barcodes'] ?? [];
        final bMatch = barcodes.firstWhere(
          (b) => (b as Map)['codigo_barras'] == rawScan,
          orElse: () => {'multiplo': 1},
        ) as Map;
        multiplo = (bMatch['multiplo'] as num?)?.toInt() ?? 1;
      }

      if (cantPickeada >= cantSolicitada) {
        _notificar('¡Línea completada! Ya pickeaste lo solicitado de ${linea['sku']}', color: Colors.orange);
        return;
      }

      List lotesDisponibles = [];
      try {
        final skuRaiz = skuBase(linea['sku']);
        final Map agrupado = {};

        // SKU exacto (antes ilike '%SKU%' traía lotes de otros productos) y sin lotes bloqueados por QA
        final resInv = await supabase
            .from('bodega_inventario_ubicacion')
            .select('codigo_ubicacion, lote, fecha_vencimiento_cl, cantidad_unidades, bodega')
            .inFilter('sku', [skuRaiz, '$skuRaiz-FA']);
        for (var r in (resInv as List)) {
          if (!_perteneceABodegaActiva(r as Map)) continue;
          final ubi = (r['codigo_ubicacion'] ?? 'RACK').toString().trim().toUpperCase();
          if (_esUbicacionMerma(ubi)) continue;
          if (loteBloqueadoPorQa(r['lote'])) continue;
          final l = (r['lote'] ?? 'S/L').toString().split('|QA:').first.trim().toUpperCase();
          final v = (r['fecha_vencimiento_cl'] ?? '').toString().trim();
          final int c = (r['cantidad_unidades'] as num?)?.toInt() ?? 0;
          if (c > 0) {
            final loteVenc = v.isNotEmpty ? '$l / $v' : l;
            final key = '$loteVenc [Rack: $ubi]';
            agrupado[key] = ((agrupado[key] as int?) ?? 0) + c;
          }
        }

        final resRec = await supabase
            .from('registro_recepcion')
            .select('lote, fecha_vencimiento_cl, unidades_totales, bodega')
            .inFilter('sku', [skuRaiz, '$skuRaiz-FA']);
        for (var r in (resRec as List)) {
          if (!_perteneceABodegaActiva(r as Map)) continue;
          if (loteBloqueadoPorQa(r['lote'])) continue;
          final l = (r['lote'] ?? 'S/L').toString().split('|QA:').first.trim().toUpperCase();
          final v = (r['fecha_vencimiento_cl'] ?? '').toString().trim();
          final int c = (r['unidades_totales'] as num?)?.toInt() ?? 0;
          if (l.isNotEmpty && l != 'S/L') {
            final key = v.isNotEmpty ? '$l / $v' : l;
            if (!agrupado.containsKey(key)) agrupado[key] = c;
          }
        }

        lotesDisponibles = agrupado.entries.map((e) => {'lote_venc': e.key.toString(), 'stock': e.value as int}).toList();
        // Primero lo que está en picking (nivel 01), después reserva; dentro de cada grupo, más stock primero
        final ubiFija = (linea['ubicacion_picking'] ?? '').toString();
        int prioridadUbi(String k) {
          final u = RegExp(r'\[Rack: ([^\]]+)\]').firstMatch(k)?.group(1) ?? '';
          if (ubiFija.isNotEmpty && u == ubiFija) return -1;   // su ubicación de picking asignada
          if (_esPickingParaSku(u, ubiFija)) return 0;        // Giwi: otro nivel 01 es almacenamiento
          if (u == 'ZONA-PICKING') return 1;
          return u.isEmpty ? 3 : 2;
        }
        lotesDisponibles.sort((a, b) {
          final ka = (a as Map)['lote_venc'].toString(), kb = (b as Map)['lote_venc'].toString();
          final pa = prioridadUbi(ka), pb = prioridadUbi(kb);
          if (pa != pb) return pa.compareTo(pb);
          return (b['stock'] as int).compareTo(a['stock'] as int);
        });
      } catch (_) {}

      // OT a Concepción: cada caja va al pallet LPN abierto y pide la foto de la fecha
      final bool esOt = _ovActivaEsOt;
      // OT: el lote se elige por LOTE y FECHA, sin ubicación (se suma el stock de todas las ubicaciones).
      // Al cerrar el picking el stock se descuenta del picking nivel 01 y luego por vencimiento (FEFO).
      if (esOt && lotesDisponibles.isNotEmpty) {
        final Map<String, int> porLote = {};
        final Set<String> conInventario = {};
        for (final e in lotesDisponibles) {
          final k = (e as Map)['lote_venc'].toString();
          if (k.contains(' [Rack:')) conInventario.add(k.split(' [Rack:').first.trim());
        }
        for (final e in lotesDisponibles) {
          final k = (e as Map)['lote_venc'].toString();
          final base = k.split(' [Rack:').first.trim();
          // un lote que solo figura en recepción cuenta solo si no está en ninguna ubicación (como antes)
          if (!k.contains(' [Rack:') && conInventario.contains(base)) continue;
          porLote[base] = (porLote[base] ?? 0) + ((e['stock'] as num?)?.toInt() ?? 0);
        }
        DateTime? vencDeOpcion(String k) {
          final m = RegExp(r'(\d{1,2})[-/](\d{1,2})[-/](\d{4})').firstMatch(k.split(' / ').length > 1 ? k.split(' / ').sublist(1).join(' / ') : '');
          if (m == null) return null;
          return DateTime.tryParse('${m.group(3)}-${m.group(2)!.padLeft(2, '0')}-${m.group(1)!.padLeft(2, '0')}');
        }
        lotesDisponibles = porLote.entries.map((e) => {'lote_venc': e.key, 'stock': e.value}).toList();
        lotesDisponibles.sort((a, b) {
          final fa = vencDeOpcion((a as Map)['lote_venc'].toString()), fb = vencDeOpcion((b as Map)['lote_venc'].toString());
          if (fa != null && fb != null && fa != fb) return fa.compareTo(fb);   // vence antes, primero
          if (fa == null && fb != null) return 1;
          if (fa != null && fb == null) return -1;
          return (b['stock'] as int).compareTo(a['stock'] as int);
        });
      }
      if (esOt && _otEstado == null) {
        await _cargarEstadoOt();
        if (_otEstado == null) return;
      }
      if (esOt && (_otEstado?['lpn_abierto'] ?? '').toString().isEmpty) {
        _notificar('Escanee primero la etiqueta LPN del pallet que va a armar.', color: Colors.orange);
        return;
      }
      final int multCaja = esOt ? _multCajaLinea(linea) : 1;

      // Estado del diálogo FUERA del builder: al volver de la cámara el diálogo se reconstruye y, si estas
      // variables vivieran dentro, la foto tomada y lo escrito se perdían (el botón no se actualizaba).
      String loteSeleccionado = lotesDisponibles.isNotEmpty
          ? (lotesDisponibles.first as Map)['lote_venc'].toString()
          : 'NUEVO_MANUAL';
      final txtLoteManual = TextEditingController(text: 'S/L');
      final txtVencManual = TextEditingController();

      int cantSugerida = multiplo;
      int faltante = cantSolicitada - cantPickeada;
      if (faltante < cantSugerida) cantSugerida = faltante;
      final txtCant = TextEditingController(text: cantSugerida.toString());
      // OT: se pickea en cajas (múltiplo de la caja) + unidades sueltas
      final txtCajasOt = TextEditingController(text: (faltante >= multCaja ? 1 : 0).toString());
      final txtSueltasOt = TextEditingController(text: (faltante >= multCaja ? 0 : faltante).toString());
      int totalOt() => (int.tryParse(txtCajasOt.text.trim()) ?? 0) * multCaja + (int.tryParse(txtSueltasOt.text.trim()) ?? 0);
      Map<String, String>? fotoOt;
      String avisoOt = '';
      Color colorAvisoOt = const Color(0xFF047857);
      if (!mounted) return;
      final resultado = await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {

          return StatefulBuilder(
            builder: (context, setStateSB) {
              return AlertDialog(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Confirmar Picking (${_etiquetaGrupoMarca(linea)})', style: TextStyle(fontSize: 12, color: Colors.grey[700])),
                    Text('${linea['sku']} - ${linea['descripcion']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  ],
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(6)),
                        child: Text('Faltan $faltante UN para completar.', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A), fontSize: 13)),
                      ),
                      if (esOt) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(color: const Color(0xFFFFF7ED), borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFFEA580C))),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Va al pallet ${_otEstado?['lpn_abierto'] ?? '-'}',
                                style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF9A3412), fontSize: 13)),
                            if (multCaja > 1)
                              Text('Caja de $multCaja UN · faltan ${_textoCajas(faltante, multCaja)}',
                                  style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF7C2D12), fontSize: 14)),
                          ]),
                        ),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                                backgroundColor: fotoOt != null ? const Color(0xFF047857) : const Color(0xFFEA580C),
                                foregroundColor: Colors.white),
                            icon: Icon(fotoOt != null ? Icons.check_circle : Icons.photo_camera),
                            label: Text(fotoOt != null
                                ? 'FOTO TOMADA · REPETIR'
                                : (loteSeleccionado != 'NUEVO_MANUAL' &&
                                        _otFotoPorLote.containsKey(_claveFotoOt(linea, loteSeleccionado)))
                                    ? 'ESTE LOTE YA TIENE FOTO · OTRA (OPCIONAL)'
                                    : 'FOTO DE LA FECHA (OBLIGATORIA)'),
                            onPressed: () async {
                              final r = await _leerLoteVencConFoto(guardarSinLectura: true);
                              if (r == null) return;
                              fotoOt = r;
                              if ((r['lote'] ?? '').isEmpty && (r['venc'] ?? '').isEmpty) {
                                avisoOt = 'Foto guardada, pero no se leyó la fecha: elija el lote a mano.';
                                colorAvisoOt = Colors.orange;
                                setStateSB(() {});
                                return;
                              }
                              // Con lo leído se busca el lote: primero por lote, después por fecha (con su alternativa)
                              final fechas = _fechasConAlternativa(r['venc'] ?? '');
                              final loteLeido = (r['lote'] ?? '').trim().toUpperCase();
                              String? encontrado;
                              String vencDe(String k) {
                                final cab = k.split(' [Rack:').first;
                                final partes = cab.split(' / ');
                                return partes.length > 1
                                    ? (normalizarFechaSql(partes.sublist(1).join(' / ').trim().replaceAll('/', '-')) ?? '')
                                    : '';
                              }
                              if (loteLeido.isNotEmpty) {
                                for (final e in lotesDisponibles) {
                                  final k = (e as Map)['lote_venc'].toString();
                                  if (k.split(' [Rack:').first.split(' / ').first.trim().toUpperCase() == loteLeido) {
                                    encontrado = k;
                                    break;
                                  }
                                }
                              }
                              if (encontrado == null) {
                                buscar:
                                for (final f in fechas) {
                                  for (final e in lotesDisponibles) {
                                    final k = (e as Map)['lote_venc'].toString();
                                    if (vencDe(k) == f) {
                                      encontrado = k;
                                      break buscar;
                                    }
                                  }
                                }
                              }
                              if (encontrado != null) {
                                loteSeleccionado = encontrado;
                                final loteTxt = encontrado.split(' [Rack:').first;
                                final fechaTxt = fechas.isEmpty ? '-' : fechas.first;
                                avisoOt = 'Fecha leída $fechaTxt → $loteTxt';
                                colorAvisoOt = const Color(0xFF047857);
                              } else {
                                final fechaTxt = fechas.isEmpty ? '(sin fecha)' : fechas.first;
                                avisoOt = 'No hay stock con vencimiento $fechaTxt. Revise la caja o elija el lote a mano.';
                                colorAvisoOt = Colors.red;
                              }
                              setStateSB(() {});
                            },
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.only(top: 4, bottom: 6),
                          child: Text('Una foto por lote y fecha: si ese lote ya tiene foto en esta OT no se pide de nuevo. '
                              'Todas las cajas que registre aquí deben tener ESE lote y fecha.',
                              style: TextStyle(fontSize: 11, color: Color(0xFF7C2D12))),
                        ),
                        if (avisoOt.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(avisoOt, style: TextStyle(color: colorAvisoOt, fontWeight: FontWeight.bold, fontSize: 12)),
                          ),
                      ],
                      if (lotesDisponibles.isNotEmpty)
                        DropdownButtonFormField(
                          value: loteSeleccionado,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Lote / Vencimiento en Stock', border: OutlineInputBorder()),
                          items: [
                            ...lotesDisponibles.map((rawE) {
                              final e = rawE as Map;
                              return DropdownMenuItem(
                                value: e['lote_venc'].toString(),
                                child: Text('${e['lote_venc']} (Disp: ${e['stock']} UN)', style: const TextStyle(fontSize: 12)),
                              );
                            }),
                            const DropdownMenuItem(
                              value: 'NUEVO_MANUAL',
                              child: Text('OTRO / SIN LOTE', style: TextStyle(color: Color(0xFF1D4ED8), fontWeight: FontWeight.bold, fontSize: 12)),
                            ),
                          ],
                          onChanged: (v) => setStateSB(() => loteSeleccionado = (v ?? 'NUEVO_MANUAL').toString()),
                        ),
                      if (lotesDisponibles.isEmpty || loteSeleccionado == 'NUEVO_MANUAL') ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: txtLoteManual,
                          textCapitalization: TextCapitalization.characters,
                          inputFormatters: [UpperCaseTextFormatter()],
                          decoration: const InputDecoration(labelText: 'Lote Físico (o S/L)', prefixIcon: Icon(Icons.qr_code_scanner), border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: txtVencManual,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FechaInputFormatter()],
                          decoration: const InputDecoration(labelText: 'Vencimiento (DD/MM/YYYY)', hintText: 'DD/MM/YYYY', prefixIcon: Icon(Icons.calendar_today), border: OutlineInputBorder()),
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (esOt && multCaja > 1) ...[
                        Row(children: [
                          Expanded(child: TextField(
                            controller: txtCajasOt,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setStateSB(() {}),
                            decoration: InputDecoration(labelText: 'Cajas (de $multCaja)', prefixIcon: const Icon(Icons.inventory_2_outlined), border: const OutlineInputBorder()),
                          )),
                          const SizedBox(width: 8),
                          Expanded(child: TextField(
                            controller: txtSueltasOt,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setStateSB(() {}),
                            decoration: const InputDecoration(labelText: 'UN sueltas', border: OutlineInputBorder()),
                          )),
                        ]),
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('Total: ${totalOt()} UN', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        ),
                      ] else
                        TextField(
                          controller: txtCant,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Cantidad Total a Extraer (UN)', prefixIcon: Icon(Icons.format_list_numbered), border: OutlineInputBorder()),
                        ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('Cancelar', style: TextStyle(color: Colors.red))),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
                    icon: const Icon(Icons.check),
                    label: const Text('Confirmar Extracción'),
                    onPressed: () async {
                      String loteFinal = '';
                      String? ubiPick;
                      if (loteSeleccionado == 'NUEVO_MANUAL') {
                        final v = txtVencManual.text.trim();
                        final l = txtLoteManual.text.trim().isEmpty ? 'S/L' : txtLoteManual.text.trim().toUpperCase();
                        loteFinal = v.isNotEmpty ? '$l / $v' : l;
                      } else {
                        loteFinal = loteSeleccionado.split(' [Rack:').first.trim();
                        ubiPick = RegExp(r'\[Rack:\s*([^\]]+)\]').firstMatch(loteSeleccionado)?.group(1)?.trim();
                      }
                      int cant = (esOt && multCaja > 1) ? totalOt() : (int.tryParse(txtCant.text.trim()) ?? 0);
                      if (cant <= 0) return;
                      if (esOt && fotoOt == null && !_otFotoPorLote.containsKey(_claveFotoOt(linea, loteFinal))) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                            content: Text('La foto de la fecha es obligatoria. Tómela antes de confirmar.'), backgroundColor: Colors.orange));
                        return;
                      }
                      if (loteSeleccionado != 'NUEVO_MANUAL') {
                        final elegido = lotesDisponibles.firstWhere(
                          (e) => (e as Map)['lote_venc'].toString() == loteSeleccionado,
                          orElse: () => null,
                        );
                        final stockLote = elegido == null ? null : ((elegido as Map)['stock'] as num?)?.toInt();
                        if (stockLote != null && cant > stockLote) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Solo hay $stockLote UN de ese lote en la ubicación.'), backgroundColor: Colors.red),
                          );
                          return;
                        }
                      }
                      // Varias cajas con un solo lote/fecha: se confirma que de verdad va todo igual
                      final int nCajas = multCaja > 1 ? (cant ~/ multCaja) + (cant % multCaja > 0 ? 1 : 0) : cant;
                      if (esOt && nCajas > 1) {
                        final partesLv = loteFinal.split(' / ');
                        final loteTxt = partesLv.first.trim().isEmpty ? 'S/L' : partesLv.first.trim();
                        final fechaTxt = partesLv.length > 1 ? partesLv.sublist(1).join(' / ').trim() : 'sin fecha';
                        final mismo = await showDialog<bool>(
                          context: context,
                          barrierDismissible: false,
                          builder: (c2) => AlertDialog(
                            title: const Text('¿Va todo con la misma fecha?', style: TextStyle(fontWeight: FontWeight.bold)),
                            content: Text('Va a registrar ${multCaja > 1 ? '$nCajas cajas' : '$nCajas UN'} '
                                '(${_textoCajas(cant, multCaja)}) con:\n\nLote $loteTxt\nVence $fechaTxt\n\n'
                                '¿Revisó que TODAS tienen ese mismo lote y fecha?'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(c2, false), child: const Text('NO, HAY OTRA FECHA')),
                              ElevatedButton(onPressed: () => Navigator.pop(c2, true), child: const Text('SÍ, MISMA FECHA')),
                            ],
                          ),
                        );
                        if (mismo != true) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                duration: Duration(seconds: 6),
                                content: Text('Deje en Cajas solo las que tienen esta fecha y confirme. '
                                    'Las de otra fecha regístrelas después, con su propia foto.'),
                                backgroundColor: Colors.orange));
                          }
                          return;
                        }
                      }
                      if (!ctx.mounted) return;
                      Navigator.of(ctx).pop({'lote_venc': loteFinal, 'cantidad': cant, 'ubicacion': ubiPick,
                          if (esOt) 'foto': fotoOt});
                    },
                  ),
                ],
              );
            },
          );
        },
      );

      if (resultado == null) return;

      final Map resMap = resultado as Map;
      final String loteEscaneado = resMap['lote_venc'].toString();
      int cantidadASumar = (resMap['cantidad'] as num).toInt();

      if (esOt) {
        if ((cantPickeada + cantidadASumar) > cantSolicitada) cantidadASumar = cantSolicitada - cantPickeada;
        if (cantidadASumar <= 0) return;
        // Una caja por registro (la etiqueta del pallet cuenta bien las cajas); el resto como sueltas
        final List<int> piezas = [];
        int resto = cantidadASumar;
        while (resto > 0) {
          final p = multCaja > 1 && resto >= multCaja ? multCaja : resto;
          piezas.add(p);
          resto -= p;
        }
        final registradas = await _registrarCajaOt(linea, loteEscaneado, piezas,
            resMap['foto'] as Map<String, String>?, resMap['ubicacion']?.toString());
        if (registradas <= 0) return;
        cantidadASumar = registradas;
      }

      setState(() {
        if ((cantPickeada + cantidadASumar) > cantSolicitada) {
          cantidadASumar = cantSolicitada - cantPickeada;
        }
        linea['pickeado'] = cantPickeada + cantidadASumar;
        final Map lotesAsignados = (linea['lotes_pickeados'] as Map?) ?? {};
        lotesAsignados[loteEscaneado] = ((lotesAsignados[loteEscaneado] as int?) ?? 0) + cantidadASumar;
        linea['lotes_pickeados'] = lotesAsignados;
        if (cantidadASumar > 0) {
          final List picks = (linea['picks_nuevos'] as List?) ?? [];
          picks.add({'lote_venc': loteEscaneado, 'cantidad': cantidadASumar, 'ubicacion': resMap['ubicacion']});
          linea['picks_nuevos'] = picks;
        }
      });
      _notificar('Extraído: $cantidadASumar UN', color: const Color(0xFF047857));
    } else {
      _notificar('El código $rawScan no pertenece a esta OV.', color: Colors.red);
    }
  }
}
