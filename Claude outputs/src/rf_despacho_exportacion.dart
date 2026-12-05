// ignore_for_file: invalid_use_of_protected_member
// Módulo 14: despacho de exportación.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfDespachoExportacion on _TerminalRfScreenState {
  String _errorDespacho(Object e) {
    final m = _mensajeError(e);
    if (m.contains('PGRST202') || (m.contains('wms_despacho') && (m.contains('Could not find') || m.contains('does not exist')))) {
      return 'Falta ejecutar 50_despachos_exportacion.sql en Supabase.';
    }
    return m;
  }

  Map<String, dynamic> _mapa(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  List<Map<String, dynamic>> _listaMapas(dynamic v) =>
      v is List ? v.map((e) => Map<String, dynamic>.from(e as Map)).toList() : <Map<String, dynamic>>[];

  String _milesDespacho(dynamic v) {
    final s = _aEntero(v).toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0 && s[i - 1] != '-') b.write('.');
      b.write(s[i]);
    }
    return b.toString();
  }

  String _empaqueTxt(dynamic emp) {
    final e = _mapa(emp);
    final partes = <String>[];
    if (_aEntero(e['cajas']) > 0) partes.add('${_milesDespacho(e['cajas'])} cj');
    if (_aEntero(e['displays']) > 0) partes.add('${_milesDespacho(e['displays'])} dsp');
    if (_aEntero(e['sueltas']) > 0) partes.add('${_milesDespacho(e['sueltas'])} un');
    return partes.isEmpty ? '0 cj' : partes.join(' + ');
  }

  Future<void> _cargarDespachos() async {
    if (!mounted) return;
    setState(() => _cargandoDespachos = true);
    try {
      final res = await rpcLectura('wms_despachos_lista', {'p_bodega': bodegaActiva, 'p_dias': 30});
      if (mounted) setState(() => _despachos = _listaMapas(res));
    } catch (e) {
      _notificar('No se pudieron leer los despachos: ${_errorDespacho(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _cargandoDespachos = false);
    }
  }

  Future<void> _abrirDespacho(dynamic id) async {
    setState(() => _cargandoDespachos = true);
    try {
      final res = await rpcLectura('wms_despacho_detalle', {'p_id': _aEntero(id)});
      if (mounted) setState(() => _despachoActivo = _mapa(res));
      _enfocarScanDespacho();
    } catch (e) {
      _notificar('No se pudo abrir el despacho: ${_errorDespacho(e)}', color: Colors.red);
    } finally {
      if (mounted) setState(() => _cargandoDespachos = false);
    }
  }

  void _volverListaDespachos() {
    setState(() {
      _despachoActivo = null;
      _txtScanDespacho.clear();
      _verLpnsDespacho = false;
    });
    _cargarDespachos();
  }

  bool get _despachoAbierto => (_mapa(_despachoActivo?['despacho'])['estado'] ?? '') == 'ABIERTO';

  void _enfocarScanDespacho() {
    Future.delayed(const Duration(milliseconds: 150), () {
      if (mounted && _despachoActivo != null && _despachoAbierto) _focoScanDespacho.requestFocus();
    });
  }

  Future<void> _escanearDespacho([String? leido]) async {
    final codigo = (leido ?? _txtScanDespacho.text).trim().toUpperCase();
    if (codigo.isEmpty || _ocupadoDespacho || _despachoActivo == null) return;
    setState(() => _ocupadoDespacho = true);
    try {
      final id = _mapa(_despachoActivo!['despacho'])['id'];
      final res = _mapa(await supabase.rpc('wms_despacho_escanear',
          params: {'p_id': _aEntero(id), 'p_lpn': codigo, 'p_usuario': _usuarioRf()}));
      if (!mounted) return;
      setState(() {
        _despachoActivo = _mapa(res['detalle']);
        _txtScanDespacho.clear();
      });
      if (res['resultado'] == 'YA_ESTABA') {
        _notificar('${res['lpn']} ya estaba en este despacho.', color: Colors.orange);
      } else {
        final avisos = (res['avisos'] as List?)?.map((e) => e.toString()).toList() ?? [];
        final tot = _mapa(_despachoActivo!['totales']);
        _notificar(
            '${res['lpn']} AGREGADO · van ${tot['pallets']} pallets / ${_milesDespacho(tot['unidades'])} UN'
            '${avisos.isEmpty ? '' : '\nOjo: ${avisos.join('; ')}'}',
            color: avisos.isEmpty ? const Color(0xFF047857) : const Color(0xFFB45309));
      }
    } catch (e) {
      _txtScanDespacho.clear();
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('No se pudo agregar', style: TextStyle(fontWeight: FontWeight.bold)),
            content: Text(_errorDespacho(e)),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ENTENDIDO'))],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _ocupadoDespacho = false);
      _enfocarScanDespacho();
    }
  }

  Future<void> _camaraDespacho() async {
    final cod = await showDialog<String>(
      context: context,
      builder: (_) => const _DialogoEscanerVivo(titulo: 'Escanear LPN del pallet'),
    );
    if (cod != null && cod.trim().isNotEmpty) {
      final limpio = cod.trim().toUpperCase();
      await _escanearDespacho((limpio.length == 18 && RegExp(r'^\d+$').hasMatch(limpio)) ? 'SSCC-$limpio' : limpio);
    }
  }

  Future<void> _quitarLpnDespacho(String lpn) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Quitar $lpn?', style: const TextStyle(fontWeight: FontWeight.bold)),
        content: const Text('El pallet sale de este despacho (no se mueve el stock).'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('NO')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('QUITAR')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final id = _mapa(_despachoActivo!['despacho'])['id'];
      final res = await supabase.rpc('wms_despacho_quitar_lpn', params: {'p_id': _aEntero(id), 'p_lpn': lpn, 'p_usuario': _usuarioRf()});
      if (mounted) setState(() => _despachoActivo = _mapa(res));
      _notificar('$lpn quitado del despacho.', color: const Color(0xFF047857));
    } catch (e) {
      _notificar('No se pudo quitar: ${_errorDespacho(e)}', color: Colors.red);
    }
  }

  Widget _construirVistaDespacho() {
    if (_despachoActivo != null) return _vistaDespachoActivo();
    final abiertos = _despachos.where((d) => d['estado'] == 'ABIERTO').toList();
    final otros = _despachos.where((d) => d['estado'] != 'ABIERTO').toList();
    Widget tarjeta(Map<String, dynamic> d) {
      final abierto = d['estado'] == 'ABIERTO';
      final ped = _aEntero(d['pedido_unidades']);
      final un = _aEntero(d['unidades']);
      return Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          onTap: () => _abrirDespacho(d['id']),
          leading: Icon(abierto ? Icons.flight_takeoff_rounded : Icons.verified_rounded,
              color: abierto ? const Color(0xFFBE185D) : const Color(0xFF64748B)),
          title: Text('${d['numero']} · ${d['destino']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
          subtitle: Text(
              '${d['referencia'] ?? 'Sin referencia'}${d['contenedor'] != null ? ' · ${d['contenedor']}' : ''}\n'
              '${d['pallets']} pallets · ${_milesDespacho(un)}${ped > 0 ? ' de ${_milesDespacho(ped)}' : ''} UN · ${d['estado']}',
              style: const TextStyle(fontSize: 11.5)),
          isThreeLine: true,
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _cargarDespachos,
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 86), children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(10)),
          child: const Row(children: [
            Icon(Icons.flight_takeoff_rounded, color: Color(0xFFF9A8D4), size: 28),
            SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('DESPACHO EXPORTACIÓN', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14)),
              Text('Elija el despacho y escanee cada LPN que sube', style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5)),
            ])),
          ]),
        ),
        const SizedBox(height: 10),
        if (_cargandoDespachos) const LinearProgressIndicator(),
        if (!_cargandoDespachos && abiertos.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No hay despachos abiertos. Se crean en el PC (Despachos de exportación) con su pedido.',
                textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF64748B))),
          ),
        ...abiertos.map(tarjeta),
        if (otros.isNotEmpty) ...[
          const Padding(padding: EdgeInsets.fromLTRB(4, 12, 4, 6), child: Text('CERRADOS (ÚLTIMOS 30 DÍAS)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF64748B)))),
          ...otros.map(tarjeta),
        ],
      ]),
    );
  }

  Widget _vistaDespachoActivo() {
    final cab = _mapa(_despachoActivo!['despacho']);
    final tot = _mapa(_despachoActivo!['totales']);
    final skus = _listaMapas(_despachoActivo!['sku']);
    final lpns = _listaMapas(_despachoActivo!['lpns']);
    final abierto = cab['estado'] == 'ABIERTO';
    final ped = _aEntero(tot['pedido_unidades']);
    final un = _aEntero(tot['unidades']);
    final sinPedido = ped == 0;

    Widget tarjetaSku(Map<String, dynamic> s) {
      final pedido = s['pedido_unidades'] == null ? null : _aEntero(s['pedido_unidades']);
      final esc = _aEntero(s['unidades']);
      final falta = _aEntero(s['falta']);
      final sobra = _aEntero(s['sobra']);
      final enPedido = s['en_pedido'] == true;
      final Color color = sinPedido
          ? const Color(0xFF64748B)
          : !enPedido
          ? const Color(0xFFB45309)
          : (falta > 0 ? (esc == 0 ? const Color(0xFF64748B) : const Color(0xFFB45309)) : (sobra > 0 ? const Color(0xFFB45309) : const Color(0xFF047857)));
      final estado = sinPedido ? 'SIN PEDIDO CARGADO' : !enPedido ? 'FUERA DEL PEDIDO' : (falta > 0 ? 'FALTAN ${_milesDespacho(falta)}' : (sobra > 0 ? 'SOBRAN ${_milesDespacho(sobra)}' : 'COMPLETO'));
      final lotes = _listaMapas(s['lotes']);
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: color.withOpacity(0.5))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${s['sku']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13))),
            Text(estado, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: color)),
          ]),
          if ((s['descripcion'] ?? '').toString().isNotEmpty)
            Text('${s['descripcion']}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569)), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text('Escaneado: ${_milesDespacho(esc)} UN${pedido != null ? ' de ${_milesDespacho(pedido)}' : ''} · ${s['pallets']} pallet(s)',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          if (pedido != null && pedido > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: LinearProgressIndicator(value: (esc / pedido).clamp(0, 1).toDouble(), color: color, backgroundColor: const Color(0xFFE2E8F0)),
            ),
          Text('${_empaqueTxt(s['empaque'])}  (${_aEntero(s['multiplo_caja']) == 0 ? 'solo display x${s['multiplo_display']}' : 'caja x${s['multiplo_caja']}${_aEntero(s['multiplo_display']) > 1 && _aEntero(s['multiplo_display']) < _aEntero(s['multiplo_caja']) ? ', display x${s['multiplo_display']}' : ''}'})',
              style: const TextStyle(fontSize: 11.5)),
          ...lotes.map((l) => Text('· Lote ${l['lote']} · vence ${l['vencimiento']} · ${_milesDespacho(l['unidades'])} UN (${_empaqueTxt(l['empaque'])})',
              style: const TextStyle(fontSize: 11, color: Color(0xFF334155)))),
        ]),
      );
    }

    Widget tarjetaLpn(Map<String, dynamic> l) {
      final contenido = _listaMapas(l['contenido']);
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFE2E8F0))),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${l['lpn']} · ${l['ubicacion'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
            ...contenido.map((c) => Text('${c['sku']} · lote ${c['lote']} · vence ${c['vencimiento']} · ${_empaqueTxt(c['empaque'])} = ${_milesDespacho(c['unidades'])} UN',
                style: const TextStyle(fontSize: 11, color: Color(0xFF475569)))),
          ])),
          if (abierto)
            IconButton(icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)), onPressed: () => _quitarLpnDespacho('${l['lpn']}')),
        ]),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _abrirDespacho(cab['id']),
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 86), children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              IconButton(icon: const Icon(Icons.arrow_back, color: Colors.white), onPressed: _volverListaDespachos),
              Expanded(child: Text('${cab['numero']} · ${cab['destino']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14))),
              Text('${cab['estado']}', style: TextStyle(color: abierto ? const Color(0xFF67E8F9) : const Color(0xFF94A3B8), fontWeight: FontWeight.bold, fontSize: 11)),
            ]),
            Text('${cab['referencia'] ?? 'Sin referencia'}${cab['contenedor'] != null ? ' · contenedor ${cab['contenedor']}' : ''}',
                style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5)),
            const SizedBox(height: 8),
            if (ped > 0) LinearProgressIndicator(value: (un / ped).clamp(0, 1).toDouble(), color: const Color(0xFF10B981), backgroundColor: const Color(0xFF334155)),
            const SizedBox(height: 6),
            Text('${tot['pallets']} pallets · ${_milesDespacho(tot['cajas'])} cajas · ${_milesDespacho(tot['displays'])} displays · ${_milesDespacho(un)} UN'
                '${ped > 0 ? ' de ${_milesDespacho(ped)} (${(un * 100 / ped).floor()}%)' : ''}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
          ]),
        ),
        const SizedBox(height: 10),
        if (sinPedido)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFFFBEB), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFFCD34D))),
            child: const Text('Este despacho no tiene pedido cargado: se puede escanear igual, pero no se compara contra lo pedido. '
                'El pedido se carga en el PC (Despachos de exportación › Cargar pedido).',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF92400E))),
          ),
        if (abierto)
          _TarjetaMovil(
            child: Column(children: [
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFBE185D), foregroundColor: Colors.white),
                  onPressed: _ocupadoDespacho ? null : _camaraDespacho,
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('ESCANEAR LPN (CÁMARA)', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _txtScanDespacho,
                focusNode: _focoScanDespacho,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UpperCaseTextFormatter()],
                onSubmitted: (_) => _escanearDespacho(),
                decoration: InputDecoration(
                  labelText: 'LPN (pistola o escribir)',
                  prefixIcon: const Icon(Icons.qr_code_2_rounded),
                  suffixIcon: _ocupadoDespacho
                      ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                      : IconButton(icon: const Icon(Icons.send_rounded), onPressed: () => _escanearDespacho()),
                ),
              ),
            ]),
          ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: ChoiceChip(label: Text('POR SKU (${skus.length})'), selected: !_verLpnsDespacho, onSelected: (_) => setState(() => _verLpnsDespacho = false))),
          const SizedBox(width: 8),
          Expanded(child: ChoiceChip(label: Text('LPN ESCANEADOS (${lpns.length})'), selected: _verLpnsDespacho, onSelected: (_) => setState(() => _verLpnsDespacho = true))),
        ]),
        const SizedBox(height: 8),
        if (!_verLpnsDespacho) ...(skus.isEmpty ? <Widget>[const Text('El despacho no tiene pedido ni LPN todavía.', style: TextStyle(color: Color(0xFF64748B)))] : skus.map(tarjetaSku)),
        if (_verLpnsDespacho) ...(lpns.isEmpty ? <Widget>[const Text('Todavía no se escanea ningún LPN.', style: TextStyle(color: Color(0xFF64748B)))] : lpns.map(tarjetaLpn)),
      ]),
    );
  }
}
