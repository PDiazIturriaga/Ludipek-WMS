// ignore_for_file: invalid_use_of_protected_member
// Ubicaciones vacías.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfUbicacionesVacias on _TerminalRfScreenState {
  Future _cargarUbicacionesVacias() async {
    // Lo ya marcado NO se borra al recargar (solo se quita lo que dejó de estar vacío)
    setState(() => _cargandoVacias = true);
    try {
      // 1. Traer las ubicaciones maestras de la bodega activa
      final resMaestra = await leerTodoPaginado((d, h) => supabase
          .from('bodega_ubicaciones')
          .select('codigo_ubicacion')
          .eq('bodega', bodegaActiva)
          .order('codigo_ubicacion')
          .range(d, h));

      final Set todas = {};
      for (final fila in (resMaestra as List)) {
        final cod = (fila['codigo_ubicacion'] ?? '').toString().toUpperCase().trim();
        if (cod.isNotEmpty) {
          todas.add(cod);
        }
      }

      // 2. Traer las ubicaciones actualmente ocupadas en inventario oficial
      final resOcupadas = await leerTodoPaginado((d, h) => supabase
          .from('bodega_inventario_ubicacion')
          .select('id, codigo_ubicacion, bodega')
          .order('id')
          .range(d, h));

      final Set ocupadasEnInventario = {};
      for (final fila in (resOcupadas as List)) {
        final cod = (fila['codigo_ubicacion'] ?? '').toString().toUpperCase().trim();
        if (cod.isNotEmpty && _perteneceABodegaActiva(fila as Map)) {
          ocupadasEnInventario.add(cod);
        }
      }

      // 3. Revisar las ubicaciones marcadas como ocupadas sin inventario aún (ALERTA_VACIA_OCUPADA)
      final Map ocupadasPendientesMap = {};
      try {
        // Todas las alertas (antes solo las últimas 400: las más antiguas volvían a aparecer como vacías)
        final resAlertas = await leerTodoPaginado((d, h) => supabase
            .from('historial_movimientos')
            .select('id, ubicacion_destino, sku, lote, bodega')
            .eq('tipo_movimiento', 'ALERTA_VACIA_OCUPADA')
            .order('id', ascending: false)
            .range(d, h));

        for (final rawA in (resAlertas as List)) {
          final a = rawA as Map;
          if (!_perteneceABodegaActiva(a)) continue;
          final ubiAlerta = (a['ubicacion_destino'] ?? '').toString().toUpperCase().trim();
          if (ubiAlerta.isEmpty) continue;

          // Si ya fue ingresada al inventario oficial, eliminamos la alerta temporal automáticamente
          if (ocupadasEnInventario.contains(ubiAlerta)) {
            if (a['id'] != null) {
              try {
                await supabase.from('historial_movimientos').delete().eq('id', a['id']);
              } catch (_) {}
            }
            continue;
          }

          if (!ocupadasPendientesMap.containsKey(ubiAlerta)) {
            final detSku = (a['sku'] ?? '').toString().trim();
            final detLote = (a['lote'] ?? '').toString().trim();
            String detalleMostrar = detLote.isNotEmpty && detLote != 'S/L'
                ? detLote
                : (detSku != 'REVISION-FISICA' ? detSku : 'Ocupada (Pendiente de inventariar)');
            ocupadasPendientesMap[ubiAlerta] = detalleMostrar;
          }
        }
      } catch (_) {}

      final Set todasExcluidas = {
        ...ocupadasEnInventario,
        ...ocupadasPendientesMap.keys,
      };

      // Las ubicaciones de picking (nivel 01 y FARMACIA) no son espacio para pallets: no se auditan
      // como vacías; quedan solo como dato.
      final sinStock = todas.difference(todasExcluidas);
      final List vacias = sinStock.where((u) => !_esUbicacionPicking(u.toString())).toList();
      _vaciasPickingSinStock = sinStock.length - vacias.length;
      vacias.sort();

      if (mounted) {
        setState(() {
          _ubicacionesVacias = vacias;
          _vaciasOcupadasDetalle = ocupadasPendientesMap;
          final setVacias = vacias.map((e) => e.toString()).toSet();
          _vaciasVerificadas.removeWhere((u) => !setVacias.contains(u.toString()));
          // las marcadas "ocupada" quedan registradas como alerta: siguen en su lista
          _vaciasConHallazgoRojo.removeWhere((u) => !ocupadasPendientesMap.containsKey(u));
          final pasillos = vacias.map((u) => u.toString().split('-').first).toSet();
          if (_pasilloFiltro != 'TODOS' && !pasillos.contains(_pasilloFiltro)) _pasilloFiltro = 'TODOS';
        });
      }
    } catch (e) {
      _notificar('Error al cargar vacías ($bodegaActiva): $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _cargandoVacias = false);
    }
  }

  /// Pide un motivo OBLIGATORIO (lista + detalle). "Otro" exige detalle. Con [pideCantidad] agrega
  /// la cantidad contada. Devuelve "MOTIVO · detalle" o null si se canceló.
  Future<String?> _pedirMotivoHallazgo({
    required String titulo,
    required String ayuda,
    required List<String> motivos,
    String etiquetaDetalle = 'Detalle (SKU, LPN, cantidad…)',
    bool detalleObligatorio = false,
    bool pideCantidad = false,
    String textoBoton = 'GUARDAR',
  }) async {
    String? motivo;
    final txtDetalle = TextEditingController();
    final txtCantidad = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: Text(titulo, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ayuda, style: const TextStyle(fontSize: 12, color: Color(0xFF334155))),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: motivo, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Motivo *', border: OutlineInputBorder()),
            items: motivos.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
            onChanged: (v) => setD(() => motivo = v),
          ),
          if (pideCantidad) ...[
            const SizedBox(height: 10),
            TextField(controller: txtCantidad, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Cantidad contada (UN)', border: OutlineInputBorder())),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: txtDetalle,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [UpperCaseTextFormatter()],
            maxLines: 2,
            decoration: InputDecoration(
              labelText: (detalleObligatorio || motivo == 'Otro') ? '$etiquetaDetalle *' : etiquetaDetalle,
              border: const OutlineInputBorder()),
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('CANCELAR', style: TextStyle(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            onPressed: motivo == null ? null : () {
              final det = txtDetalle.text.trim().toUpperCase();
              if ((detalleObligatorio || motivo == 'Otro') && det.length < 3) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                    content: Text('Escriba el detalle de lo que encontró.'), backgroundColor: Colors.orange));
                return;
              }
              final cant = txtCantidad.text.trim();
              final partes = <String>[
                motivo!.toUpperCase(),
                if (cant.isNotEmpty) 'CONTADO $cant UN',
                if (det.isNotEmpty) det,
              ];
              Navigator.of(ctx).pop(partes.join(' · '));
            },
            child: Text(textoBoton),
          ),
        ],
      )),
    );
    return res;
  }

  Future _marcarHallazgoRojoSinDuplicar(String ubicacion) async {
    final confirmar = await _pedirMotivoHallazgo(
      titulo: 'Ubicación $ubicacion ocupada',
      ayuda: 'Indique por qué está ocupada. La posición se oculta del listado de vacías hasta que se ingrese el producto al inventario.',
      motivos: const ['Pallet sin registrar en el sistema', 'Producto suelto / cajas sin LPN', 'Pallet de otra ubicación',
                      'Producto de picking sin registrar', 'Producto dañado o merma', 'Otro'],
      etiquetaDetalle: 'Qué hay (SKU, LPN, cantidad)',
      textoBoton: 'GUARDAR Y OCULTAR DE VACÍAS',
    );

    if (confirmar == null) return;

    final String detalleIngresado = confirmar.toString().trim();
    final String notaFinal = detalleIngresado;   // "MOTIVO · detalle" (motivo obligatorio)

    setState(() {
      _vaciasVerificadas.remove(ubicacion);
      _ubicacionesVacias.remove(ubicacion);
      _vaciasConHallazgoRojo.add(ubicacion);
      _vaciasOcupadasDetalle[ubicacion] = notaFinal;
    });

    final String fechaIso = DateTime.now().toUtc().toIso8601String();
    final String auditorStr = (usuarioActivo?['nombre_completo'] ?? usuarioActivo?['usuario'] ?? 'APP_RF').toString().toUpperCase();
    final String pasillo = ubicacion.contains('-') ? ubicacion.split('-').first : 'S/P';

    final payloadHist = {
      'bodega': bodegaActiva,
      'usuario': auditorStr,
      'tipo_movimiento': 'ALERTA_VACIA_OCUPADA',
      'lpn': 'SIN-REGISTRO',
      'sku': notaFinal.length > 40 ? notaFinal.substring(0, 40) : notaFinal,
      'lote': notaFinal,
      'ubicacion_origen': 'PENDIENTE_INVENTARIO',
      'ubicacion_destino': ubicacion,
      'cajas_afectadas': 0,
      'unidades_afectadas': 0,
      'fecha': fechaIso,
    };
    try {
      await supabase.from('historial_movimientos').insert(payloadHist);
    } catch (_) {
      try {
        final copiaSinBod = Map.from(payloadHist)..remove('bodega');
        await supabase.from('historial_movimientos').insert(copiaSinBod);
      } catch (_) {}
    }

    final payloadAudit = {
      'bodega': bodegaActiva,
      'lote_auditoria': 'OCUP-${DateFormat('yyyyMMdd-HHmmss').format(DateTime.now())}',
      'pasillo': pasillo,
      'codigo_ubicacion': ubicacion,
      'estado_sistema': 'VACIA',
      'resultado_auditoria': 'OCUPADA_SIN_REGISTRO ($notaFinal)',
      'auditor': auditorStr,
      'fecha': fechaIso,
    };
    try {
      await supabase.from('auditoria_ubicaciones_vacias').insert(payloadAudit);
    } catch (_) {
      try {
        final copiaSinBod = Map.from(payloadAudit)..remove('bodega');
        await supabase.from('auditoria_ubicaciones_vacias').insert(copiaSinBod);
      } catch (_) {}
    }

    _refrescarTareasConteo();
    _notificar(
      'Ubicación $ubicacion registrada como ocupada ($notaFinal). No volverá a aparecer en Vacías.',
      color: const Color(0xFFDC2626),
    );
  }

  Future _liberarUbicacionOcupadaManual(String ubicacion) async {
    try {
      await supabase
          .from('historial_movimientos')
          .delete()
          .eq('tipo_movimiento', 'ALERTA_VACIA_OCUPADA')
          .eq('ubicacion_destino', ubicacion);
    } catch (_) {}
    await _cargarUbicacionesVacias();
    _notificar('Ubicación $ubicacion devuelta al listado de vacías.', color: const Color(0xFF047857));
  }
}
