// ignore_for_file: invalid_use_of_protected_member
// Módulo 16: inventario general (conteo ciego).
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfInventarioGeneral on _TerminalRfScreenState {
  Future<void> _cargarInvgen() async {
    if (_cargandoInvgen) return;
    setState(() => _cargandoInvgen = true);
    try {
      final res = await rpcLectura('wms_invgen_mis_tareas', {'p_bodega': bodegaActiva, 'p_usuario': _usuarioRf()});
      if (!mounted) return;
      final m = Map<String, dynamic>.from(res as Map);
      setState(() {
        _invgenEvento = m['evento'] == null ? null : Map<String, dynamic>.from(m['evento'] as Map);
        _invgenTareas = List<Map<String, dynamic>>.from((m['tareas'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)));
        if (_invgenTarea != null) {
          final id = _invgenTarea!['id'];
          final sigue = _invgenTareas.where((t) => t['id'] == id && t['estado'] == 'PENDIENTE');
          if (sigue.isEmpty) _invgenTarea = null;
        }
      });
    } catch (e, st) {
      registrarErrorApp('INVENTARIO_GENERAL', e, st);
      _notificar('No se pudo cargar el inventario general: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _cargandoInvgen = false);
    }
  }

  String _invgenNombreTipo(String t) => t == 'ALTURA' ? 'Altura' : (t == 'PICKING' ? 'Picking' : 'Otras');

  void _abrirTareaInvgen(Map<String, dynamic> t, {bool validada = false}) {
    if (t['estado'] != 'PENDIENTE') {
      _notificar('${t['conteo']} ya fue contado.', color: Colors.orange);
      return;
    }
    setState(() {
      _invgenTarea = t;
      _invgenUbicacionValidada = validada;
      _invgenOcupada = null;
      _invgenBorradores.putIfAbsent((t['id'] as num).toInt(), () => []);
      _txtInvgenUbic.clear();
      _txtInvgenCodigo.clear();
    });
  }

  /// Escanear una ubicación desde la lista: abre su conteo ya validado.
  void _invgenBuscarUbicacionEscaneada(String raw) {
    final u = _normalizarRackOCodigo(raw);
    if (u.isEmpty) return;
    final t = _invgenTareas.where((x) => x['ubicacion'] == u && x['estado'] == 'PENDIENTE').toList();
    if (t.isEmpty) {
      final hecha = _invgenTareas.any((x) => x['ubicacion'] == u);
      _notificar(hecha ? '$u ya fue contada por usted.' : '$u no está asignada a usted en este inventario.',
          color: Colors.orange);
      return;
    }
    t.sort((a, b) => ((b['ronda'] as num?) ?? 1).compareTo((a['ronda'] as num?) ?? 1));
    _abrirTareaInvgen(t.first, validada: true);
  }

  void _invgenValidarUbicacion(String raw) {
    final u = _normalizarRackOCodigo(raw);
    if (u.isEmpty || _invgenTarea == null) return;
    if (u == _invgenTarea!['ubicacion']) {
      setState(() {
        _invgenUbicacionValidada = true;
        _txtInvgenUbic.clear();
      });
    } else {
      _notificar('Escaneó $u, pero el conteo es de ${_invgenTarea!['ubicacion']}.', color: const Color(0xFFB91C1C));
    }
  }

  List<Map<String, dynamic>> get _invgenLineas =>
      _invgenTarea == null ? [] : (_invgenBorradores[(_invgenTarea!['id'] as num).toInt()] ?? []);

  /// Diálogo de cantidad: cajas + unidades sueltas (y lote / vencimiento / SKU cuando hace falta).
  Future<Map<String, dynamic>?> _invgenDialogoLinea({
    required String titulo,
    String? lpn,
    String? sku,
    String? descripcion,
    int multiplo = 1,
    String? lote,
    String? vencimiento,
    List<Map<String, dynamic>> lotesConocidos = const [],
    bool editarProducto = false,
    bool pedirMotivo = false,
  }) async {
    final txtSku = TextEditingController(text: sku ?? '');
    final txtLote = TextEditingController(text: lote ?? '');
    final txtVenc = TextEditingController(text: vencimiento ?? '');
    final txtCajas = TextEditingController();
    final txtSueltas = TextEditingController();
    final txtDetalle = TextEditingController();
    String? motivo;
    int mult = multiplo < 1 ? 1 : multiplo;
    String? descr = descripcion;
    return showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        final cajas = int.tryParse(txtCajas.text.trim()) ?? 0;
        final sueltas = int.tryParse(txtSueltas.text.trim()) ?? 0;
        final total = cajas * mult + sueltas;
        return AlertDialog(
          title: Text(titulo, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (lpn != null) Text('LPN: $lpn', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              if (editarProducto)
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: txtSku,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [UpperCaseTextFormatter()],
                      decoration: const InputDecoration(labelText: 'SKU o código de barras *', isDense: true),
                      onSubmitted: (v) async {
                        final r = await _resolverSkuDesdeCodigoOGtin(v);
                        if (r['encontrado'] == true) {
                          setD(() {
                            txtSku.text = r['sku'].toString();
                            mult = (r['multiplo'] as num?)?.toInt() ?? 1;
                            descr = r['descripcion']?.toString();
                          });
                        }
                      },
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    onPressed: () async {
                      await _escanearParaCampo(txtSku, 'Escanear producto');
                      final r = await _resolverSkuDesdeCodigoOGtin(txtSku.text);
                      if (r['encontrado'] == true) {
                        setD(() {
                          txtSku.text = r['sku'].toString();
                          mult = (r['multiplo'] as num?)?.toInt() ?? 1;
                          descr = r['descripcion']?.toString();
                        });
                      }
                    },
                  ),
                ])
              else
                Text('SKU: ${sku ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              if (descr != null && descr!.isNotEmpty)
                Text(descr!, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
              Text('Caja = $mult UN', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
              const SizedBox(height: 8),
              if (lotesConocidos.isNotEmpty)
                Wrap(spacing: 6, runSpacing: 4, children: lotesConocidos.map((l) {
                  final lt = (l['lote'] ?? '').toString();
                  return ActionChip(
                    label: Text(lt, style: const TextStyle(fontSize: 11)),
                    onPressed: () => setD(() {
                      txtLote.text = lt;
                      final v = (l['vencimiento'] ?? '').toString();
                      if (v.isNotEmpty) txtVenc.text = v;
                    }),
                  );
                }).toList()),
              TextField(
                controller: txtLote,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UpperCaseTextFormatter()],
                decoration: const InputDecoration(labelText: 'Lote (vacío = S/L)', isDense: true),
              ),
              TextField(
                controller: txtVenc,
                decoration: const InputDecoration(labelText: 'Vencimiento (dd-mm-aaaa)', isDense: true),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: txtCajas,
                    autofocus: !editarProducto,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Cajas', isDense: true),
                    onChanged: (_) => setD(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: txtSueltas,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Unidades sueltas', isDense: true),
                    onChanged: (_) => setD(() {}),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              Text('Total: $total UN', style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
              if (pedirMotivo) ...[
                const SizedBox(height: 10),
                const Text('No estaba aquí según el WMS: indique el motivo.',
                    style: TextStyle(fontSize: 11, color: Color(0xFFB91C1C), fontWeight: FontWeight.bold)),
                DropdownButtonFormField<String>(
                  value: motivo,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Motivo *', isDense: true),
                  items: _TerminalRfScreenState._invgenMotivosHallazgo.map((m) => DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 12)))).toList(),
                  onChanged: (v) => setD(() => motivo = v),
                ),
                if (motivo == 'Otro')
                  TextField(
                    controller: txtDetalle,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [UpperCaseTextFormatter()],
                    decoration: const InputDecoration(labelText: 'Detalle *', isDense: true),
                  ),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCELAR')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white),
              onPressed: () {
                if (txtSku.text.trim().isEmpty) {
                  _notificar('Indique el SKU.', color: Colors.orange);
                  return;
                }
                if (total <= 0) {
                  _notificar('Ingrese cajas o unidades.', color: Colors.orange);
                  return;
                }
                if (pedirMotivo && (motivo == null || (motivo == 'Otro' && txtDetalle.text.trim().isEmpty))) {
                  _notificar('El motivo es obligatorio.', color: Colors.orange);
                  return;
                }
                Navigator.pop(ctx, {
                  'lpn': lpn,
                  'sku': txtSku.text.trim().toUpperCase(),
                  'descripcion': descr,
                  'lote': txtLote.text.trim().isEmpty ? 'S/L' : txtLote.text.trim().toUpperCase(),
                  'vencimiento': txtVenc.text.trim(),
                  'cajas': cajas,
                  'sueltas': sueltas,
                  'unidades': total,
                  'motivo': pedirMotivo ? (motivo == 'Otro' ? 'OTRO · ${txtDetalle.text.trim()}' : motivo) : null,
                });
              },
              child: const Text('AGREGAR'),
            ),
          ],
        );
      }),
    );
  }

  /// Altura / Otras: se escanea el LPN del pallet y se confirman las cajas.
  Future<void> _invgenAgregarLpn(String raw) async {
    final t = _invgenTarea;
    if (t == null) return;
    final lpn = raw.trim().toUpperCase();
    if (lpn.isEmpty) return;
    if (_invgenLineas.any((l) => (l['lpn'] ?? '') == lpn)) {
      _notificar('$lpn ya está en este conteo.', color: Colors.orange);
      return;
    }
    try {
      final info = Map<String, dynamic>.from(await rpcLectura('wms_invgen_lpn_info',
          {'p_evento': _invgenEvento?['id'], 'p_lpn': lpn, 'p_ubicacion': t['ubicacion']}) as Map);
      final conocido = info['conocido'] == true;
      final venc = (info['vencimiento'] ?? '').toString();
      final linea = await _invgenDialogoLinea(
        titulo: conocido ? 'Contar pallet' : 'LPN no registrado en el WMS',
        lpn: lpn,
        sku: info['sku']?.toString(),
        descripcion: info['descripcion']?.toString(),
        multiplo: (info['multiplo'] as num?)?.toInt() ?? 1,
        lote: info['lote']?.toString(),
        vencimiento: venc.length >= 10 ? '${venc.substring(8, 10)}-${venc.substring(5, 7)}-${venc.substring(0, 4)}' : venc,
        editarProducto: !conocido,
        pedirMotivo: info['en_ubicacion'] != true,
      );
      if (linea != null) setState(() => _invgenLineas.add(linea));
    } catch (e, st) {
      registrarErrorApp('INVENTARIO_GENERAL', e, st);
      _notificar('No se pudo leer el LPN: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      _txtInvgenCodigo.clear();
    }
  }

  /// Picking (y pallets sin LPN): se escanea el producto y se ingresa lote + cajas.
  Future<void> _invgenAgregarProducto(String raw, {bool sinLpn = false}) async {
    final t = _invgenTarea;
    if (t == null) return;
    String? sku;
    String? descr;
    int mult = 1;
    if (raw.trim().isNotEmpty) {
      final r = await _resolverSkuDesdeCodigoOGtin(raw);
      if (r['encontrado'] != true) {
        _notificar('No se encontró el producto ${raw.trim()} en la maestra.', color: const Color(0xFFB91C1C));
        _txtInvgenCodigo.clear();
        return;
      }
      sku = r['sku'].toString();
      descr = r['descripcion']?.toString();
      mult = (r['multiplo'] as num?)?.toInt() ?? 1;
    }
    try {
      List<Map<String, dynamic>> lotes = [];
      bool enUbic = false;
      if (sku != null) {
        final info = Map<String, dynamic>.from(await rpcLectura('wms_invgen_lotes_sku',
            {'p_evento': _invgenEvento?['id'], 'p_sku': sku, 'p_ubicacion': t['ubicacion']}) as Map);
        lotes = List<Map<String, dynamic>>.from((info['lotes'] as List? ?? const []).map((e) {
          final m = Map<String, dynamic>.from(e as Map);
          final v = (m['vencimiento'] ?? '').toString();
          if (v.length >= 10) m['vencimiento'] = '${v.substring(8, 10)}-${v.substring(5, 7)}-${v.substring(0, 4)}';
          return m;
        }));
        enUbic = info['en_ubicacion'] == true;
      }
      final linea = await _invgenDialogoLinea(
        titulo: sinLpn ? 'Pallet / producto sin LPN' : 'Contar producto',
        sku: sku,
        descripcion: descr,
        multiplo: mult,
        lotesConocidos: lotes,
        lote: lotes.length == 1 ? lotes.first['lote']?.toString() : null,
        vencimiento: lotes.length == 1 ? lotes.first['vencimiento']?.toString() : null,
        editarProducto: sku == null,
        pedirMotivo: sku == null || !enUbic,
      );
      if (linea != null) setState(() => _invgenLineas.add(linea));
    } catch (e, st) {
      registrarErrorApp('INVENTARIO_GENERAL', e, st);
      _notificar('No se pudo leer el producto: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      _txtInvgenCodigo.clear();
    }
  }

  /// Caja y display del SKU según la maestra (misma regla del servidor: fila CAJA o la de mayor múltiplo).
  Future<Map<String, int>> _invgenEmpaque(String sku) async {
    int caja = 1, display = 0;
    try {
      final filas = await supabase.from('maestra_sku').select('multiplo, unidad_medida, activo').eq('sku', sku);
      int maxMult = 1;
      int? cajaUm;
      int? disp;
      for (final f in filas) {
        if (f['activo'] == false) continue;
        final m = ((f['multiplo'] as num?) ?? 1).toInt();
        final um = (f['unidad_medida'] ?? '').toString().trim().toUpperCase().replaceAll(' ', '_');
        if (m > maxMult) maxMult = m;
        if (const ['CAJA', 'CAJA_MASTER', 'MASTER', 'CJ'].contains(um) && m > (cajaUm ?? 0)) cajaUm = m;
        if (um.contains('DISPLAY') && m > 1 && m > (disp ?? 0)) disp = m;
      }
      caja = cajaUm ?? maxMult;
      if (disp != null && disp < caja) display = disp;
    } catch (_) {}
    return {'caja': caja < 1 ? 1 : caja, 'display': display};
  }

  /// Conteo CIEGO: el operador ingresa lo que ve (LPN, SKU, lote, vencimiento, cajas / display / unidades).
  /// El sistema no muestra qué había en la ubicación; solo completa la descripción y el empaque del SKU.
  Future<void> _invgenDialogoCiego({String? codigo}) async {
    final t = _invgenTarea;
    if (t == null) return;
    final esPicking = t['tipo'] == 'PICKING';
    final txtLpn = TextEditingController();
    final txtSku = TextEditingController();
    final txtLote = TextEditingController();
    final txtVenc = TextEditingController();
    final txtCajas = TextEditingController();
    final txtDisp = TextEditingController();
    final txtUn = TextEditingController();
    String? skuOk;
    String? descr;
    int caja = 1, display = 0;
    bool buscando = false;
    String aviso = '';
    final c0 = (codigo ?? '').trim().toUpperCase();
    _txtInvgenCodigo.clear();
    if (c0.startsWith('LPN') || c0.startsWith('SSCC')) {
      txtLpn.text = c0;
    } else if (c0.isNotEmpty) {
      txtSku.text = c0;
      final r = await _resolverSkuDesdeCodigoOGtin(c0);
      if (r['encontrado'] == true) {
        final sku0 = r['sku'].toString();
        skuOk = sku0;
        txtSku.text = sku0;
        descr = r['descripcion']?.toString();
        final emp = await _invgenEmpaque(sku0);
        caja = emp['caja']!;
        display = emp['display']!;
      } else {
        aviso = '$c0 no está en la maestra. Revise el código.';
      }
    }
    if (!mounted) return;
    final linea = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        Future<void> resolver(String raw) async {
          final v = raw.trim().toUpperCase();
          if (v.isEmpty) return;
          setD(() { buscando = true; aviso = ''; });
          final r = await _resolverSkuDesdeCodigoOGtin(v);
          if (r['encontrado'] == true) {
            final sku = r['sku'].toString();
            final emp = await _invgenEmpaque(sku);
            setD(() {
              skuOk = sku;
              txtSku.text = sku;
              descr = r['descripcion']?.toString();
              caja = emp['caja']!;
              display = emp['display']!;
              buscando = false;
            });
          } else {
            setD(() {
              skuOk = null;
              descr = null;
              caja = 1;
              display = 0;
              buscando = false;
              aviso = '$v no está en la maestra. Revise el código.';
            });
          }
        }

        final nCajas = caja > 1 ? (int.tryParse(txtCajas.text.trim()) ?? 0) : 0;
        final nDisp = display > 0 ? (int.tryParse(txtDisp.text.trim()) ?? 0) : 0;
        final nUn = int.tryParse(txtUn.text.trim()) ?? 0;
        final total = nCajas * caja + nDisp * display + nUn;
        return AlertDialog(
          title: Text('Agregar en ${t['ubicacion']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: txtLpn,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UpperCaseTextFormatter()],
                decoration: InputDecoration(
                  labelText: esPicking ? 'LPN (si tiene)' : 'LPN del pallet (vacío = sin etiqueta)',
                  isDense: true,
                  prefixIcon: const Icon(Icons.qr_code_2_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.camera_alt_outlined),
                    onPressed: () async {
                      await _escanearParaCampo(txtLpn, 'Escanear LPN');
                      setD(() {});
                    },
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: txtSku,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UpperCaseTextFormatter()],
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'SKU o código de barras *',
                  helperText: 'Escriba y presione Enter, o use la cámara',
                  isDense: true,
                  prefixIcon: const Icon(Icons.qr_code_scanner_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.camera_alt_outlined),
                    onPressed: () async {
                      await _escanearParaCampo(txtSku, 'Escanear producto');
                      await resolver(txtSku.text);
                    },
                  ),
                ),
                onChanged: (v) {
                  if (skuOk != null && v.trim().toUpperCase() != skuOk) setD(() => skuOk = null);
                },
                onSubmitted: resolver,
              ),
              if (buscando) const Padding(padding: EdgeInsets.only(top: 6), child: LinearProgressIndicator()),
              if (skuOk != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFFECFDF5), borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF6EE7B7))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('$skuOk · ${descr ?? ''}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                    Text(caja > 1
                            ? 'Caja = $caja UN${display > 0 ? ' · Display = $display UN' : ''}'
                            : (display > 0 ? 'Display = $display UN' : 'Se cuenta por unidades'),
                        style: const TextStyle(fontSize: 11, color: Color(0xFF047857))),
                  ]),
                ),
              if (aviso.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(aviso, style: const TextStyle(fontSize: 11.5, color: Color(0xFFB91C1C), fontWeight: FontWeight.bold)),
                ),
              const SizedBox(height: 8),
              TextField(
                controller: txtLote,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UpperCaseTextFormatter()],
                decoration: const InputDecoration(labelText: 'Lote (vacío = S/L)', isDense: true),
              ),
              TextField(
                controller: txtVenc,
                keyboardType: TextInputType.number,
                inputFormatters: [FechaInputFormatter()],
                decoration: const InputDecoration(labelText: 'Vencimiento (DD/MM/AAAA)', hintText: 'DD/MM/AAAA', isDense: true),
              ),
              const SizedBox(height: 8),
              Row(children: [
                if (caja > 1) ...[
                  Expanded(
                    child: TextField(
                      controller: txtCajas,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: 'Cajas (de $caja)', isDense: true),
                      onChanged: (_) => setD(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                if (display > 0) ...[
                  Expanded(
                    child: TextField(
                      controller: txtDisp,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: 'Display (de $display)', isDense: true),
                      onChanged: (_) => setD(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: TextField(
                    controller: txtUn,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: caja > 1 || display > 0 ? 'Unidades sueltas' : 'Unidades', isDense: true),
                    onChanged: (_) => setD(() {}),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              Text('Total: $total UN', style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCELAR')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white),
              onPressed: buscando
                  ? null
                  : () async {
                      if (skuOk == null) {
                        if (txtSku.text.trim().isNotEmpty) await resolver(txtSku.text);
                        if (skuOk == null) _notificar('Indique un SKU que exista en la maestra.', color: Colors.orange);
                        return;   // si se completó el producto, revise el empaque y la cantidad antes de agregar
                      }
                      if (total <= 0) {
                        _notificar('Ingrese la cantidad.', color: Colors.orange);
                        return;
                      }
                      final lpn = txtLpn.text.trim().toUpperCase();
                      if (lpn.isNotEmpty && _invgenLineas.any((l) => (l['lpn'] ?? '') == lpn)) {
                        _notificar('$lpn ya está en este conteo.', color: Colors.orange);
                        return;
                      }
                      final partes = <String>[
                        if (nCajas > 0) '$nCajas cj',
                        if (nDisp > 0) '$nDisp display',
                        if (nUn > 0) '$nUn UN',
                      ];
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx, {
                        'lpn': lpn.isEmpty ? null : lpn,
                        'sku': skuOk,
                        'descripcion': descr,
                        'lote': txtLote.text.trim().isEmpty ? 'S/L' : txtLote.text.trim().toUpperCase(),
                        'vencimiento': txtVenc.text.trim(),
                        'cajas': nCajas,
                        'sueltas': nDisp * display + nUn,   // el servidor suma cajas × caja + sueltas
                        'unidades': total,
                        'detalle_cant': '${partes.join(' + ')} = $total UN',
                        'motivo': null,
                      });
                    },
              child: const Text('AGREGAR'),
            ),
          ],
        );
      }),
    );
    if (linea != null && mounted) {
      setState(() {
        _invgenOcupada = true;
        _invgenLineas.add(linea);
      });
    }
  }

  Future<void> _invgenProcesarCodigo(String raw) async {
    final t = _invgenTarea;
    if (t == null || raw.trim().isEmpty) return;
    final c = raw.trim().toUpperCase();
    if (t['tipo'] != 'PICKING' && (c.startsWith('LPN') || c.startsWith('SSCC'))) {
      await _invgenAgregarLpn(c);
    } else if (t['tipo'] != 'PICKING') {
      // En altura se espera un LPN: si escanean un producto, se cuenta como pallet sin LPN
      await _invgenAgregarProducto(c, sinLpn: true);
    } else {
      await _invgenAgregarProducto(c);
    }
  }

  Future<void> _invgenGuardar({required bool vacia}) async {
    final t = _invgenTarea;
    if (t == null || _guardandoInvgen) return;
    if (!_invgenUbicacionValidada) {
      _notificar('Primero escanee la ubicación ${t['ubicacion']}.', color: Colors.orange);
      return;
    }
    final lineas = _invgenLineas;
    if (!vacia && lineas.isEmpty) {
      _notificar('Agregue lo contado o marque la ubicación como VACÍA.', color: Colors.orange);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(vacia ? '${t['ubicacion']} VACÍA' : 'Guardar conteo ${t['conteo']}'),
        content: Text(vacia
            ? 'Confirma que la ubicación ${t['ubicacion']} está físicamente vacía.'
            : '${lineas.length} línea(s), ${lineas.fold<int>(0, (s, l) => s + ((l['unidades'] as num?) ?? 0).toInt())} UN en total. '
                'Una vez guardado no se puede modificar.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('REVISAR')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('CONFIRMAR'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _guardandoInvgen = true);
    try {
      final res = Map<String, dynamic>.from(await supabase.rpc('wms_invgen_registrar', params: {
        'p_tarea': t['id'],
        'p_lineas': vacia
            ? []
            : lineas.map((l) => {
                  'lpn': l['lpn'], 'sku': l['sku'], 'lote': l['lote'], 'vencimiento': l['vencimiento'],
                  'cajas': l['cajas'], 'sueltas': l['sueltas'], 'motivo': l['motivo'],
                }).toList(),
        'p_vacia': vacia,
        'p_usuario': _usuarioRf(),
      }) as Map);
      _invgenBorradores.remove((t['id'] as num).toInt());
      final recuento = res['estado'] == 'RECONTEO';
      _notificar(
          recuento
              ? '${res['conteo']} guardado. ${t['ubicacion']} será recontada por otro usuario.'
              : '${res['conteo']} guardado: ${t['ubicacion']} lista.',
          color: const Color(0xFF047857));
      setState(() => _invgenTarea = null);
      await _cargarInvgen();
    } catch (e, st) {
      registrarErrorApp('INVENTARIO_GENERAL', e, st);
      _notificar('No se guardó: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _guardandoInvgen = false);
    }
  }

  Widget _construirVistaInventarioGeneral() {
    if (_invgenTarea != null) return _construirConteoInvgen();
    final total = _invgenTareas.length;
    final hechas = _invgenTareas.where((t) => t['estado'] != 'PENDIENTE').length;
    final reconteos = _invgenTareas.where((t) => t['estado'] == 'PENDIENTE' && ((t['ronda'] as num?) ?? 1) > 1).length;
    final lista = _invgenTareas
        .where((t) => _invgenVerHechas ? t['estado'] != 'PENDIENTE' : t['estado'] == 'PENDIENTE')
        .where((t) => _invgenFiltroTipo == 'TODAS' || t['tipo'] == _invgenFiltroTipo)
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          borderColor: const Color(0xFFA5B4FC),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('INVENTARIO GENERAL', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF3730A3))),
                  Text(_invgenEvento == null ? 'Sin inventario en conteo' : '${_invgenEvento!['codigo']}${_invgenEvento!['nombre'] != null ? ' · ${_invgenEvento!['nombre']}' : ''}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                ]),
              ),
              IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.sync, size: 20), onPressed: _cargarInvgen),
            ]),
            if (_invgenEvento != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: total == 0 ? 0 : hechas / total, minHeight: 10,
                  backgroundColor: const Color(0xFFE0E7FF), color: const Color(0xFF4F46E5)),
              ),
              const SizedBox(height: 4),
              Text('Contadas $hechas de $total · faltan ${total - hechas}${reconteos > 0 ? ' · $reconteos reconteo(s)' : ''}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              TextField(
                controller: _txtInvgenUbic,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UbicacionRackInputFormatter()],
                decoration: InputDecoration(
                  labelText: 'Escanear ubicación para contarla',
                  prefixIcon: const Icon(Icons.qr_code_scanner_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.camera_alt_outlined),
                    onPressed: () async {
                      await _escanearParaCampo(_txtInvgenUbic, 'Escanear ubicación');
                      _invgenBuscarUbicacionEscaneada(_txtInvgenUbic.text);
                      _txtInvgenUbic.clear();
                    },
                  ),
                ),
                onSubmitted: (v) {
                  _invgenBuscarUbicacionEscaneada(v);
                  _txtInvgenUbic.clear();
                },
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 6, children: [
                for (final f in ['TODAS', 'ALTURA', 'PICKING', 'OTRAS'])
                  ChoiceChip(
                    label: Text(f == 'TODAS' ? 'Todas' : _invgenNombreTipo(f), style: const TextStyle(fontSize: 11)),
                    selected: _invgenFiltroTipo == f,
                    onSelected: (_) => setState(() => _invgenFiltroTipo = f),
                  ),
                FilterChip(
                  label: const Text('Ver contadas', style: TextStyle(fontSize: 11)),
                  selected: _invgenVerHechas,
                  onSelected: (v) => setState(() => _invgenVerHechas = v),
                ),
              ]),
            ],
          ]),
        ),
        const SizedBox(height: 10),
        if (_cargandoInvgen) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (!_cargandoInvgen && _invgenEvento == null)
          const _TarjetaMovil(
            child: Text('No hay un inventario general en conteo en esta bodega. Se inicia desde el PC (Inventario general › Fotografiar WMS).',
                style: TextStyle(color: Color(0xFF475569))),
          ),
        if (!_cargandoInvgen && _invgenEvento != null && lista.isEmpty)
          _TarjetaMovil(
            child: Text(_invgenVerHechas ? 'Aún no ha contado ubicaciones.' : '¡Terminó! No le quedan ubicaciones por contar.',
                style: const TextStyle(color: Color(0xFF475569))),
          ),
        if (!_cargandoInvgen && lista.isNotEmpty)
          ...lista.map((t) {
            final ronda = ((t['ronda'] as num?) ?? 1).toInt();
            final pend = t['estado'] == 'PENDIENTE';
            final enCurso = (_invgenBorradores[(t['id'] as num).toInt()] ?? const []).isNotEmpty;
            return Card(
              margin: const EdgeInsets.only(bottom: 6),
              color: !pend ? const Color(0xFFF0FDF4) : (ronda > 1 ? const Color(0xFFFFF7ED) : Colors.white),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: !pend ? const Color(0xFF86EFAC) : (ronda > 1 ? const Color(0xFFFB923C) : const Color(0xFFCBD5E1))),
              ),
              child: ListTile(
                dense: true,
                onTap: pend ? () => _abrirTareaInvgen(t) : null,
                leading: Icon(
                  !pend ? Icons.check_circle_rounded : (t['tipo'] == 'PICKING' ? Icons.shopping_basket_outlined : Icons.view_in_ar_outlined),
                  color: !pend ? const Color(0xFF16A34A) : const Color(0xFF4F46E5)),
                title: Text('${t['ubicacion']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                subtitle: Text(
                  '${t['conteo']} · ${_invgenNombreTipo((t['tipo'] ?? '').toString())}'
                  '${ronda > 1 ? ' · RECONTEO $ronda' : ''}'
                  '${!pend ? (t['resultado'] == 'VACIA' ? ' · VACÍA' : ' · contada') : ''}'
                  '${enCurso ? ' · en curso' : ''}',
                  style: TextStyle(fontSize: 11, color: ronda > 1 && pend ? const Color(0xFFC2410C) : const Color(0xFF475569),
                      fontWeight: ronda > 1 ? FontWeight.bold : FontWeight.normal),
                ),
                trailing: pend ? const Icon(Icons.chevron_right_rounded) : null,
              ),
            );
          }),
      ],
    );
  }

  Widget _construirConteoInvgen() {
    final t = _invgenTarea!;
    final esPicking = t['tipo'] == 'PICKING';
    final ronda = ((t['ronda'] as num?) ?? 1).toInt();
    final lineas = _invgenLineas;
    final totalUn = lineas.fold<int>(0, (s, l) => s + ((l['unidades'] as num?) ?? 0).toInt());
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          borderColor: const Color(0xFFA5B4FC),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              IconButton(
                tooltip: 'Volver a la lista (lo ingresado queda guardado aquí)',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => setState(() => _invgenTarea = null),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${t['ubicacion']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: Color(0xFF1E1B4B))),
                  Text('${t['conteo']} · ${_invgenNombreTipo((t['tipo'] ?? '').toString())}${ronda > 1 ? ' · RECONTEO $ronda' : ''}',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                          color: ronda > 1 ? const Color(0xFFC2410C) : const Color(0xFF64748B))),
                ]),
              ),
            ]),
            const SizedBox(height: 8),
            if (!_invgenUbicacionValidada) ...[
              const Text('1. Escanee la etiqueta de la ubicación para confirmar que está en el lugar correcto.',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFB45309))),
              TextField(
                controller: _txtInvgenUbic,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UbicacionRackInputFormatter()],
                decoration: InputDecoration(
                  labelText: 'Ubicación',
                  prefixIcon: const Icon(Icons.location_on_outlined),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.camera_alt_outlined),
                    onPressed: () async {
                      await _escanearParaCampo(_txtInvgenUbic, 'Escanear ubicación');
                      _invgenValidarUbicacion(_txtInvgenUbic.text);
                    },
                  ),
                ),
                onSubmitted: _invgenValidarUbicacion,
              ),
            ] else ...[
              const Row(children: [
                Icon(Icons.verified_rounded, color: Color(0xFF16A34A), size: 18),
                SizedBox(width: 6),
                Text('Ubicación confirmada', style: TextStyle(color: Color(0xFF16A34A), fontWeight: FontWeight.bold, fontSize: 12)),
              ]),
              const SizedBox(height: 8),
              if (_invgenOcupada == null && lineas.isEmpty) ...[
                const Text('2. ¿Cómo está la ubicación?', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF1E1B4B))),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF475569)),
                        onPressed: _guardandoInvgen ? null : () => _invgenGuardar(vacia: true),
                        icon: const Icon(Icons.check_box_outline_blank_rounded),
                        label: const Text('VACÍA', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4338CA), foregroundColor: Colors.white),
                        onPressed: () {
                          setState(() => _invgenOcupada = true);
                          _invgenDialogoCiego();
                        },
                        icon: const Icon(Icons.inventory_2_rounded),
                        label: const Text('OCUPADA', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ),
                ]),
              ] else ...[
                Text(esPicking
                    ? '2. Agregue cada producto: SKU, lote, vencimiento y cantidad.'
                    : '2. Agregue cada pallet: LPN, SKU, lote, vencimiento y cantidad.',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF334155))),
                TextField(
                  controller: _txtInvgenCodigo,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [UpperCaseTextFormatter()],
                  decoration: InputDecoration(
                    labelText: 'Escanear LPN o producto para agregar',
                    prefixIcon: const Icon(Icons.qr_code_scanner_rounded),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.camera_alt_outlined),
                      onPressed: () async {
                        await _escanearParaCampo(_txtInvgenCodigo, 'Escanear LPN o producto');
                        if (_txtInvgenCodigo.text.trim().isNotEmpty) await _invgenDialogoCiego(codigo: _txtInvgenCodigo.text);
                      },
                    ),
                  ),
                  onSubmitted: (v) => _invgenDialogoCiego(codigo: v),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4338CA), foregroundColor: Colors.white),
                    onPressed: () => _invgenDialogoCiego(),
                    icon: const Icon(Icons.add_rounded),
                    label: Text(esPicking ? 'AGREGAR PRODUCTO' : 'AGREGAR PALLET / PRODUCTO',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
                if (lineas.isEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() => _invgenOcupada = null),
                      child: const Text('← Volver a elegir VACÍA u OCUPADA', style: TextStyle(fontSize: 12)),
                    ),
                  ),
              ],
            ],
          ]),
        ),
        const SizedBox(height: 10),
        if (_invgenUbicacionValidada && (_invgenOcupada == true || lineas.isNotEmpty))
          _TarjetaMovil(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('CONTADO EN ${t['ubicacion']}: ${lineas.length} línea(s) · $totalUn UN',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12)),
              const SizedBox(height: 6),
              if (lineas.isEmpty)
                const Text('Nada ingresado todavía.', style: TextStyle(color: Colors.grey, fontSize: 12)),
              ...lineas.asMap().entries.map((en) {
                final l = en.value;
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
                  decoration: BoxDecoration(
                    color: l['motivo'] != null ? const Color(0xFFFEF2F2) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: l['motivo'] != null ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0)),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${l['lpn'] != null ? '${l['lpn']} · ' : ''}${l['sku']}',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5)),
                        Text('Lote ${l['lote']}${(l['vencimiento'] ?? '').toString().isNotEmpty ? ' · Vence ${l['vencimiento']}' : ''}',
                            style: const TextStyle(fontSize: 11)),
                        Text(l['detalle_cant']?.toString() ?? '${l['cajas']} cajas + ${l['sueltas']} sueltas = ${l['unidades']} UN',
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF1D4ED8))),
                        if (l['motivo'] != null)
                          Text('Hallazgo: ${l['motivo']}', style: const TextStyle(fontSize: 10.5, color: Color(0xFFB91C1C))),
                      ]),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFB91C1C), size: 20),
                      onPressed: () => setState(() => lineas.removeAt(en.key)),
                    ),
                  ]),
                );
              }),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
                  onPressed: _guardandoInvgen || lineas.isEmpty ? null : () => _invgenGuardar(vacia: false),
                  icon: _guardandoInvgen
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save_rounded),
                  label: const Text('GUARDAR CONTEO', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ]),
          ),
      ],
    );
  }
}
