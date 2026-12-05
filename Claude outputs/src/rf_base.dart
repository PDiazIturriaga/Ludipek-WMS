// ignore_for_file: invalid_use_of_protected_member
// Núcleo: mis tareas de conteo, borradores, permisos RF, mesas de packing y avisos.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfBase on _TerminalRfScreenState {
  Future<void> _cargarMisTareasConteo() async {
    _tareasConteoLeidas = DateTime.now();
    final minima = await versionMinimaServidor();
    if (mounted && versionDesactualizada(minima) != _hayVersionNueva) {
      setState(() => _hayVersionNueva = versionDesactualizada(minima));
    }
    try {
      final res = await rpcLectura('wms_tareas_conteo', {
        'p_bodega': bodegaActiva,
        'p_usuario': _usuarioRf(),
        'p_solo_abiertas': true,
      });
      final lista = List<Map<String, dynamic>>.from((res as List).map((e) => Map<String, dynamic>.from(e as Map)))
          .where((t) => t['estado'] == 'PENDIENTE' || t['estado'] == 'EN_PROCESO')
          .toList();
      // Tareas con todo contado se cierran solas
      final completas = lista.where((t) {
        final total = (t['total'] as num?)?.toInt() ?? 0;
        final avance = (t['avance'] as num?)?.toInt() ?? 0;
        return total > 0 && avance >= total;
      }).toList();
      for (final t in completas) {
        try {
          await supabase.rpc('wms_actualizar_tarea_conteo', params: {'p_id': t['id'], 'p_estado': 'COMPLETADA', 'p_usuario': _usuarioRf()});
          lista.remove(t);
          _notificar('¡${_tituloTareaConteo(t)} completada! (${t['avance']} de ${t['total']})', color: const Color(0xFF047857));
        } catch (_) {}
      }
      if (mounted) setState(() => _misTareasConteo = lista);
    } catch (_) {
      // Sin el script 09 en la base no hay tareas: el menú funciona igual
    }
  }

  /// Después de contar: vuelve a leer el avance de las tareas (sin esperar el minuto del menú)
  void _refrescarTareasConteo() {
    _tareasConteoLeidas = DateTime.now();
    Future.microtask(_cargarMisTareasConteo);
  }

  String _tituloTareaConteo(Map t) {
    switch ((t['tipo'] ?? '').toString()) {
      case 'VACIAS':
        return 'Auditar vacías · pasillo ${t['pasillo']}';
      case 'SKU':
        return 'Cíclico SKU ${t['sku']}';
      default:
        return 'Contar pasillo ${t['pasillo']}';
    }
  }

  Future<void> _abrirTareaConteo(Map t) async {
    final tipo = (t['tipo'] ?? 'PASILLO').toString();
    final int idxModulo = tipo == 'VACIAS' ? 6 : (tipo == 'SKU' ? 7 : 3);
    if (!_tienePermisoModulo(idxModulo)) {
      _notificar('Su usuario no tiene habilitado el módulo de esta tarea. Avise a su supervisor.', color: const Color(0xFFB91C1C));
      return;
    }
    if (t['estado'] == 'PENDIENTE') {
      try {
        await supabase.rpc('wms_actualizar_tarea_conteo', params: {'p_id': t['id'], 'p_estado': 'EN_PROCESO', 'p_usuario': _usuarioRf()});
      } catch (_) {}
    }
    final pasillo = (t['pasillo'] ?? '').toString();
    if (tipo == 'VACIAS') {
      setState(() {
        _tabActual = 6;
        _mostrarMenuCentral = false;
      });
      await _cargarUbicacionesVacias();
      if (mounted) setState(() => _pasilloFiltro = pasillo);
    } else if (tipo == 'SKU') {
      _abrirModulo(7);
      final sku = (t['sku'] ?? '').toString();
      _txtSkuCiclicoDirigido.text = sku;
      await _cargarUbicacionesSkuDirigido(skuForzado: sku);
    } else {
      _abrirModulo(3);
      setState(() => _cicloUbicacionCtrl.text = '$pasillo-');
      _notificar('Cuente cada ubicación con stock del pasillo $pasillo (${t['avance'] ?? 0} de ${t['total'] ?? 0} hechas).',
          color: const Color(0xFF4338CA));
    }
  }

  Future<void> _terminarTareaConteo(Map t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Terminó la tarea?', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text('${_tituloTareaConteo(t)}\nAvance registrado: ${t['avance'] ?? 0} de ${t['total'] ?? 0}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('NO')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('SÍ, TERMINÉ')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await supabase.rpc('wms_actualizar_tarea_conteo', params: {'p_id': t['id'], 'p_estado': 'COMPLETADA', 'p_usuario': _usuarioRf()});
      _notificar('Tarea cerrada. ¡Gracias!', color: const Color(0xFF047857));
    } catch (e) {
      _notificar('No se pudo cerrar la tarea: ${_mensajeError(e)}', color: Colors.red);
    }
    await _cargarMisTareasConteo();
  }

  Widget _tarjetaMisTareasConteo() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2FF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF4338CA).withOpacity(0.4), width: 1.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.assignment_ind_rounded, color: Color(0xFF4338CA)),
            const SizedBox(width: 8),
            Expanded(
              child: Text('MIS TAREAS DE CONTEO (${_misTareasConteo.length})',
                  style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF4338CA))),
            ),
            IconButton(icon: const Icon(Icons.sync, size: 20), onPressed: _cargarMisTareasConteo),
          ]),
          ..._misTareasConteo.map((t) {
            final int total = (t['total'] as num?)?.toInt() ?? 0;
            final int avance = (t['avance'] as num?)?.toInt() ?? 0;
            return Container(
              margin: const EdgeInsets.only(top: 8),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
              child: ListTile(
                onTap: () => _abrirTareaConteo(t),
                title: Text(_tituloTareaConteo(t), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: total == 0 ? 0.0 : (avance / total).clamp(0.0, 1.0).toDouble(),
                    minHeight: 6,
                    color: const Color(0xFF4338CA),
                    backgroundColor: const Color(0xFFE2E8F0),
                  ),
                  const SizedBox(height: 4),
                  Text('$avance de $total ubicaciones${t['estado'] == 'EN_PROCESO' ? ' · en proceso' : ''}',
                      style: const TextStyle(fontSize: 11.5)),
                ]),
                trailing: IconButton(
                  tooltip: 'Terminé',
                  icon: const Icon(Icons.task_alt_rounded, color: Color(0xFF047857)),
                  onPressed: () => _terminarTareaConteo(t),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  // FARMACIA (script 37) y ESTANTE-GIWI (script 41, provisorio): zonas únicas que también son picking
  bool _esUbicacionPicking(String u) {
    final x = u.trim().toUpperCase();
    return x == 'FARMACIA' || x == 'ESTANTE-GIWI' || RegExp(r'^[A-Z]-\d{2}-01$').hasMatch(x);
  }

  /// ¿[u] es picking para un SKU cuyo picking asignado es [fija]? Si el SKU pickea en una zona
  /// (ESTANTE-GIWI, FARMACIA), solo esa zona es picking: lo demás es almacenamiento aunque sea nivel 01.
  bool _esPickingParaSku(String u, String? fija) {
    final x = u.trim().toUpperCase();
    final f = (fija ?? '').trim().toUpperCase();
    if (f.isNotEmpty && !RegExp(r'^[A-Z]-\d{2}-01$').hasMatch(f)) return x == f;
    return _esUbicacionPicking(x);
  }

  bool _esUbicacionMerma(String u) {
    final x = u.trim().toUpperCase();
    return x == 'ZONA-MERMA' || RegExp(r'^ME-\d{2}-\d{2}$').hasMatch(x);
  }

  /// Destino sugerido: donde el SKU ya está en picking; si no, el nivel 01 de la misma columna del origen.
  String _destinoPickingPara(Map origen) {
    if ((_pickingFijoSku ?? '').isNotEmpty) return _pickingFijoSku!;
    if (_stockPickingSku.isNotEmpty) return (_stockPickingSku.first['codigo_ubicacion'] ?? '').toString().toUpperCase();
    final m = RegExp(r'^([A-Z])-(\d{2})-\d{2}$').firstMatch((origen['codigo_ubicacion'] ?? '').toString().toUpperCase());
    return m == null ? '' : '${m.group(1)}-${m.group(2)}-01';
  }

  String _claveBorrador(String modulo) =>
      'wms_borrador|${(usuarioActivo?['usuario'] ?? '').toString().toUpperCase()}|$bodegaActiva|$modulo';

  Map<String, dynamic>? _borradorVacias() {
    if (_vaciasVerificadas.isEmpty && _vaciasConHallazgoRojo.isEmpty) return null;
    return {
      'verificadas': _vaciasVerificadas.map((e) => e.toString()).toList(),
      'rojas': _vaciasConHallazgoRojo.map((e) => e.toString()).toList(),
      'detalle_rojas': _vaciasOcupadasDetalle.map((k, v) => MapEntry(k.toString(), v.toString())),
      'pasillo': _pasilloFiltro,
      'guardado': DateTime.now().toIso8601String(),
    };
  }

  Map<String, dynamic>? _borradorCiclicoSku() {
    if (_skuDirigidoActivo.isEmpty && _estadoAuditoriaPorId.isEmpty && _itemsAuditadosSkuMemoria.isEmpty) return null;
    return {
      'sku': _skuDirigidoActivo,
      'texto': _txtSkuCiclicoDirigido.text,
      'estados': _estadoAuditoriaPorId.map((k, v) => MapEntry('$k', v)),
      'motivos': _motivoIncidenciaPorId.map((k, v) => MapEntry('$k', v)),
      'items': _itemsAuditadosSkuMemoria.map((k, v) => MapEntry('$k', v)),
      'filas': _ubicacionesSkuDirigido,
      'guardado': DateTime.now().toIso8601String(),
    };
  }

  Future<void> _guardarBorradores() async {
    if (!_borradoresListos || usuarioActivo == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final borradores = {'VACIAS': _borradorVacias, 'CICLICO_SKU': _borradorCiclicoSku};
      for (final e in borradores.entries) {
        try {   // cada módulo por separado: si uno falla, el otro igual se guarda
          final datos = e.value();
          if (datos == null) {
            await prefs.remove(_claveBorrador(e.key));
          } else {
            await prefs.setString(_claveBorrador(e.key), jsonEncode(datos, toEncodable: (o) => o.toString()));
          }
        } catch (ex) {
          debugPrint('Trabajo en curso ${e.key}: $ex');
        }
      }
    } catch (e) {
      debugPrint('No se pudo guardar el trabajo en curso: $e');
    }
  }

  Future<void> _descartarBorrador(String modulo) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_claveBorrador(modulo));
    } catch (_) {}
  }

  Future<void> _confirmarDescartar(String nombre, VoidCallback limpiar) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Descartar el trabajo en curso?'),
        content: Text('Se borrará lo marcado en $nombre. Lo que ya envió no se ve afectado.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('NO')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB91C1C), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true), child: const Text('DESCARTAR')),
        ],
      ),
    );
    if (ok == true && mounted) setState(limpiar);
  }

  /// Tarjeta en el menú: trabajo sin terminar, con acceso directo
  Widget? _tarjetaTrabajoEnCurso() {
    final items = <Widget>[];
    if (_vaciasVerificadas.isNotEmpty || _vaciasConHallazgoRojo.isNotEmpty) {
      items.add(ListTile(
        dense: true, contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.grid_off_rounded, color: Color(0xFF0F766E)),
        title: const Text('Ubicaciones vacías', style: TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text('${_vaciasVerificadas.length} confirmadas · ${_vaciasConHallazgoRojo.length} ocupadas'
            '${_pasilloFiltro != 'TODOS' ? ' · pasillo $_pasilloFiltro' : ''}'),
        trailing: IconButton(
          tooltip: 'Descartar', icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF94A3B8)),
          onPressed: () => _confirmarDescartar('Ubicaciones vacías', () {
            _vaciasVerificadas.clear();
            _vaciasConHallazgoRojo.clear();
            _descartarBorrador('VACIAS');
          }),
        ),
        onTap: () => _abrirModulo(6),
      ));
    }
    if (_skuDirigidoActivo.isNotEmpty || _estadoAuditoriaPorId.isNotEmpty) {
      items.add(ListTile(
        dense: true, contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF6D28D9)),
        title: Text('Conteo por SKU ${_skuDirigidoActivo.isEmpty ? '' : _skuDirigidoActivo}',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text('${_estadoAuditoriaPorId.length} de ${_ubicacionesSkuDirigido.length} ubicaciones marcadas'),
        trailing: IconButton(
          tooltip: 'Descartar', icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFF94A3B8)),
          onPressed: () => _confirmarDescartar('el conteo por SKU', () {
            _estadoAuditoriaPorId.clear();
            _motivoIncidenciaPorId.clear();
            _itemsAuditadosSkuMemoria.clear();
            _ubicacionesSkuDirigido.clear();
            _txtSkuCiclicoDirigido.clear();
            _skuDirigidoActivo = '';
            _descartarBorrador('CICLICO_SKU');
          }),
        ),
        onTap: () => _abrirModulo(7),
      ));
    }
    if (items.isEmpty) return null;
    return _TarjetaMovil(
      borderColor: const Color(0xFF1D4ED8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.restore_rounded, color: Color(0xFF1D4ED8)),
          SizedBox(width: 8),
          Expanded(child: Text('TRABAJO EN CURSO', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF1E3A8A)))),
        ]),
        const Text('Quedó guardado en este teléfono. Toque para continuar.', style: TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
        ...items,
      ]),
    );
  }

  bool _tienePermisoModulo(int idx) {
    // Inventario por sede (script 83): Perú solo ve el suyo; el de Concepción solo existe en Concepción.
    final esPeru = esBodegaPeru(bodegaActiva);
    if (esPeru != (idx == 18)) return false;
    if (idx == 19 && !_esBodegaConcepcion) return false;
    // Concepción solo muestra sus módulos (lista _modulosConcepcion en main.dart), aunque el usuario sea ADMIN.
    if (_esBodegaConcepcion && !_TerminalRfScreenState._modulosConcepcion.contains(idx)) return false;
    final rol = (usuarioActivo?['rol'] ?? '').toString().toUpperCase();
    if (rol.contains('ADMIN')) return true;
    final dynamic valorPermisos = usuarioActivo?['modulos_rf'] ?? usuarioActivo?['permisos_rf'];
    final raw = (valorPermisos is List ? valorPermisos.join(',') : (valorPermisos ?? '').toString())
        .toUpperCase()
        .replaceAll(RegExp(r'[\[\]"]'), '');
    final permisos = raw
        .split(RegExp(r'[,;]'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty && p != 'NULL')
        .toSet();
    // Inventario de Concepción: solo a quien se le libere. En Concepción, sin módulos asignados no se ve nada.
    if (idx == 19) return permisos.contains('APP_INVENTARIO_CCP');
    if (_esBodegaConcepcion && permisos.isEmpty) return false;
    // Sin permisos configurados se mantiene el acceso completo (mismo criterio que el PC).
    if (permisos.isEmpty) return true;
    // Permisos nuevos (uno por módulo, script 31): si el usuario ya los tiene, mandan ellos
    if (permisos.any((p) => p.startsWith('APP_'))) {
      final codigo = _TerminalRfScreenState._permisoAppPorModulo[idx];
      return codigo == null || permisos.contains(codigo);
    }
    final requeridos = _TerminalRfScreenState._permisosRfPorModulo[idx] ?? const <String>[];
    return requeridos.isEmpty || requeridos.any(permisos.contains);
  }

  /// Cada orden se pickea en su módulo: OT (traslado) en Picking OT (12), -FA en Picking farmacia (5)
  /// y las OV normales en Picking normal (9).
  int _moduloPickingDeOrden(Map ov) {
    final n = (ov['numero_ov'] ?? '').toString().trim().toUpperCase();
    final c = (ov['canal_venta'] ?? '').toString().toUpperCase();
    if (n.startsWith('OT-')) return 12;
    if (n.endsWith('-FA') || c.contains('FARM')) return 5;
    return 9;
  }

  String _nombreModuloPicking(int idx) =>
      idx == 12 ? 'Picking OT (traslados)' : (idx == 5 ? 'Picking farmacia (-FA)' : 'Picking normal');

  /// Punto único de entrada a los módulos (menú central y menú lateral).
  void _abrirModulo(int idx, {bool desdeDrawer = false}) {
    if (desdeDrawer) Navigator.pop(context);
    if (!_tienePermisoModulo(idx)) {
      _notificar('Acceso restringido: su usuario no tiene permiso para este módulo.', color: const Color(0xFFB91C1C));
      return;
    }
    setState(() {
      _tabActual = idx;
      _mostrarMenuCentral = false;
    });
    if (idx == 5 || idx == 9 || idx == 12) {
      final modoFarmacia = idx != 9;
      _cargarOVsPendientes();
      // No se recarga si el operador ya tiene una orden de este módulo en curso (no perder lo pickeado)
      if (_lineasOvFarmacia.isEmpty || _moduloPickingDeOrden(_ovCabeceraActiva ?? const {}) != idx) {
        if (_lineasOvFarmacia.isNotEmpty) {
          setState(() {
            _lineasOvFarmacia = [];
            _ovCabeceraActiva = null;
            _otEstado = null;
            _txtBuscarOvPicking.clear();
          });
        }
        _cargarOvAsignadaAutomaticamente(modoFarmacia: modoFarmacia);
      } else {
        _cargarEstadoOt();
      }
    } else if (idx == 8) {
      _cargarOVsPendientes();
    } else if (idx == 6) {
      _cargarUbicacionesVacias();
    } else if (idx == 15) {
      _cargarOcupacion();
    } else if (idx == 16) {
      _cargarInvgen();
    } else if (idx == 17) {
      _cargarAql();
    } else if (idx == 18 || idx == 19) {
      final pre = idx == 18 ? 'pe' : 'cc';
      if (pre != _invPre) {
        setState(() {
          _invPre = pre;
          _peEvento = null;
          _peTareas = [];
          _peTarea = null;
        });
      }
      _cargarPeru();
    } else if (idx == 10) {
      _cargarTrasladosCcp();
    } else if (idx == 13) {
      _cargarCargasCamion();
    } else if (idx == 14) {
      _cargarDespachos();
    } else if (idx == 1) {
      _cargarMisAlmacenamientos();
    } else if (idx == 3) {
      _verificarPermisoDepurar();
    }
  }

  /// "Mesa 3", "MESA-3", "3" -> "MESA 3" (null si no es una mesa válida)
  String? _normalizarMesa(String raw) {
    if (raw.toUpperCase().contains('FARMA')) return 'MESA FARMACIA';
    final m = RegExp(r'(\d{1,2})').firstMatch(raw.toUpperCase());
    if (m == null) return null;
    final n = int.parse(m.group(1)!);
    if (n < 1 || n > 20) return null;
    return 'MESA $n';
  }

  /// Pide la mesa: botones 1..6 o escanear el QR de la mesa.
  Future<String?> _pedirMesaPacking({required String titulo, String? subtitulo}) async {
    final eleccion = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.bold)),
        content: SizedBox(width: double.maxFinite, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (subtitulo != null) Text(subtitulo, style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 12),
          SizedBox(
            height: 46,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, '__SCAN__'),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('ESCANEAR QR DE LA MESA'),
            ),
          ),
          const SizedBox(height: 12),
          const Text('o elija la mesa:', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: List.generate(_TerminalRfScreenState._cantidadMesasPacking, (i) => SizedBox(
            width: 76, height: 52,
            child: OutlinedButton(
              onPressed: () => Navigator.pop(ctx, 'MESA ${i + 1}'),
              child: Text('${i + 1}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            ),
          ))),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCELAR'))],
      ),
    );
    if (eleccion == null) return null;
    if (eleccion != '__SCAN__') return eleccion;
    final ctrl = TextEditingController();
    await _escanearParaCampo(ctrl, 'Escanear QR de la mesa');
    final mesa = _normalizarMesa(ctrl.text);
    if (mesa == null) {
      if (ctrl.text.trim().isNotEmpty) _notificar('El código "${ctrl.text}" no es una mesa de packing.', color: Colors.red);
      return null;
    }
    return mesa;
  }

  /// Usuario que se informa a las funciones del servidor (queda en kardex y auditoría).
  String _usuarioRf() => (usuarioActivo?['usuario'] ?? 'APP_RF').toString();

  String _nombreModuloActual() {
    const nombres = {0: 'RECEPCION', 1: 'ALMACENAMIENTO', 2: 'REABASTECIMIENTO', 3: 'STOCK_CONTEO', 4: 'MAESTRA',
                     5: 'PICKING_FARMACIA', 6: 'VACIAS', 7: 'CICLICO_SKU', 8: 'PACKING', 9: 'PICKING', 10: 'TRASLADOS_CCP',
                     11: 'CONSULTA_STOCK', 12: 'PICKING_OT', 13: 'CARGA_CAMION', 14: 'DESPACHO_EXPORT', 15: 'OCUPACION', 16: 'INVENTARIO_GENERAL', 17: 'CALIDAD_AQL', 18: 'INVENTARIO_PERU', 19: 'INVENTARIO_CCP'};
    return _mostrarMenuCentral ? 'MENU' : (nombres[_tabActual] ?? 'MODULO_$_tabActual');
  }

  String _mensajeError(Object e) {
    final m = e is PostgrestException ? e.message : e.toString();
    // La sesión del turno venció (o el supervisor la cerró): volver a pedir la contraseña
    if (m.contains('SESION_EXPIRADA') && !_saliendoPorSesion) {
      _saliendoPorSesion = true;
      Future.delayed(const Duration(milliseconds: 1500), () {
        usuarioActivo = null;
        if (mounted) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginScreenLudipek()));
        }
      });
      return 'Su sesión venció. Vuelva a ingresar su usuario y contraseña.';
    }
    if (esErrorDeConexion(e)) {
      registrarErrorApp(_nombreModuloActual(), m);
      return 'Sin conexión con el servidor (se cortó la señal WiFi o internet). '
          'Revise la señal y vuelva a intentar.';
    }
    if (!m.startsWith('WMS:')) {
      registrarErrorApp(_nombreModuloActual(), m);
    }
    return m.replaceFirst(RegExp(r'^WMS:\s*'), '');
  }

  void _notificar(String texto, {Color color = const Color(0xFF0F172A)}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(texto, style: const TextStyle(fontWeight: FontWeight.w600)),
        backgroundColor: color,
        duration: const Duration(seconds: 3),
      ),
    );
  }
}
