// ignore_for_file: invalid_use_of_protected_member
// Módulo 13: carga de camión.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfCargaCamion on _TerminalRfScreenState {
  String _errorCarga(Object e) {
    final m = _mensajeError(e);
    if (m.contains('PGRST202') || (m.contains('wms_carga') && (m.contains('Could not find') || m.contains('does not exist')))) {
      return 'Falta ejecutar 40_cargas_camion.sql en Supabase.';
    }
    return m;
  }

  Future<void> _cargarCargasCamion() async {
    if (!mounted) return;
    setState(() => _cargandoCargas = true);
    try {
      final res = await rpcLectura('wms_cargas_lista', {'p_bodega': bodegaActiva, 'p_solo_abiertas': false, 'p_dias': 3});
      final lista = List<Map<String, dynamic>>.from(((res as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)));
      if (mounted) setState(() => _cargasCamion = lista);
    } catch (e) {
      _notificar('No se pudieron leer las cargas: ${_errorCarga(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _cargandoCargas = false);
    }
  }

  Future<void> _abrirCargaCamion(int id) async {
    setState(() => _cargandoCargas = true);
    try {
      final res = await rpcLectura('wms_carga_detalle', {'p_carga_id': id});
      if (mounted) setState(() => _cargaActiva = Map<String, dynamic>.from(res as Map));
      _enfocarScanCarga();
    } catch (e) {
      _notificar('No se pudo abrir la carga: ${_errorCarga(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _cargandoCargas = false);
    }
  }

  void _volverListaCargas() {
    setState(() {
      _cargaActiva = null;
      _txtOrdenCarga.clear();
      _txtScanCarga.clear();
    });
    _cargarCargasCamion();
  }

  void _enfocarScanCarga() {
    Future.delayed(const Duration(milliseconds: 150), () {
      if (mounted && _cargaActiva != null && (_cargaActiva!['estado'] ?? '') == 'ABIERTA') {
        _focoScanCarga.requestFocus();
      }
    });
  }

  /// Ejecuta una acción de la carga (escritura: sin reintento automático) y refresca la pantalla
  Future<Map<String, dynamic>?> _accionCarga(String funcion, Map<String, dynamic> params) async {
    if (_ocupadoCarga) return null;
    setState(() => _ocupadoCarga = true);
    try {
      final res = await supabase.rpc(funcion, params: {...params, 'p_usuario': _usuarioRf()});
      return Map<String, dynamic>.from(res as Map);
    } catch (e) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('No se pudo', style: TextStyle(fontWeight: FontWeight.bold)),
            content: Text(_errorCarga(e)),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ENTENDIDO'))],
          ),
        );
      }
      return null;
    } finally {
      if (mounted) setState(() => _ocupadoCarga = false);
    }
  }

  Future<void> _nuevaCargaCamion() async {
    final txtPatente = TextEditingController();
    final txtContenedor = TextEditingController();
    final txtChofer = TextEditingController();
    String destino = _esBodegaConcepcion ? 'Clientes (ruta)' : 'Bodega Concepción';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: const Text('Nueva carga de camión', style: TextStyle(fontWeight: FontWeight.w900)),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: txtPatente, autofocus: true, textCapitalization: TextCapitalization.characters,
              inputFormatters: [UpperCaseTextFormatter()],
              decoration: const InputDecoration(labelText: 'Patente del camión *', hintText: 'Ej: KSWY43', prefixIcon: Icon(Icons.local_shipping_outlined))),
          TextField(controller: txtContenedor, textCapitalization: TextCapitalization.characters,
              inputFormatters: [UpperCaseTextFormatter()],
              decoration: const InputDecoration(labelText: 'N° de contenedor (opcional)', prefixIcon: Icon(Icons.inventory_2_outlined))),
          TextField(controller: txtChofer, textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Chofer (opcional)', prefixIcon: Icon(Icons.person_outline))),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            value: destino,
            decoration: const InputDecoration(labelText: 'Destino'),
            items: const ['Bodega Concepción', 'Clientes (ruta)', 'Otro']
                .map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
            onChanged: (v) => setD(() => destino = v ?? destino),
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CREAR CARGA')),
        ],
      )),
    );
    if (ok != true) return;
    final r = await _accionCarga('wms_carga_crear', {
      'p_bodega': bodegaActiva,
      'p_patente': txtPatente.text.trim(),
      'p_contenedor': txtContenedor.text.trim(),
      'p_chofer': txtChofer.text.trim(),
      'p_destino': destino,
    });
    if (r != null && mounted) {
      setState(() => _cargaActiva = r);
      _notificar('Carga ${r['numero']} creada. Agregue las OT u OV que van en el camión.', color: const Color(0xFF047857));
    }
  }

  Future<void> _agregarOrdenCarga() async {
    final num = _txtOrdenCarga.text.trim();
    if (num.isEmpty) {
      _notificar('Escriba o escanee el número de la OT, OV o despacho EXP.', color: Colors.orange);
      return;
    }
    final r = await _accionCarga('wms_carga_agregar_orden', {'p_carga_id': _cargaActiva!['id'], 'p_numero': num});
    if (r != null && mounted) {
      setState(() {
        _cargaActiva = r;
        _txtOrdenCarga.clear();
      });
      _notificar('$num agregada a la carga.', color: const Color(0xFF047857));
      _enfocarScanCarga();
    }
  }

  Future<void> _escanearCarga([String? leido]) async {
    final codigo = (leido ?? _txtScanCarga.text).trim();
    if (codigo.isEmpty) return;
    final r = await _accionCarga('wms_carga_escanear', {'p_carga_id': _cargaActiva!['id'], 'p_codigo': codigo});
    _txtScanCarga.clear();
    if (r != null && mounted) {
      setState(() => _cargaActiva = Map<String, dynamic>.from(r['carga'] as Map));
      final tipo = (r['tipo'] ?? '') == 'PALLET' ? 'Pallet' : 'Bulto';
      final c = _cargaActiva!;
      _notificar(
          r['ya_cargado'] == true
              ? '$tipo ${r['n']}/${r['total']} de ${r['numero_ov']} ya estaba cargado.'
              : '$tipo ${r['n']}/${r['total']} de ${r['numero_ov']} CARGADO · van ${c['cargados']} de ${c['total']}',
          color: r['ya_cargado'] == true ? Colors.orange : const Color(0xFF047857));
    }
    _enfocarScanCarga();
  }

  Future<String?> _pedirMotivoCarga(String titulo, String ayuda) async {
    final txt = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.bold)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ayuda, style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 8),
          TextField(controller: txt, autofocus: true, maxLength: 200,
              decoration: const InputDecoration(labelText: 'Motivo', hintText: 'Ej: no cupo, va mañana')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCELAR')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ACEPTAR')),
        ],
      ),
    );
    if (ok != true) return null;
    final m = txt.text.trim();
    if (m.length < 3) {
      _notificar('Escriba el motivo.', color: Colors.orange);
      return null;
    }
    return m;
  }

  Future<void> _accionItemCarga(Map item) async {
    final estado = (item['estado'] ?? '').toString();
    final etiqueta = '${(item['tipo'] ?? '') == 'PALLET' ? 'Pallet' : 'Bulto'} ${item['n']}/${item['total']} · ${item['codigo']}';
    final accion = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(etiqueta, style: const TextStyle(fontWeight: FontWeight.w900))),
        if (estado != 'CARGADO')
          ListTile(
            leading: const Icon(Icons.check_circle_outline, color: Color(0xFF047857)),
            title: Text(estado == 'QUITADO' ? 'Volver a subirlo a este camión' : 'Marcar como cargado (sin etiqueta)'),
            onTap: () => Navigator.pop(ctx, 'CARGAR'),
          ),
        if (estado == 'CARGADO')
          ListTile(
            leading: const Icon(Icons.undo_rounded, color: Color(0xFFB45309)),
            title: const Text('Se bajó del camión (desmarcar)'),
            onTap: () => Navigator.pop(ctx, 'DESMARCAR'),
          ),
        if (estado != 'QUITADO')
          ListTile(
            leading: const Icon(Icons.schedule_rounded, color: Color(0xFF64748B)),
            title: const Text('Dejar para otro camión'),
            subtitle: const Text('No va en esta carga; queda en bodega para la próxima'),
            onTap: () => Navigator.pop(ctx, 'QUITAR'),
          ),
      ])),
    );
    if (accion == null) return;
    Map<String, dynamic>? r;
    if (accion == 'CARGAR') {
      await _escanearCarga(item['codigo'].toString());
      return;
    } else if (accion == 'DESMARCAR') {
      r = await _accionCarga('wms_carga_cambiar_item',
          {'p_carga_id': _cargaActiva!['id'], 'p_codigo': item['codigo'], 'p_accion': 'DESMARCAR', 'p_motivo': null});
    } else {
      final motivo = await _pedirMotivoCarga('Dejar para otro camión', etiqueta);
      if (motivo == null) return;
      r = await _accionCarga('wms_carga_cambiar_item',
          {'p_carga_id': _cargaActiva!['id'], 'p_codigo': item['codigo'], 'p_accion': 'QUITAR', 'p_motivo': motivo});
    }
    if (r != null && mounted) setState(() => _cargaActiva = r);
  }

  Future<void> _quitarOrdenCarga(Map orden) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Sacar ${orden['numero_ov']} de la carga?', style: const TextStyle(fontWeight: FontWeight.bold)),
        content: const Text('Sus pallets o bultos dejan de estar en esta carga.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('NO')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('SACAR')),
        ],
      ),
    );
    if (ok != true) return;
    final r = await _accionCarga('wms_carga_quitar_orden', {
      'p_carga_id': _cargaActiva!['id'],
      'p_orden_id': orden['orden_id'],
      if (orden['despacho_id'] != null) 'p_despacho_id': orden['despacho_id'],   // despacho de exportación (EXP-...)
    });
    if (r != null && mounted) setState(() => _cargaActiva = r);
  }

  Future<void> _cerrarCargaCamion() async {
    final c = _cargaActiva!;
    final pend = _aEntero(c['pendientes']);
    final cargados = _aEntero(c['cargados']);
    if (cargados == 0) {
      _notificar('No hay nada cargado todavía.', color: Colors.orange);
      return;
    }
    String? motivo;
    if (pend > 0) {
      motivo = await _pedirMotivoCarga('Faltan $pend por subir',
          'Si cierra ahora, esos pallets/bultos quedan fuera de esta carga y siguen en bodega para otro camión.');
      if (motivo == null) return;
    } else {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('¿Cerrar la carga ${c['numero']}?', style: const TextStyle(fontWeight: FontWeight.bold)),
          content: Text('Patente ${c['patente']} · $cargados cargados.\n\nLas OT saldrán EN TRÁNSITO a Concepción.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('NO')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CERRAR CARGA')),
          ],
        ),
      );
      if (ok != true) return;
    }
    final r = await _accionCarga('wms_carga_cerrar', {'p_carga_id': c['id'], 'p_motivo_pendientes': motivo});
    if (r == null || !mounted) return;
    final ots = ((r['ot_en_transito'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Carga ${r['numero']} cerrada', style: const TextStyle(fontWeight: FontWeight.w900)),
        content: Text('Patente ${r['patente']} · ${r['cargados']} pallet(s)/bulto(s) arriba del camión.'
            '${ots.isEmpty ? '' : '\n\nSalen a Concepción: ${ots.map((o) => '${o['numero_ov']} (${o['pallets']} pallets)').join(', ')}.'}'
            '${_aEntero(r['quitados']) > 0 ? '\n\nQuedaron ${r['quitados']} en bodega para otra carga.' : ''}'),
        actions: [ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('LISTO'))],
      ),
    );
    _volverListaCargas();
  }

  Widget _construirVistaCargaCamion() {
    if (_cargaActiva != null) return _vistaCargaActiva();
    final abiertas = _cargasCamion.where((c) => c['estado'] == 'ABIERTA').toList();
    final cerradas = _cargasCamion.where((c) => c['estado'] != 'ABIERTA').toList();
    return RefreshIndicator(
      onRefresh: _cargarCargasCamion,
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 86), children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            const Icon(Icons.local_shipping_outlined, color: Color(0xFF67E8F9), size: 28),
            const SizedBox(width: 10),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('CARGA DE CAMIÓN', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14)),
              Text('Patente, OT/OV y cada pallet o bulto al subirlo', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11)),
            ])),
            IconButton(
              onPressed: _cargandoCargas ? null : _cargarCargasCamion,
              icon: _cargandoCargas
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.sync, color: Colors.white),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, height: 50, child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0E7490), foregroundColor: Colors.white),
          onPressed: _ocupadoCarga ? null : _nuevaCargaCamion,
          icon: const Icon(Icons.add_rounded),
          label: const Text('NUEVA CARGA', style: TextStyle(fontWeight: FontWeight.w900)),
        )),
        const SizedBox(height: 14),
        Text('CARGAS ABIERTAS (${abiertas.length})', style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF0E7490))),
        if (!_cargandoCargas && abiertas.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 6),
              child: _TarjetaMovil(child: Text('No hay cargas abiertas. Cree una con NUEVA CARGA.', style: TextStyle(color: Color(0xFF64748B))))),
        ...abiertas.map((c) {
          final total = _aEntero(c['total']);
          final hechos = _aEntero(c['cargados']);
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _abrirCargaCamion(_aEntero(c['id'])),
              child: _TarjetaMovil(borderColor: const Color(0xFF06B6D4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('${c['numero']} · ${c['patente']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
                  Text('$hechos / $total', style: const TextStyle(fontWeight: FontWeight.w900)),
                ]),
                const SizedBox(height: 2),
                Text('${(c['ordenes'] ?? '').toString().isEmpty ? 'Sin órdenes todavía' : c['ordenes']}'
                    '${(c['destino'] ?? '').toString().isNotEmpty ? ' · ${c['destino']}' : ''}',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: total == 0 ? 0 : hechos / total, minHeight: 6,
                    backgroundColor: const Color(0xFFE2E8F0), color: const Color(0xFF0E7490)),
              ])),
            ),
          );
        }),
        if (cerradas.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('CERRADAS (ÚLTIMOS 3 DÍAS)', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF64748B))),
          ...cerradas.map((c) => Card(
            margin: const EdgeInsets.only(top: 6),
            child: ListTile(
              dense: true,
              leading: Icon(c['estado'] == 'ANULADA' ? Icons.block : Icons.check_circle,
                  color: c['estado'] == 'ANULADA' ? const Color(0xFF94A3B8) : const Color(0xFF047857)),
              title: Text('${c['numero']} · ${c['patente']}', style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('${c['ordenes'] ?? ''}\n${c['cargados']} cargados · ${c['estado']} ${_fechaCortaTraslado(c['cerrado_en'])}'),
              onTap: () => _abrirCargaCamion(_aEntero(c['id'])),
            ),
          )),
        ],
      ]),
    );
  }

  Widget _vistaCargaActiva() {
    final c = _cargaActiva!;
    final abierta = (c['estado'] ?? '') == 'ABIERTA';
    final total = _aEntero(c['total']);
    final hechos = _aEntero(c['cargados']);
    final ordenes = ((c['ordenes'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    return Column(children: [
      Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 12), children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            IconButton(onPressed: _volverListaCargas, icon: const Icon(Icons.arrow_back_rounded, color: Colors.white)),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${c['numero']} · ${c['patente']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
              Text([
                if ((c['contenedor'] ?? '').toString().isNotEmpty) 'Cont. ${c['contenedor']}',
                if ((c['chofer'] ?? '').toString().isNotEmpty) c['chofer'].toString(),
                if ((c['destino'] ?? '').toString().isNotEmpty) c['destino'].toString(),
                if (!abierta) c['estado'].toString(),
              ].join(' · '), style: const TextStyle(color: Color(0xFF67E8F9), fontSize: 10.5, fontWeight: FontWeight.bold)),
            ])),
          ]),
        ),
        const SizedBox(height: 10),
        _TarjetaMovil(borderColor: const Color(0xFF06B6D4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('$hechos / $total', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Color(0xFF0E7490))),
            const SizedBox(width: 10),
            Expanded(child: Text(
                total == 0 ? 'Agregue las OT u OV de esta carga' : (hechos == total ? '¡Todo arriba del camión!' : 'cargados · faltan ${total - hechos}'),
                style: const TextStyle(fontWeight: FontWeight.bold))),
          ]),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: total == 0 ? 0 : hechos / total, minHeight: 8,
              backgroundColor: const Color(0xFFE2E8F0), color: const Color(0xFF0E7490)),
          if (abierta) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _txtScanCarga, focusNode: _focoScanCarga, autofocus: true,
              textCapitalization: TextCapitalization.characters, inputFormatters: [UpperCaseTextFormatter()],
              onSubmitted: (_) => _escanearCarga(),
              decoration: InputDecoration(
                labelText: 'Escanear etiqueta del pallet o bulto', prefixIcon: const Icon(Icons.qr_code_2),
                suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: () async {
                  await _escanearParaCampo(_txtScanCarga, 'Escanear pallet o bulto');
                  if (_txtScanCarga.text.isNotEmpty) _escanearCarga();
                }),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, height: 46, child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0E7490), foregroundColor: Colors.white),
              onPressed: _ocupadoCarga ? null : () => _escanearCarga(),
              icon: const Icon(Icons.upload_rounded), label: const Text('SUBIR AL CAMIÓN'))),
          ],
        ])),
        if (abierta) ...[
          const SizedBox(height: 10),
          _TarjetaMovil(child: Row(children: [
            Expanded(child: TextField(
              controller: _txtOrdenCarga, textCapitalization: TextCapitalization.characters,
              inputFormatters: [UpperCaseTextFormatter()], onSubmitted: (_) => _agregarOrdenCarga(),
              decoration: const InputDecoration(labelText: 'Agregar OT, OV o despacho EXP', hintText: 'OT-CCP-0102, 133409 o EXP-261125-134757'),
            )),
            const SizedBox(width: 8),
            ElevatedButton(onPressed: _ocupadoCarga ? null : _agregarOrdenCarga, child: const Text('AGREGAR')),
          ])),
        ],
        ...ordenes.map((o) {
          final items = ((o['items'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          final esOt = (o['tipo'] ?? '') == 'OT';
          final esExp = (o['tipo'] ?? '') == 'EXP';
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _TarjetaMovil(
              borderColor: esExp ? const Color(0xFFFED7AA) : (esOt ? const Color(0xFFC4B5FD) : const Color(0xFFBAE6FD)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(esExp ? Icons.flight_takeoff_rounded : (esOt ? Icons.move_up_rounded : Icons.receipt_long_outlined),
                      color: esExp ? const Color(0xFFC2410C) : (esOt ? const Color(0xFF6D28D9) : const Color(0xFF0369A1)), size: 20),
                  const SizedBox(width: 6),
                  Expanded(child: Text('${o['numero_ov']} · ${o['cargados']}/${o['total']}',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5))),
                  if (abierta && _aEntero(o['cargados']) == 0)
                    IconButton(tooltip: 'Sacar de la carga', onPressed: () => _quitarOrdenCarga(o),
                        icon: const Icon(Icons.remove_circle_outline, color: Color(0xFFB91C1C))),
                ]),
                if ((o['cliente'] ?? '').toString().isNotEmpty)
                  Text(o['cliente'].toString(), style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                ...items.map((i) {
                  final est = (i['estado'] ?? '').toString();
                  final color = est == 'CARGADO'
                      ? const Color(0xFF047857)
                      : (est == 'QUITADO' ? const Color(0xFF94A3B8) : const Color(0xFFB45309));
                  return InkWell(
                    onTap: abierta && !_ocupadoCarga ? () => _accionItemCarga(i) : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Icon(est == 'CARGADO' ? Icons.check_circle : (est == 'QUITADO' ? Icons.schedule_rounded : Icons.radio_button_unchecked),
                            color: color, size: 22),
                        const SizedBox(width: 8),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${(i['tipo'] ?? '') == 'PALLET' ? 'Pallet' : 'Bulto'} ${i['n']}/${i['total']} · ${i['codigo']}',
                              style: TextStyle(fontWeight: FontWeight.bold, color: est == 'QUITADO' ? const Color(0xFF94A3B8) : null)),
                          Text(est == 'QUITADO'
                              ? 'Para otro camión: ${i['motivo'] ?? ''}'
                              : [
                                  if (_aEntero(i['cajas']) > 0) '${i['cajas']} cj',
                                  if (_aEntero(i['unidades']) > 0) '${i['unidades']} UN',
                                  if (est == 'CARGADO') 'subido ${_fechaCortaTraslado(i['cargado_en'])}',
                                ].join(' · '),
                              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                        ])),
                        Text(est == 'CARGADO' ? 'CARGADO' : (est == 'QUITADO' ? 'OTRO CAMIÓN' : 'POR SUBIR'),
                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: color)),
                      ]),
                    ),
                  );
                }),
              ]),
            ),
          );
        }),
      ])),
      if (abierta)
        SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: SizedBox(width: double.infinity, height: 52, child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: hechos > 0 && hechos == total ? const Color(0xFF047857) : const Color(0xFF334155),
              foregroundColor: Colors.white),
            onPressed: _ocupadoCarga || hechos == 0 ? null : _cerrarCargaCamion,
            icon: _ocupadoCarga
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.lock_outline_rounded),
            label: Text(hechos == total ? 'CERRAR CARGA ($hechos)' : 'CERRAR CARGA ($hechos de $total)',
                style: const TextStyle(fontWeight: FontWeight.w900)),
          )),
        )),
    ]);
  }
}
