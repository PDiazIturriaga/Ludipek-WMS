// ignore_for_file: invalid_use_of_protected_member
// Módulo 17: auditoría de calidad AQL.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfCalidadAql on _TerminalRfScreenState {
  Future<void> _cargarAql() async {
    if (_cargandoAql) return;
    setState(() => _cargandoAql = true);
    try {
      final res = await rpcLectura('wms_aql_mis_auditorias', {'p_bodega': bodegaActiva, 'p_usuario': _usuarioRf()});
      if (!mounted) return;
      setState(() {
        _aqlLista = List<Map<String, dynamic>>.from((res as List? ?? const []).map((e) => Map<String, dynamic>.from(e as Map)));
      });
    } catch (e, st) {
      registrarErrorApp('CALIDAD_AQL', e, st);
      _notificar('No se pudieron cargar las auditorías: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _cargandoAql = false);
    }
  }

  void _aqlAbrir(Map<String, dynamic> a) {
    setState(() {
      _aqlActiva = a;
      _aqlCriticos = 0;
      _aqlMayores = 0;
      _aqlMenores = 0;
      _aqlDefectos.clear();
      _aqlResultadoManual = 'AUTORIZADA';
      _txtAqlObs.clear();
      _txtAqlMuestra.text = (a['muestra'] ?? '').toString();
    });
  }

  Future<void> _aqlNueva({String? codigo}) async {
    if (_guardandoAql) return;
    final enCurso = _aqlLista.where((a) => a['estado'] == 'EN_CURSO').toList();
    if (codigo == null && enCurso.isNotEmpty) {
      _notificar('Termine o anule la auditoría ${enCurso.first['codigo']} antes de sortear otra.', color: Colors.orange);
      _aqlAbrir(enCurso.first);
      return;
    }
    setState(() => _guardandoAql = true);
    try {
      final res = codigo == null
          ? await supabase.rpc('wms_aql_sortear', params: {'p_bodega': bodegaActiva, 'p_usuario': _usuarioRf(), 'p_nivel': 'II'})
          : await supabase.rpc('wms_aql_iniciar', params: {
              'p_bodega': bodegaActiva, 'p_codigo': codigo.trim().toUpperCase(), 'p_lote': null,
              'p_usuario': _usuarioRf(), 'p_nivel': 'II'});
      final a = Map<String, dynamic>.from(res as Map);
      _txtAqlCodigo.clear();
      await _cargarAql();
      _aqlAbrir(a);
    } catch (e, st) {
      registrarErrorApp('CALIDAD_AQL', e, st);
      _notificar('No se pudo iniciar: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _guardandoAql = false);
    }
  }

  Future<void> _aqlCambiarNivel(String nivel) async {
    final a = _aqlActiva;
    if (a == null) return;
    try {
      final res = await supabase.rpc('wms_aql_cambiar_nivel', params: {
        'p_id': a['id'], 'p_nivel': nivel, 'p_muestra': int.tryParse(_txtAqlMuestra.text.trim()),
      });
      setState(() {
        _aqlActiva = Map<String, dynamic>.from(res as Map);
        _txtAqlMuestra.text = (_aqlActiva!['muestra'] ?? '').toString();
      });
    } catch (e, st) {
      registrarErrorApp('CALIDAD_AQL', e, st);
      _notificar('No se pudo cambiar el nivel: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    }
  }

  bool get _aqlPersonalizado => (_aqlActiva?['nivel'] ?? '') == 'PERSONALIZADO';

  String _aqlResultadoPrevisto() {
    final a = _aqlActiva;
    if (a == null) return '';
    if (_aqlPersonalizado) return _aqlResultadoManual == 'RECHAZADA' ? 'RECHAZADO' : 'APROBADO';
    final rc = (a['re_critico'] as num?)?.toInt() ?? 1;
    final rma = (a['re_mayor'] as num?)?.toInt() ?? 1;
    final rme = (a['re_menor'] as num?)?.toInt() ?? 1;
    return (_aqlCriticos >= rc || _aqlMayores >= rma || _aqlMenores >= rme) ? 'RECHAZADO' : 'APROBADO';
  }

  Future<void> _aqlGuardar() async {
    final a = _aqlActiva;
    if (a == null || _guardandoAql) return;
    final total = _aqlCriticos + _aqlMayores + _aqlMenores;
    if (total > 0 && _aqlDefectos.isEmpty && _txtAqlObs.text.trim().isEmpty) {
      _notificar('Marque qué defectos encontró o escriba una observación.', color: Colors.orange);
      return;
    }
    final previsto = _aqlResultadoPrevisto();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Guardar ${a['codigo']}'),
        content: Text('Muestra ${_aqlPersonalizado ? _txtAqlMuestra.text : a['muestra']} UN · críticos $_aqlCriticos · '
            'mayores $_aqlMayores · menores $_aqlMenores.\n\nResultado: $previsto'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('REVISAR')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: previsto == 'RECHAZADO' ? const Color(0xFFB91C1C) : const Color(0xFF047857),
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('GUARDAR'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _guardandoAql = true);
    try {
      final res = Map<String, dynamic>.from(await supabase.rpc('wms_aql_registrar', params: {
        'p_id': a['id'], 'p_criticos': _aqlCriticos, 'p_mayores': _aqlMayores, 'p_menores': _aqlMenores,
        'p_defectos': _aqlDefectos.toList(), 'p_observacion': _txtAqlObs.text.trim(),
        'p_resultado_manual': _aqlPersonalizado ? _aqlResultadoManual : null,
        'p_muestra': _aqlPersonalizado ? int.tryParse(_txtAqlMuestra.text.trim()) : null,
        'p_usuario': _usuarioRf(),
      }) as Map);
      final rech = res['estado'] == 'RECHAZADO';
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: rech ? const Color(0xFFFEF2F2) : const Color(0xFFF0FDF4),
            title: Row(children: [
              Icon(rech ? Icons.cancel_rounded : Icons.verified_rounded,
                  color: rech ? const Color(0xFFB91C1C) : const Color(0xFF047857), size: 32),
              const SizedBox(width: 10),
              Text(rech ? 'RECHAZADO' : 'APROBADO',
                  style: TextStyle(fontWeight: FontWeight.w900, color: rech ? const Color(0xFFB91C1C) : const Color(0xFF047857))),
            ]),
            content: Text(rech
                ? '${res['codigo']} queda registrada como RECHAZADA. Se avisa por correo a calidad. El stock sigue disponible.'
                : '${res['codigo']} aprobada. Gracias.'),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
          ),
        );
      }
      setState(() => _aqlActiva = null);
      await _cargarAql();
    } catch (e, st) {
      registrarErrorApp('CALIDAD_AQL', e, st);
      _notificar('No se guardó: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    } finally {
      if (mounted) setState(() => _guardandoAql = false);
    }
  }

  Future<void> _aqlAnular() async {
    final a = _aqlActiva;
    if (a == null) return;
    final motivo = await _pedirMotivoHallazgo(
      titulo: 'Anular ${a['codigo']}',
      ayuda: 'La auditoría queda anulada con su motivo.',
      motivos: const ['Producto no accesible (en altura sin grúa)', 'No se encontró en la ubicación', 'Sorteo repetido', 'Otro'],
      textoBoton: 'ANULAR',
    );
    if (motivo == null) return;
    try {
      await supabase.rpc('wms_aql_anular', params: {'p_id': a['id'], 'p_motivo': motivo, 'p_usuario': _usuarioRf()});
      _notificar('${a['codigo']} anulada.', color: const Color(0xFF047857));
      setState(() => _aqlActiva = null);
      await _cargarAql();
    } catch (e, st) {
      registrarErrorApp('CALIDAD_AQL', e, st);
      _notificar('No se pudo anular: ${_mensajeError(e)}', color: const Color(0xFFB91C1C));
    }
  }

  Widget _aqlFila(String etiqueta, dynamic valor, {bool negrita = false}) {
    final v = (valor ?? '').toString();
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 108, child: Text(etiqueta, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)))),
        Expanded(
          child: Text(v.isEmpty ? '—' : v,
              style: TextStyle(fontSize: 12.5, fontWeight: negrita ? FontWeight.w900 : FontWeight.w600, color: const Color(0xFF0F172A))),
        ),
      ]),
    );
  }

  String _aqlFecha(dynamic v) {
    final s = (v ?? '').toString();
    return s.length >= 10 ? '${s.substring(8, 10)}-${s.substring(5, 7)}-${s.substring(0, 4)}' : s;
  }

  Widget _aqlContador(String titulo, int valor, int? ac, int? re, ValueChanged<int> cambiar) {
    final malo = re != null && valor >= re;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: malo ? const Color(0xFFFEF2F2) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: malo ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0)),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
            Text(re == null ? 'Sin plan (personalizado)' : 'Acepta hasta $ac · rechaza con $re',
                style: TextStyle(fontSize: 10.5, color: malo ? const Color(0xFFB91C1C) : const Color(0xFF64748B))),
          ]),
        ),
        IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: valor > 0 ? () => cambiar(valor - 1) : null),
        SizedBox(width: 34, child: Text('$valor', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: malo ? const Color(0xFFB91C1C) : const Color(0xFF0F172A)))),
        IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: () => cambiar(valor + 1)),
      ]),
    );
  }

  Widget _construirVistaAql() {
    if (_aqlActiva != null) return _construirAuditoriaAql();
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          borderColor: const Color(0xFFFDBA74),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(
                child: Text('AUDITORÍA DE CALIDAD AQL', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF9A3412))),
              ),
              IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.sync, size: 20), onPressed: _cargarAql),
            ]),
            const Text('MIL-STD-105E sobre stock en rack. El sistema elige al azar (más probable lo recibido hace poco '
                'y los proveedores con rechazos) y le dice dónde ir.',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEA580C), foregroundColor: Colors.white),
                onPressed: _guardandoAql ? null : () => _aqlNueva(),
                icon: _guardandoAql
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.casino_rounded),
                label: const Text('SORTEAR PRODUCTO A AUDITAR', style: TextStyle(fontWeight: FontWeight.w900)),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _txtAqlCodigo,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [UpperCaseTextFormatter()],
              decoration: InputDecoration(
                labelText: 'O audite algo puntual: LPN, ubicación o SKU',
                prefixIcon: const Icon(Icons.qr_code_scanner_rounded),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.camera_alt_outlined),
                  onPressed: () async {
                    await _escanearParaCampo(_txtAqlCodigo, 'Escanear LPN, ubicación o producto');
                    if (_txtAqlCodigo.text.trim().isNotEmpty) await _aqlNueva(codigo: _txtAqlCodigo.text);
                  },
                ),
              ),
              onSubmitted: (v) {
                if (v.trim().isNotEmpty) _aqlNueva(codigo: v);
              },
            ),
          ]),
        ),
        const SizedBox(height: 10),
        if (_cargandoAql) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (!_cargandoAql && _aqlLista.isEmpty)
          const _TarjetaMovil(child: Text('Hoy aún no hay auditorías suyas.', style: TextStyle(color: Color(0xFF64748B)))),
        ..._aqlLista.map((a) {
          final est = (a['estado'] ?? '').toString();
          final color = est == 'RECHAZADO'
              ? const Color(0xFFB91C1C)
              : (est == 'APROBADO' ? const Color(0xFF047857) : (est == 'ANULADA' ? const Color(0xFF64748B) : const Color(0xFFEA580C)));
          return Card(
            margin: const EdgeInsets.only(bottom: 6),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: color.withOpacity(0.5))),
            child: ListTile(
              dense: true,
              onTap: est == 'EN_CURSO' ? () => _aqlAbrir(a) : null,
              leading: Icon(
                  est == 'EN_CURSO' ? Icons.pending_actions_rounded : (est == 'RECHAZADO' ? Icons.cancel_rounded : Icons.verified_rounded),
                  color: color),
              title: Text('${a['codigo']} · ${a['sku']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
              subtitle: Text('${a['ubicacion'] ?? ''} · lote ${a['lote']} · ${a['proveedor'] ?? 'sin proveedor'}',
                  style: const TextStyle(fontSize: 11)),
              trailing: Text(est == 'EN_CURSO' ? 'EN CURSO' : est,
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11, color: color)),
            ),
          );
        }),
      ],
    );
  }

  Widget _construirAuditoriaAql() {
    final a = _aqlActiva!;
    final traz = Map<String, dynamic>.from((a['trazabilidad'] as Map?) ?? const {});
    final p = Map<String, dynamic>.from((traz['principal'] as Map?) ?? const {});
    final recepciones = (traz['recepciones'] as List? ?? const []);
    final previsto = _aqlResultadoPrevisto();
    final rech = previsto == 'RECHAZADO';
    final defectosTotales = _aqlCriticos + _aqlMayores + _aqlMenores;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          borderColor: const Color(0xFFFDBA74),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => setState(() => _aqlActiva = null)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${a['codigo']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Color(0xFF9A3412))),
                  Text((a['motivo_seleccion'] ?? '').toString(), style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                ]),
              ),
            ]),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 4, bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: const Color(0xFF1E3A8A), borderRadius: BorderRadius.circular(8)),
              child: Column(children: [
                const Text('VAYA A', style: TextStyle(color: Color(0xFFBFDBFE), fontSize: 11, fontWeight: FontWeight.bold)),
                Text('${a['ubicacion'] ?? 'SIN UBICACIÓN'}',
                    style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
                if (a['lpn'] != null) Text('Pallet ${a['lpn']}', style: const TextStyle(color: Colors.white, fontSize: 13)),
              ]),
            ),
            _aqlFila('SKU', a['sku'], negrita: true),
            _aqlFila('Descripción', a['descripcion']),
            _aqlFila('Lote', a['lote'], negrita: true),
            _aqlFila('Vencimiento', _aqlFecha(a['vencimiento'])),
          ]),
        ),
        const SizedBox(height: 10),
        _TarjetaMovil(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('DE DÓNDE VIENE', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Color(0xFF1E3A8A))),
            const SizedBox(height: 6),
            if (p.isEmpty)
              const Text('No se encontró la recepción de este SKU y lote en el WMS (stock anterior al sistema o traslado).',
                  style: TextStyle(fontSize: 11.5, color: Color(0xFFB45309))),
            if (p.isNotEmpty) ...[
              _aqlFila('Proveedor', p['proveedor'], negrita: true),
              _aqlFila('OC', p['numero_oc']),
              _aqlFila('Factura', p['factura']),
              _aqlFila('Contenedor', p['contenedor']),
              _aqlFila('ASN', p['asn']),
              _aqlFila('Recepción', _aqlFecha(p['fecha_recepcion'])),
              _aqlFila('LPN recibido', p['lpn_recepcion']),
              _aqlFila('SKU proveedor', p['sku_proveedor']),
              if (recepciones.length > 1)
                Text('Este lote llegó en ${traz['pallets_recibidos']} pallets.',
                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
            ],
          ]),
        ),
        const SizedBox(height: 10),
        _TarjetaMovil(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('PLAN DE MUESTREO', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Color(0xFF1E3A8A))),
            const SizedBox(height: 6),
            Text('Lote en bodega: ${a['lote_unidades']} UN (todas las ubicaciones)', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _TerminalRfScreenState._aqlNiveles.contains(a['nivel']) ? a['nivel'] as String : 'II',
                  decoration: const InputDecoration(labelText: 'Nivel de inspección', isDense: true),
                  items: _TerminalRfScreenState._aqlNiveles.map((n) => DropdownMenuItem(value: n, child: Text(n == 'PERSONALIZADO' ? 'Personalizado' : n))).toList(),
                  onChanged: (v) {
                    if (v != null) _aqlCambiarNivel(v);
                  },
                ),
              ),
              const SizedBox(width: 12),
              if (!_aqlPersonalizado)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(8)),
                  child: Column(children: [
                    const Text('REVISAR', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF166534))),
                    Text('${a['muestra']} UN', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF166534))),
                    Text('Letra ${a['letra']}', style: const TextStyle(fontSize: 10, color: Color(0xFF166534))),
                  ]),
                ),
              if (_aqlPersonalizado)
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: _txtAqlMuestra,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Muestra (UN)', isDense: true),
                  ),
                ),
            ]),
            if (_aqlPersonalizado) ...[
              const SizedBox(height: 8),
              const Text('Resultado de la muestra', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              Wrap(spacing: 8, children: [
                for (final r in ['AUTORIZADA', 'RECHAZADA'])
                  ChoiceChip(
                    label: Text(r == 'AUTORIZADA' ? 'Autorizada' : 'Rechazada'),
                    selected: _aqlResultadoManual == r,
                    selectedColor: r == 'AUTORIZADA' ? const Color(0xFFBBF7D0) : const Color(0xFFFECACA),
                    onSelected: (_) => setState(() => _aqlResultadoManual = r),
                  ),
              ]),
            ],
          ]),
        ),
        const SizedBox(height: 10),
        _TarjetaMovil(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('DEFECTOS ENCONTRADOS EN LA MUESTRA', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Color(0xFF1E3A8A))),
            const SizedBox(height: 6),
            _aqlContador('Críticos (AQL 0,65)', _aqlCriticos, (a['ac_critico'] as num?)?.toInt(), (a['re_critico'] as num?)?.toInt(),
                (v) => setState(() => _aqlCriticos = v)),
            _aqlContador('Mayores (AQL 2,5)', _aqlMayores, (a['ac_mayor'] as num?)?.toInt(), (a['re_mayor'] as num?)?.toInt(),
                (v) => setState(() => _aqlMayores = v)),
            _aqlContador('Menores (AQL 4,0)', _aqlMenores, (a['ac_menor'] as num?)?.toInt(), (a['re_menor'] as num?)?.toInt(),
                (v) => setState(() => _aqlMenores = v)),
            if (defectosTotales > 0) ...[
              const SizedBox(height: 6),
              const Text('¿Qué encontró? (marque todo lo que aplique)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              ..._TerminalRfScreenState._aqlTiposDefecto.entries.map((g) => Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(g.key, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: Color(0xFF64748B))),
                      Wrap(spacing: 6, runSpacing: 2, children: g.value.map((t) {
                        final etiqueta = '${g.key[0]}${g.key.substring(1).toLowerCase()}: $t';
                        return FilterChip(
                          label: Text(t, style: const TextStyle(fontSize: 11)),
                          selected: _aqlDefectos.contains(etiqueta),
                          onSelected: (v) => setState(() => v ? _aqlDefectos.add(etiqueta) : _aqlDefectos.remove(etiqueta)),
                        );
                      }).toList()),
                    ]),
                  )),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: _txtAqlObs,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Observación (opcional)', border: OutlineInputBorder()),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: rech ? const Color(0xFFFEE2E2) : const Color(0xFFDCFCE7),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text('Resultado según el plan: $previsto',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: rech ? const Color(0xFFB91C1C) : const Color(0xFF047857))),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF64748B)),
                onPressed: _guardandoAql ? null : _aqlAnular,
                child: const Text('ANULAR'),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: SizedBox(
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: rech ? const Color(0xFFB91C1C) : const Color(0xFF047857), foregroundColor: Colors.white),
                onPressed: _guardandoAql ? null : _aqlGuardar,
                icon: const Icon(Icons.save_rounded),
                label: const Text('GUARDAR RESULTADO', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ),
        ]),
      ],
    );
  }
}
