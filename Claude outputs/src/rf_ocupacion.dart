// ignore_for_file: invalid_use_of_protected_member
// Módulo 15: ocupación de bodega.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfOcupacion on _TerminalRfScreenState {
  Future<void> _cargarOcupacion() async {
    if (_cargandoOcup) return;
    setState(() => _cargandoOcup = true);
    try {
      final med = await supabase.rpc('wms_ocupacion_abrir', params: {'p_bodega': bodegaActiva, 'p_usuario': _usuarioRf()});
      final m = Map<String, dynamic>.from(med as Map);
      final lista = await rpcLectura('wms_ocupacion_lista', {'p_medicion_id': m['id']});
      final res = await rpcLectura('wms_ocupacion_resumen', {'p_medicion_id': m['id']});
      if (!mounted) return;
      setState(() {
        _ocupMedicion = m;
        _ocupMarcas = List<String>.from((m['marcas'] as List? ?? const []).map((e) => e.toString()));
        _ocupRacks = List<Map<String, dynamic>>.from(((lista as Map)['racks'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)));
        _ocupZonas = List<Map<String, dynamic>>.from((lista['zonas'] as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)));
        _ocupResumen = res == null ? null : Map<String, dynamic>.from(res as Map);
      });
    } catch (e, st) {
      registrarErrorApp('OCUPACION', e, st);
      _notificar('No se pudo cargar la ocupación: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _cargandoOcup = false);
    }
  }

  Future<void> _refrescarResumenOcupacion() async {
    final id = _ocupMedicion?['id'];
    if (id == null) return;
    try {
      final res = await rpcLectura('wms_ocupacion_resumen', {'p_medicion_id': id});
      if (mounted && res != null) setState(() => _ocupResumen = Map<String, dynamic>.from(res as Map));
    } catch (_) {}
  }

  /// Ajusta un % guardado a la opción más cercana de la lista (el desplegable exige un valor de la lista).
  double _ocupPctOpcion(double v) =>
      _TerminalRfScreenState._ocupOpcionesPct.reduce((a, b) => (a - v).abs() <= (b - v).abs() ? a : b);

  bool get _ocupCerrada => (_ocupMedicion?['estado'] ?? '').toString() == 'CERRADA';

  Future<void> _guardarOcupacionRack(Map<String, dynamic> r, double pct, String? familia) async {
    final id = _ocupMedicion?['id'];
    final ubi = (r['ubicacion'] ?? '').toString();
    if (id == null || ubi.isEmpty) return;
    if (_ocupCerrada) {
      _notificar('La medición de esta semana ya está cerrada.', color: Colors.orange);
      return;
    }
    final antes = Map<String, dynamic>.from(r);
    setState(() {
      r['pct'] = pct;
      r['familia'] = pct > 0 ? familia : null;
      _ocupGuardando.add(ubi);
    });
    try {
      await supabase.rpc('wms_ocupacion_registrar_rack', params: {
        'p_medicion_id': id, 'p_ubicacion': ubi, 'p_pct': pct, 'p_familia': familia, 'p_usuario': _usuarioRf(),
      });
      _refrescarResumenOcupacion();
    } catch (e, st) {
      registrarErrorApp('OCUPACION', e, st);
      if (mounted) setState(() { r..clear()..addAll(antes); });
      _notificar('No se guardó $ubi: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _ocupGuardando.remove(ubi));
    }
  }

  bool get _ocupPuedeLimpiar {
    final rol = (usuarioActivo?['rol'] ?? '').toString().toUpperCase();
    return rol.contains('ADMIN') || rol.contains('SUPERVISOR');
  }

  /// Vuelve una ubicación de rack o una zona de piso a "sin revisar".
  Future<void> _quitarOcupacion(String tipo, Map<String, dynamic> item) async {
    final id = _ocupMedicion?['id'];
    final ubi = ((tipo == 'RACK' ? item['ubicacion'] : item['zona']) ?? '').toString();
    if (id == null || ubi.isEmpty) return;
    if (_ocupCerrada) {
      _notificar('La medición de esta semana ya está cerrada.', color: Colors.orange);
      return;
    }
    final antes = Map<String, dynamic>.from(item);
    setState(() {
      if (tipo == 'RACK') {
        item['pct'] = null;
        item['familia'] = null;
      } else {
        item['lineas'] = [];
        item['revisada'] = false;
      }
      _ocupGuardando.add(ubi);
    });
    try {
      await supabase.rpc('wms_ocupacion_quitar', params: {
        'p_medicion_id': id, 'p_tipo': tipo, 'p_ubicacion': ubi, 'p_usuario': _usuarioRf(),
      });
      _refrescarResumenOcupacion();
    } catch (e, st) {
      registrarErrorApp('OCUPACION', e, st);
      if (mounted) setState(() { item..clear()..addAll(antes); });
      _notificar('No se pudo desmarcar $ubi: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _ocupGuardando.remove(ubi));
    }
  }

  /// Borra todo lo anotado en la semana abierta (pruebas o volver a empezar). Solo admin o supervisor.
  Future<void> _limpiarMedicionOcupacion() async {
    final id = _ocupMedicion?['id'];
    if (id == null || _ocupCerrada) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Limpiar medición'),
        content: Text('Se borra TODO lo anotado en la semana ${_ocupMedicion?['semana']} (racks y piso) '
            'y todas las ubicaciones vuelven a "sin revisar". No se puede deshacer.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB91C1C), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('LIMPIAR TODO'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await supabase.rpc('wms_ocupacion_limpiar', params: {'p_medicion_id': id, 'p_usuario': _usuarioRf()});
      _notificar('Medición limpia: puede empezar de nuevo.', color: const Color(0xFF047857));
      await _cargarOcupacion();
    } catch (e, st) {
      registrarErrorApp('OCUPACION', e, st);
      _notificar('No se pudo limpiar: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    }
  }

  /// Doble toque: pide % de uso (chips) y familia/marca. Sugiere la marca que el WMS tiene en la ubicación.
  Future<void> _dialogoOcupacionRack(Map<String, dynamic> r) async {
    if (_ocupCerrada) {
      _notificar('La medición de esta semana ya está cerrada.', color: Colors.orange);
      return;
    }
    final ubi = (r['ubicacion'] ?? '').toString();
    double pct = ((r['pct'] as num?)?.toDouble() ?? 0) > 0 ? (r['pct'] as num).toDouble() : 1.0;
    String? fam = (r['familia'] ?? r['marca_wms'])?.toString();
    if (fam != null && !_ocupMarcas.contains(fam)) fam = null;
    final opciones = _TerminalRfScreenState._ocupOpcionesPct;
    final res = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('$ubi · OCUPADA', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('¿Qué % de la ubicación está ocupado?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: opciones.map((o) {
                final sel = (pct - o).abs() < 0.001;
                return ChoiceChip(
                  label: Text('${(o * 100).round()}%', style: TextStyle(fontWeight: FontWeight.bold, color: sel ? Colors.white : const Color(0xFF0F172A))),
                  selected: sel,
                  selectedColor: const Color(0xFF1D4ED8),
                  onSelected: (_) => setD(() => pct = o),
                );
              }).toList()),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                value: fam,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Familia / marca', prefixIcon: Icon(Icons.sell_outlined)),
                items: _ocupMarcas.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                onChanged: (v) => setD(() => fam = v),
              ),
              if (r['marca_wms'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Según el WMS aquí hay: ${r['marca_wms']}', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                ),
            ]),
          ),
          actions: [
            if (r['pct'] != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, {'quitar': true}),
                child: const Text('QUITAR MARCA', style: TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.bold)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCELAR')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, {'pct': 0.0, 'familia': null}),
              child: const Text('ESTÁ VACÍA', style: TextStyle(color: Color(0xFF047857), fontWeight: FontWeight.bold)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white),
              onPressed: fam == null ? null : () => Navigator.pop(ctx, {'pct': pct, 'familia': fam}),
              child: const Text('GUARDAR'),
            ),
          ],
        ),
      ),
    );
    if (res == null) return;
    if (res['quitar'] == true) {
      await _quitarOcupacion('RACK', r);
      return;
    }
    await _guardarOcupacionRack(r, (res['pct'] as num).toDouble(), res['familia'] as String?);
  }

  /// Zona de piso (PIA0, PIA1... CD2, MKT, PASILLO): pallets por marca, varias líneas.
  Future<void> _dialogoOcupacionZona(Map<String, dynamic> z) async {
    if (_ocupCerrada) {
      _notificar('La medición de esta semana ya está cerrada.', color: Colors.orange);
      return;
    }
    final zona = (z['zona'] ?? '').toString();
    final lineas = <Map<String, dynamic>>[
      ...((z['lineas'] as List? ?? const []).map((l) => {
            'familia': _ocupMarcas.contains((l as Map)['familia']) ? l['familia'] : null,
            'ctrl': TextEditingController(text: (l['pallets'] ?? '').toString()),
            'pct': _ocupPctOpcion((l['pct'] as num?)?.toDouble() ?? 1.0),
          })),
    ];
    if (lineas.isEmpty) lineas.add({'familia': null, 'ctrl': TextEditingController(), 'pct': 1.0});
    final ok = await showDialog<Object>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final total = lineas.fold<int>(0, (s, l) => s + (int.tryParse((l['ctrl'] as TextEditingController).text.trim()) ?? 0));
          final ocupados = lineas.fold<double>(0, (s, l) =>
              s + (int.tryParse((l['ctrl'] as TextEditingController).text.trim()) ?? 0) * ((l['pct'] as num?)?.toDouble() ?? 1.0));
          final cap = (z['capacidad'] as num?)?.toInt() ?? 0;
          return AlertDialog(
            title: Text('$zona · pallets en piso', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            content: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(cap > 0 ? 'Total: $total pallets · ocupan ${ocupados.round()} de $cap' : 'Total: $total pallets · ocupan ${ocupados.round()}',
                      style: TextStyle(fontWeight: FontWeight.bold, color: cap > 0 && ocupados > cap ? const Color(0xFFB91C1C) : const Color(0xFF0F172A))),
                  const SizedBox(height: 8),
                  ...lineas.asMap().entries.map((en) {
                    final l = en.value;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.fromLTRB(8, 4, 0, 8),
                      decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFE2E8F0))),
                      child: Column(children: [
                        Row(children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: l['familia'] as String?,
                              isExpanded: true,
                              decoration: const InputDecoration(labelText: 'Familia / marca', isDense: true),
                              items: _ocupMarcas.map((m) => DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 13)))).toList(),
                              onChanged: (v) => setD(() => l['familia'] = v),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFFB91C1C)),
                            onPressed: () => setD(() => lineas.removeAt(en.key)),
                          ),
                        ]),
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Row(children: [
                            Expanded(
                              child: TextField(
                                controller: l['ctrl'] as TextEditingController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(labelText: 'Pallets', isDense: true),
                                onChanged: (_) => setD(() {}),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: DropdownButtonFormField<double>(
                                value: (l['pct'] as num?)?.toDouble() ?? 1.0,
                                isExpanded: true,
                                decoration: const InputDecoration(labelText: '% de uso', isDense: true),
                                items: _TerminalRfScreenState._ocupOpcionesPct
                                    .map((o) => DropdownMenuItem(value: o, child: Text('${(o * 100).round()}%')))
                                    .toList(),
                                onChanged: (v) => setD(() => l['pct'] = v ?? 1.0),
                              ),
                            ),
                          ]),
                        ),
                      ]),
                    );
                  }),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setD(() => lineas.add({'familia': null, 'ctrl': TextEditingController(), 'pct': 1.0})),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Agregar marca'),
                    ),
                  ),
                ]),
              ),
            ),
            actions: [
              if (z['revisada'] == true)
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'QUITAR'),
                  child: const Text('QUITAR REVISIÓN', style: TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.bold)),
                ),
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white),
                onPressed: () {
                  final incompleta = lineas.any((l) =>
                      (int.tryParse((l['ctrl'] as TextEditingController).text.trim()) ?? 0) > 0 && l['familia'] == null);
                  if (incompleta) {
                    _notificar('Indique la marca de cada línea con pallets.', color: Colors.orange);
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(total == 0 ? 'ZONA VACÍA' : 'GUARDAR'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == 'QUITAR') {
      await _quitarOcupacion('PISO', z);
      return;
    }
    if (ok != true) return;
    final payload = lineas
        .map((l) => {
              'familia': l['familia'],
              'pallets': int.tryParse((l['ctrl'] as TextEditingController).text.trim()) ?? 0,
              'pct': (l['pct'] as num?)?.toDouble() ?? 1.0,
            })
        .where((l) => (l['pallets'] as int) > 0)
        .toList();
    try {
      await supabase.rpc('wms_ocupacion_registrar_piso', params: {
        'p_medicion_id': _ocupMedicion?['id'], 'p_zona': zona, 'p_lineas': payload, 'p_usuario': _usuarioRf(),
      });
      if (mounted) {
        setState(() {
          z['lineas'] = payload;
          z['revisada'] = true;
        });
      }
      _refrescarResumenOcupacion();
    } catch (e, st) {
      registrarErrorApp('OCUPACION', e, st);
      _notificar('No se guardó $zona: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    }
  }

  Future<void> _cerrarMedicionOcupacion() async {
    final id = _ocupMedicion?['id'];
    if (id == null) return;
    final pendRacks = _ocupRacks.where((r) => r['pct'] == null).length;
    final pendZonas = _ocupZonas.where((z) => z['revisada'] != true).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cerrar medición de la semana'),
        content: Text(pendRacks + pendZonas == 0
            ? 'Todas las ubicaciones y zonas están revisadas. Al cerrar queda guardada para el informe del PC.'
            : 'Quedan $pendRacks ubicaciones de rack y $pendZonas zonas de piso sin revisar. '
                'Las que no se revisen cuentan como libres. ¿Cerrar igual?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('SEGUIR MIDIENDO')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('CERRAR MEDICIÓN'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final res = await supabase.rpc('wms_ocupacion_cerrar', params: {'p_medicion_id': id, 'p_usuario': _usuarioRf()});
      if (!mounted) return;
      setState(() {
        _ocupResumen = Map<String, dynamic>.from(res as Map);
        _ocupMedicion?['estado'] = 'CERRADA';
      });
      _notificar('Medición cerrada. Uso del CD: ${_pctTexto(_ocupResumen?['pct_uso_cd'])}', color: const Color(0xFF047857));
    } catch (e, st) {
      registrarErrorApp('OCUPACION', e, st);
      _notificar('No se pudo cerrar: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    }
  }

  String _pctTexto(dynamic v) => v == null ? '—' : '${((v as num) * 100).toStringAsFixed(1)}%';

  Widget _kpiOcup(String etiqueta, String valor, Color color) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color.withOpacity(0.35))),
          child: Column(children: [
            Text(valor, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: color)),
            Text(etiqueta, textAlign: TextAlign.center, style: const TextStyle(fontSize: 9.5, color: Color(0xFF475569), fontWeight: FontWeight.w600)),
          ]),
        ),
      );

  Widget _construirVistaOcupacion() {
    final pasillos = <String>{'TODOS', 'PISO', ..._ocupRacks.map((r) => (r['pasillo'] ?? '').toString())}.toList();
    pasillos.sort((a, b) => a == 'TODOS' ? -1 : (b == 'TODOS' ? 1 : (a == 'PISO' ? -1 : (b == 'PISO' ? 1 : a.compareTo(b)))));
    if (!pasillos.contains(_ocupPasillo)) _ocupPasillo = 'TODOS';
    final verRacks = _ocupPasillo != 'PISO';
    final verPiso = _ocupPasillo == 'TODOS' || _ocupPasillo == 'PISO';
    final racks = _ocupRacks
        .where((r) => _ocupPasillo == 'TODOS' || r['pasillo'] == _ocupPasillo)
        .where((r) => !_ocupSoloPendientes || r['pct'] == null)
        .toList();
    final revisadas = _ocupRacks.where((r) => r['pct'] != null).length;
    final res = _ocupResumen ?? const {};
    final semana = _ocupMedicion == null ? '' : 'Semana ${_ocupMedicion!['semana']} · ${_ocupMedicion!['mes']} ${_ocupMedicion!['anio']}';

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          borderColor: const Color(0xFF93C5FD),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('OCUPACIÓN DE BODEGA', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF1E3A8A))),
                  Text(semana + (_ocupCerrada ? ' · CERRADA' : ''),
                      style: TextStyle(fontSize: 11, color: _ocupCerrada ? const Color(0xFF047857) : const Color(0xFF64748B), fontWeight: FontWeight.w600)),
                ]),
              ),
              if (_ocupPuedeLimpiar && _ocupMedicion != null && !_ocupCerrada)
                IconButton(
                  tooltip: 'Limpiar medición (borra todo lo anotado)',
                  icon: const Icon(Icons.cleaning_services_outlined, size: 20, color: Color(0xFFB91C1C)),
                  onPressed: _limpiarMedicionOcupacion,
                ),
              IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.sync, size: 20), onPressed: _cargarOcupacion),
            ]),
            const SizedBox(height: 4),
            const Text(
              '• 1 TOQUE: ubicación VACÍA (0%). Otro toque la desmarca.\n'
              '• DOBLE TOQUE: OCUPADA → elija el % de uso y la familia/marca (ahí mismo: QUITAR MARCA).\n'
              '• PISO (PIA0, PIA1... CD2, MKT, Pasillo): toque la zona y anote pallets por marca.',
              style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
            ),
            const SizedBox(height: 10),
            Row(children: [
              _kpiOcup('Racks revisados', '$revisadas/${_ocupRacks.length}', const Color(0xFF1D4ED8)),
              const SizedBox(width: 6),
              _kpiOcup('% Uso racks', _pctTexto(res['pct_uso_racks']), const Color(0xFF7C3AED)),
              const SizedBox(width: 6),
              _kpiOcup('Pallets piso', '${res['pallets_piso'] ?? 0}', const Color(0xFFB45309)),
              const SizedBox(width: 6),
              _kpiOcup('% Uso CD', _pctTexto(res['pct_uso_cd']), const Color(0xFF047857)),
            ]),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _ocupPasillo,
              decoration: const InputDecoration(labelText: 'Pasillo / zona', prefixIcon: Icon(Icons.shelves)),
              items: pasillos
                  .map((p) => DropdownMenuItem(
                        value: p,
                        child: Text(p == 'TODOS' ? 'TODO EL CD' : (p == 'PISO' ? 'SOLO PISO (PIA, CD2, MKT, PASILLO)' : 'PASILLO $p')),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _ocupPasillo = v ?? 'TODOS'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Ver solo las que faltan', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              value: _ocupSoloPendientes,
              onChanged: (v) => setState(() => _ocupSoloPendientes = v),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        if (_cargandoOcup) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (!_cargandoOcup && verPiso && _ocupZonas.isNotEmpty) ...[
          _TarjetaMovil(
            borderColor: const Color(0xFFFCD34D),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('PISO DE REBALSE', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Color(0xFF92400E))),
              const SizedBox(height: 8),
              ..._ocupZonas.map((z) {
                final lineas = (z['lineas'] as List? ?? const []);
                final tot = lineas.fold<double>(0, (s, l) =>
                    s + ((l as Map)['pallets'] as num? ?? 0).toDouble() * ((l['pct'] as num?)?.toDouble() ?? 1.0)).round();
                final cap = (z['capacidad'] as num?)?.toInt() ?? 0;
                final revisada = z['revisada'] == true;
                return Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  color: revisada ? const Color(0xFFFFFBEB) : Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: revisada ? const Color(0xFFF59E0B) : const Color(0xFFCBD5E1))),
                  child: ListTile(
                    dense: true,
                    onTap: () => _dialogoOcupacionZona(z),
                    leading: Icon(revisada ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                        color: revisada ? const Color(0xFFD97706) : const Color(0xFF94A3B8)),
                    title: Text('${z['zona']}${cap > 0 ? '  ·  $tot / $cap' : '  ·  $tot'} pallets',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                    subtitle: Text(
                        lineas.isEmpty
                            ? (revisada ? 'Vacía' : 'Sin revisar')
                            : lineas.map((l) {
                                final pc = (((l as Map)['pct'] as num?)?.toDouble() ?? 1.0);
                                return '${l['familia']} ${l['pallets']}${pc < 1 ? ' al ${(pc * 100).round()}%' : ''}';
                              }).join(' · '),
                        style: const TextStyle(fontSize: 11)),
                    trailing: const Icon(Icons.edit_note_rounded),
                  ),
                );
              }),
            ]),
          ),
          const SizedBox(height: 10),
        ],
        if (!_cargandoOcup && verRacks)
          _TarjetaMovil(
            child: racks.isEmpty
                ? const Padding(padding: EdgeInsets.all(16), child: Text('No hay ubicaciones para mostrar.', style: TextStyle(color: Colors.grey)))
                : GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3, crossAxisSpacing: 8, mainAxisSpacing: 8, childAspectRatio: 1.7),
                    itemCount: racks.length,
                    itemBuilder: (context, i) {
                      final r = racks[i];
                      final ubi = (r['ubicacion'] ?? '').toString();
                      final pct = (r['pct'] as num?)?.toDouble();
                      final guardando = _ocupGuardando.contains(ubi);
                      Color bg = Colors.white, borde = const Color(0xFFCBD5E1), txt = const Color(0xFF0F172A);
                      if (pct != null && pct == 0) {
                        bg = const Color(0xFFD1FAE5); borde = const Color(0xFF10B981); txt = const Color(0xFF065F46);
                      } else if (pct != null && pct < 0.5) {
                        bg = const Color(0xFFFEF3C7); borde = const Color(0xFFF59E0B); txt = const Color(0xFF92400E);
                      } else if (pct != null && pct < 1) {
                        bg = const Color(0xFFFFEDD5); borde = const Color(0xFFEA580C); txt = const Color(0xFF9A3412);
                      } else if (pct != null) {
                        bg = const Color(0xFFDBEAFE); borde = const Color(0xFF1D4ED8); txt = const Color(0xFF1E3A8A);
                      }
                      return InkWell(
                        onTap: guardando ? null : () {
                          if (_ocupCerrada) {
                            _notificar('La medición de esta semana ya está cerrada.', color: Colors.orange);
                          } else if (pct == null) {
                            _guardarOcupacionRack(r, 0, null);      // sin revisar -> VACÍA
                          } else if (pct == 0) {
                            _quitarOcupacion('RACK', r);           // VACÍA -> sin revisar (desmarcar)
                          } else {
                            _dialogoOcupacionRack(r);              // ocupada: corregir o QUITAR MARCA
                          }
                        },
                        onDoubleTap: guardando ? null : () => _dialogoOcupacionRack(r),
                        borderRadius: BorderRadius.circular(6),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: borde, width: pct == null ? 1 : 2)),
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Text(ubi, style: TextStyle(fontWeight: FontWeight.bold, color: txt, fontSize: 12)),
                            Text(
                              guardando ? 'guardando…' : (pct == null ? (r['con_stock'] == true ? 'con stock' : '—') : (pct == 0 ? 'VACÍA' : '${(pct * 100).round()}% ${r['familia'] ?? ''}')),
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 9.5, color: txt, fontWeight: FontWeight.w600),
                            ),
                          ]),
                        ),
                      );
                    },
                  ),
          ),
        const SizedBox(height: 14),
        if (!_cargandoOcup && _ocupMedicion != null && !_ocupCerrada)
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white),
              onPressed: _cerrarMedicionOcupacion,
              icon: const Icon(Icons.assignment_turned_in_rounded),
              label: const Text('CERRAR MEDICIÓN DE LA SEMANA', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
      ],
    );
  }
}
