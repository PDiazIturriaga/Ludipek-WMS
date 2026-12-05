// ignore_for_file: invalid_use_of_protected_member
// Menú central y vistas de recepción, putaway, picking FEFO y consulta.
// Parte de main.dart: métodos de la pantalla principal (_TerminalRfScreenState) movidos tal cual.
// Los datos (campos) de este módulo siguen declarados en main.dart.
part of '../main.dart';

extension _RfVistas on _TerminalRfScreenState {
  Widget _construirMenuCentral() {
    // Tareas de conteo: se refrescan al volver al menú (como máximo cada 15 segundos)
    if (!esBodegaPeru(bodegaActiva) &&
        (_tareasConteoLeidas == null || DateTime.now().difference(_tareasConteoLeidas!).inSeconds > 15)) {
      _tareasConteoLeidas = DateTime.now();
      Future.microtask(_cargarMisTareasConteo);
    }
    final botones = [
      {'indice': 18, 'titulo': 'INVENTARIO PERÚ', 'subtitulo': 'Conteo ciego por ubicación: producto, lote y cajas', 'icono': Icons.inventory_rounded, 'color': const Color(0xFFB91C1C), 'fondo': const Color(0xFFFEE2E2)},
      {'indice': 19, 'titulo': 'INVENTARIO CONCEPCIÓN', 'subtitulo': 'Conteo ciego por zona de piso y mini rack', 'icono': Icons.inventory_rounded, 'color': const Color(0xFFB91C1C), 'fondo': const Color(0xFFFEE2E2)},
      if (_esBodegaConcepcion)
        {'indice': 10, 'titulo': 'RECIBIR TRASLADOS DE SANTIAGO', 'subtitulo': 'OT-CCP: escanear pallets, revisar y recibir', 'icono': Icons.local_shipping_rounded, 'color': const Color(0xFF0F766E), 'fondo': const Color(0xFFCCFBF1)},
      {'indice': 0, 'titulo': 'RECEPCIÓN EN ANDÉN', 'subtitulo': 'OC, Lectura GS1, Descuento Cajas y LPN', 'icono': Icons.inventory_2_rounded, 'color': const Color(0xFF1D4ED8), 'fondo': const Color(0xFFEFF6FF)},
      {'indice': 1, 'titulo': 'ALMACENAMIENTO', 'subtitulo': 'Paso 1: Escanear LPN -> Paso 2: Escanear Ubicación', 'icono': Icons.warehouse_rounded, 'color': const Color(0xFF047857), 'fondo': const Color(0xFFECFDF5)},
      {'indice': 2, 'titulo': 'MOVIMIENTO A PICKING (FEFO)', 'subtitulo': 'Sugerencia automática por fecha más próxima a vencer', 'icono': Icons.move_down_rounded, 'color': const Color(0xFF0D9488), 'fondo': const Color(0xFFF0FDFA)},
      {'indice': 11, 'titulo': 'CONSULTA DE STOCK', 'subtitulo': '¿Queda stock? Escanee el producto y vea dónde está', 'icono': Icons.manage_search_rounded, 'color': const Color(0xFF7C3AED), 'fondo': const Color(0xFFF5F3FF)},
      {'indice': 3, 'titulo': 'STOCK Y CONTEO CÍCLICO', 'subtitulo': 'Consulta Rayos-X y toma de inventario en piso', 'icono': Icons.fact_check_rounded, 'color': const Color(0xFF4338CA), 'fondo': const Color(0xFFEEF2FF)},
      {'indice': 4, 'titulo': 'MAESTRA DE PRODUCTOS', 'subtitulo': 'Enrolamiento de SKU, EAN y múltiplos de caja', 'icono': Icons.list_alt_rounded, 'color': const Color(0xFFB45309), 'fondo': const Color(0xFFFFFBEB)},
      {'indice': 9, 'titulo': 'PICKING ESTÁNDAR (OV NORMAL)', 'subtitulo': 'Escribir OV y preparar siguiendo la ruta (H-01-01 en adelante)', 'icono': Icons.shopping_cart_checkout_rounded, 'color': const Color(0xFF0284C7), 'fondo': const Color(0xFFE0F2FE)},
      {'indice': 5, 'titulo': 'PICKING FARMACIA (FA)', 'subtitulo': 'Preparación de pedidos -FA (escaneo y lote)', 'icono': Icons.medical_services_rounded, 'color': const Color(0xFFE11D48), 'fondo': const Color(0xFFFFE4E6)},
      if (!_esBodegaConcepcion)
        {'indice': 12, 'titulo': 'PICKING OT (TRASLADOS)', 'subtitulo': 'OT a Concepción: foto de la fecha y pallets LPN', 'icono': Icons.move_up_rounded, 'color': const Color(0xFF6D28D9), 'fondo': const Color(0xFFF5F3FF)},
      {'indice': 13, 'titulo': 'CARGA DE CAMIÓN', 'subtitulo': 'Patente, OT/OV y pallets o bultos 1/10, 2/10...', 'icono': Icons.local_shipping_outlined, 'color': const Color(0xFF0E7490), 'fondo': const Color(0xFFECFEFF)},
      {'indice': 14, 'titulo': 'DESPACHO EXPORTACIÓN', 'subtitulo': 'Escanear LPN (ej. Perú): cajas, displays, lote y fecha', 'icono': Icons.flight_takeoff_rounded, 'color': const Color(0xFFBE185D), 'fondo': const Color(0xFFFDF2F8)},
      {'indice': 8, 'titulo': 'AUDITORÍA PACKING Y LPN', 'subtitulo': 'Revisar Unidades/Lote/Venc y consolidar dentro de un LPN', 'icono': Icons.inventory_rounded, 'color': const Color(0xFF0F766E), 'fondo': const Color(0xFFF0FDFA)},
      {'indice': 7, 'titulo': 'CÍCLICO DIRIGIDO POR SKU', 'subtitulo': 'Auditar todas las ubicaciones de un SKU (1 click OK / 2 click Incidencia)', 'icono': Icons.track_changes_rounded, 'color': const Color(0xFF6D28D9), 'fondo': const Color(0xFFF5F3FF)},
      {'indice': 6, 'titulo': 'UBICACIONES VACÍAS', 'subtitulo': 'Auditoría de espacios libres y registro de hallazgos', 'icono': Icons.check_box_outline_blank_rounded, 'color': const Color(0xFF64748B), 'fondo': const Color(0xFFF1F5F9)},
      {'indice': 16, 'titulo': 'INVENTARIO GENERAL', 'subtitulo': 'Conteo total de su pasillo asignado (altura y picking)', 'icono': Icons.inventory_rounded, 'color': const Color(0xFF4338CA), 'fondo': const Color(0xFFE0E7FF)},
      {'indice': 17, 'titulo': 'AUDITORÍA DE CALIDAD AQL', 'subtitulo': 'Military Standard sobre stock en rack: sorteo, origen y muestra', 'icono': Icons.fact_check_rounded, 'color': const Color(0xFFEA580C), 'fondo': const Color(0xFFFFEDD5)},
      {'indice': 15, 'titulo': 'OCUPACIÓN DE BODEGA', 'subtitulo': '% de uso por ubicación y marca + pallets en piso (PIA, CD2)', 'icono': Icons.stacked_bar_chart_rounded, 'color': const Color(0xFF1E40AF), 'fondo': const Color(0xFFDBEAFE)},
    ];

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 100),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(12)),
                child: Row(
                  children: const [
                    Icon(Icons.touch_app_rounded, color: Colors.white, size: 26),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('SELECCIONE MÓDULO OPERATIVO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                          Text('Toque una operación para comenzar a trabajar', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (_hayVersionNueva)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFDC2626))),
                  child: const Text('HAY UNA VERSIÓN NUEVA DE LA APP. Termine lo que está haciendo, cierre esta pestaña y vuelva a abrir el enlace.',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF991B1B))),
                ),
              if (_tarjetaTrabajoEnCurso() != null) _tarjetaTrabajoEnCurso()!,
              if (_misTareasConteo.isNotEmpty) _tarjetaMisTareasConteo(),
              if (!botones.any((b) => _tienePermisoModulo(b['indice'] as int)))
                const _TarjetaMovil(
                  child: Text('Su usuario todavía no tiene módulos liberados. Pida acceso al administrador (Admin › Usuarios en el PC).',
                      style: TextStyle(color: Color(0xFF475569))),
                ),
              ...botones.where((b) => _tienePermisoModulo(b['indice'] as int)).map((b) {
                final int idx = b['indice'] as int;
                final Color colorPrincipal = b['color'] as Color;
                final Color colorFondo = b['fondo'] as Color;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _abrirModulo(idx),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white, borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: colorPrincipal.withOpacity(0.35), width: 1.8),
                        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, 3))],
                      ),
                      child: Row(
                        children: [
                          Container(width: 62, height: 62, decoration: BoxDecoration(color: colorFondo, borderRadius: BorderRadius.circular(14)), child: Icon(b['icono'] as IconData, color: colorPrincipal, size: 34)),
                          const SizedBox(width: 16),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(b['titulo'] as String, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: colorPrincipal)), const SizedBox(height: 4), Text(b['subtitulo'] as String, style: const TextStyle(fontSize: 12, color: Color(0xFF475569)))])),
                          Icon(Icons.arrow_forward_ios_rounded, color: colorPrincipal, size: 20),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _construirVistaRecepcion() {
    final totalUnidPallet = _palletEnConstruccion.fold<int>(0, (sum, item) => sum + (item['unidades_totales'] as int));
    final totalCajasPallet = _palletEnConstruccion.fold<int>(0, (sum, item) => sum + (item['cajas'] as int));
    final skuActual = _txtSkuDirecto.text.trim().toUpperCase();
    final cajasRecBd = _cajasRecibidasBdPorSku[skuActual] ?? 0;

    // ---------------- PANTALLA 1: OC Y CONTENEDOR ----------------
    Widget pantallaDocumento() {
      final contSel = _txtContenedorManual.text.trim().toUpperCase();
      return _TarjetaMovil(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('1. ¿QUÉ ESTÁ RECIBIENDO?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)), IconButton(icon: const Icon(Icons.sync, size: 20), onPressed: _cargarAsnsActivos)]),
            DropdownButtonFormField<String>(
              value: _asnSeleccionadoKey, isExpanded: true,
              decoration: const InputDecoration(labelText: 'Orden de compra (OC)'),
              items: [
                const DropdownMenuItem(value: 'SIN_ASN', child: Text('RECEPCIÓN LIBRE (SIN OC)', overflow: TextOverflow.ellipsis)),
                ..._asnsCabecera.map((r) => DropdownMenuItem(value: r['id'].toString(), child: Text('${r['codigo_asn']} | ${r['proveedor']} | OC: ${r['numero_oc'] ?? ''}', overflow: TextOverflow.ellipsis))),
              ],
              onChanged: _seleccionarAsn,
            ),
            const SizedBox(height: 6),
            Text(_resumenAsn, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
            if (_asnActualId != null) ...[
              const SizedBox(height: 10),
              Row(children: [
                const Expanded(child: Text('Contenedor que está recibiendo', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                if (_cargandoContenedoresOc) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              ]),
              const SizedBox(height: 6),
              if (_contenedoresOc.isEmpty && !_cargandoContenedoresOc)
                const Text('La OC no tiene packing list por contenedor. Escriba el N° de contenedor o, si no lo tiene, el N° de guía (obligatorio).', style: TextStyle(fontSize: 11, color: Color(0xFFB45309), fontWeight: FontWeight.w600)),
              ..._contenedoresOc.map((c) {
                final nombre = (c['contenedor'] ?? '').toString();
                final estado = (c['estado'] ?? '').toString();
                final elegido = nombre == contSel;
                final unPl = (c['unidades_pl'] as num?)?.toInt();
                final unRec = (c['unidades_recibidas'] as num?)?.toInt() ?? 0;
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: elegido ? const Color(0xFFEFF6FF) : null,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: elegido ? const Color(0xFF1D4ED8) : const Color(0xFFE2E8F0), width: elegido ? 2 : 1),
                  ),
                  child: ListTile(
                    dense: true,
                    onTap: () => setState(() => _txtContenedorManual.text = nombre),
                    leading: Icon(elegido ? Icons.radio_button_checked : Icons.radio_button_off, color: const Color(0xFF1D4ED8)),
                    title: Text(nombre, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    subtitle: Text('${unPl != null ? 'PL: $unPl UN' : 'Sin PL'}${unRec > 0 ? ' · recibido: $unRec UN' : ''}${c['cita'] != null ? ' · cita ${c['cita']}' : ''}', style: const TextStyle(fontSize: 11)),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: _colorEstadoContenedor(estado).withOpacity(0.12), borderRadius: BorderRadius.circular(4)),
                      child: Text(_textoEstadoContenedor(estado), style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: _colorEstadoContenedor(estado))),
                    ),
                  ),
                );
              }),
              const SizedBox(height: 4),
            ],
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _txtContenedorManual,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [UpperCaseTextFormatter()],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: _asnActualId != null && _contenedoresOc.isNotEmpty
                          ? 'Otro contenedor o guía (escribir)'
                          : 'N° Contenedor / Guía (obligatorio)',
                      prefixIcon: const Icon(Icons.directions_boat_filled_outlined, color: Color(0xFF1D4ED8)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 1,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                    decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFBFDBFE))),
                    child: Column(
                      children: [
                        const Text('FECHA RECEPCIÓN', style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A))),
                        Text(DateFormat('dd-MM-yyyy').format(DateTime.now()), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            _botonesNavRecepcion(siguiente: () => _irPasoRecepcion(2), textoSiguiente: 'SIGUIENTE: ESCANEAR LPN'),
            const SizedBox(height: 10),
            _botonFinalizarRecepcion(),
          ],
        ),
      );
    }

    // ---------------- PANTALLA 2: LPN ----------------
    Widget pantallaLpn() {
      return _TarjetaMovil(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('2. ESCANEE LA ETIQUETA LPN DEL PALLET', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 4),
            const Text('Si el pallet no tiene etiqueta pre-impresa, deje el campo vacío y el WMS genera el LPN.', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 56,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white),
                onPressed: () => _abrirEscanerCodigoEnVivo(modo: 'SOLO_LPN'),
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 24),
                label: const Text('ESCANEAR LPN', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _txtLpnManual,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [UpperCaseTextFormatter()],
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _siguienteDesdeLpn(),
              decoration: const InputDecoration(labelText: 'LPN pre-impreso (vacío = automático)', prefixIcon: Icon(Icons.qr_code_2_rounded)),
            ),
            if (_estadoGs1.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_estadoGs1, style: TextStyle(fontSize: 11, color: _colorEstadoGs1))),
            _botonesNavRecepcion(
              atras: () => _irPasoRecepcion(1), textoAtras: 'OC',
              siguiente: _siguienteDesdeLpn,
              textoSiguiente: _txtLpnManual.text.trim().isEmpty ? 'SIGUIENTE (LPN AUTOMÁTICO)' : 'SIGUIENTE: PRODUCTOS',
            ),
            const SizedBox(height: 10),
            _botonFinalizarRecepcion(),
          ],
        ),
      );
    }

    // ---------------- PANTALLA 3: PRODUCTOS (cantidades, lote, vencimiento, QA) ----------------
    Widget pantallaProductos() {
      return _TarjetaMovil(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('3. PRODUCTO, CANTIDAD Y LOTE', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: ElevatedButton.icon(style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white, minimumSize: const Size(0, 44)), onPressed: _capturarEtiquetaCompletaVisionIA, icon: const Icon(Icons.camera_alt_outlined, size: 18), label: const Text('CAPTURAR ETIQUETA (IA)', style: TextStyle(fontSize: 12)))),
                const SizedBox(width: 6),
                ElevatedButton.icon(style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white, minimumSize: const Size(0, 44)), onPressed: () => _abrirEscanerCodigoEnVivo(modo: 'CODIGO_QR_BARRAS'), icon: const Icon(Icons.qr_code_2_rounded, size: 18), label: const Text('Escanear QR')),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: TextField(controller: _txtScanGs1, textCapitalization: TextCapitalization.characters, inputFormatters: [UpperCaseTextFormatter()], onSubmitted: (_) => _procesarPistoleoGs1OEan(), decoration: const InputDecoration(labelText: 'Escanear Código GS1-128, QR, EAN o SKU', prefixIcon: Icon(Icons.barcode_reader)))),
                const SizedBox(width: 6),
                ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white, minimumSize: const Size(0, 44)), onPressed: _procesarPistoleoGs1OEan, child: const Text('Validar')),
              ],
            ),
            const SizedBox(height: 6),
            Text(_estadoGs1, style: TextStyle(fontSize: 11, color: _colorEstadoGs1)),
            const SizedBox(height: 8),
            TextField(
              controller: _txtSkuDirecto, textCapitalization: TextCapitalization.characters, inputFormatters: [UpperCaseTextFormatter()],
              onChanged: _onChangedBusquedaSkuRecepcion, onSubmitted: (_) => _sincronizarSkuConMaestra(fijarSkuEnCampo: true),
              decoration: InputDecoration(
                labelText: 'SKU (Escriba últimos 3-4 dígitos ej: 8217 o escanee)', prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _txtSkuDirecto.text.isNotEmpty ? IconButton(icon: const Icon(Icons.clear, size: 18), onPressed: _limpiarFormularioRecepcion) : null,
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: _colorBordeSku, width: 1.8)),
              ),
            ),
            _construirListaSugerenciasSku(_sugerenciasSkuRecepcion, esRecepcion: true),
            const SizedBox(height: 8),
            Container(
              width: double.infinity, padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFBFDBFE))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_infoSkuTitulo, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  const SizedBox(height: 2),
                  Text(_infoSkuSub, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                  if (_asnActualId != null && _cajasEsperadasSkuActual > 0)
                    Padding(padding: const EdgeInsets.only(top: 4), child: Text('ASN Esperado: $_cajasEsperadasSkuActual Cj | Ya Recibidas: $cajasRecBd Cj | Saldo Vivo: ${_txtCajasTotalesASN.text} Cj', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF1D4ED8)))),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: TextField(controller: _txtCajasTotalesASN, readOnly: true, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w900, color: (int.tryParse(_txtCajasTotalesASN.text) ?? 0) < 0 ? const Color(0xFFDC2626) : const Color(0xFF1E3A8A)), decoration: const InputDecoration(labelText: 'Saldo ASN (Cj)', filled: true, fillColor: Color(0xFFEFF6FF)))),
                const SizedBox(width: 6),
                Expanded(child: TextField(controller: _txtCantAIngresar, keyboardType: TextInputType.number, textAlign: TextAlign.center, onChanged: (_) => _recalcularUnidadesEnVivo(), decoration: const InputDecoration(labelText: 'Cant. Agregar'))),
                const SizedBox(width: 6),
                Expanded(child: TextField(controller: _txtMultiplo, keyboardType: TextInputType.number, textAlign: TextAlign.center, onChanged: (_) => _recalcularUnidadesEnVivo(), decoration: const InputDecoration(labelText: 'Múltiplo (UN/Cj)'))),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _txtLote, textCapitalization: TextCapitalization.characters, inputFormatters: [UpperCaseTextFormatter()],
                    decoration: InputDecoration(
                      labelText: 'Lote (MAYÚSCULA)',
                      suffixIcon: _opcionesLote.isNotEmpty ? PopupMenuButton<String>(icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF1D4ED8)), onSelected: (val) => setState(() => _txtLote.text = val), itemBuilder: (_) => _opcionesLote.map((e) => PopupMenuItem(value: e, child: Text(e))).toList()) : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _txtVencimiento, keyboardType: TextInputType.number, inputFormatters: [FechaInputFormatter()],
                    decoration: InputDecoration(
                      labelText: 'Venc. (DD/MM/YYYY)', hintText: 'DD/MM/YYYY',
                      suffixIcon: _opcionesVencimiento.isNotEmpty ? PopupMenuButton<String>(icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF1D4ED8)), onSelected: (val) => setState(() => _txtVencimiento.text = val), itemBuilder: (_) => _opcionesVencimiento.map((e) => PopupMenuItem(value: e, child: Text(e))).toList()) : null,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 20),
            const Text('INSPECCIÓN DE CALIDAD (QA)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _estadoCalidad,
              decoration: const InputDecoration(labelText: 'Dictamen Control Calidad (QA)'),
              items: const [
                DropdownMenuItem(value: 'LIBERADO', child: Text('LIBERADO (CONFORME)')),
                DropdownMenuItem(value: 'CUARENTENA', child: Text('CUARENTENA (RETENIDO QA)')),
                DropdownMenuItem(value: 'RECHAZADO', child: Text('RECHAZADO (MERMA / DAÑO)')),
              ],
              onChanged: (v) => setState(() => _estadoCalidad = v ?? 'LIBERADO'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _embalajeOk,
              onChanged: (v) => setState(() => _embalajeOk = v ?? true),
              title: const Text('Embalaje íntegro y rotulado conforme', style: TextStyle(fontSize: 13)),
            ),
            Text(_calculoEnVivo, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF047857))),
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, height: 46, child: ElevatedButton.icon(style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white), onPressed: _agregarLineaAlPallet, icon: const Icon(Icons.add_box_outlined), label: const Text('AGREGAR LÍNEA AL PALLET'))),
            if (_palletEnConstruccion.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('En el pallet: ${_palletEnConstruccion.length} línea(s) · $totalCajasPallet bultos · $totalUnidPallet UN', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF047857))),
              ),
            _botonesNavRecepcion(
              atras: () => _irPasoRecepcion(2), textoAtras: 'LPN',
              siguiente: _palletEnConstruccion.isEmpty ? null : () => _irPasoRecepcion(4),
              textoSiguiente: 'REVISAR Y CERRAR PALLET (${_palletEnConstruccion.length})',
              iconoSiguiente: Icons.inventory_2_outlined,
            ),
          ],
        ),
      );
    }

    // ---------------- PANTALLA 4: CERRAR PALLET ----------------
    Widget pantallaCerrar() {
      return _TarjetaMovil(
        borderColor: const Color(0xFFA7F3D0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('4. REVISAR Y CERRAR EL PALLET', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 4),
            Text('Pallet en armado: ${_palletEnConstruccion.length} líneas | $totalCajasPallet Bultos | $totalUnidPallet UN', style: const TextStyle(fontSize: 12, color: Color(0xFF475569), fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            ..._palletEnConstruccion.asMap().entries.map((entry) {
              final idx = entry.key;
              final item = entry.value;
              return Container(
                margin: const EdgeInsets.only(bottom: 6), padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFE2E8F0))),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${item['sku']} | ${item['unidades_totales']} UN (${item['cajas']} Bultos x${item['multiplo_aplicado']})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          Text('Lote: ${item['lote']} | Venc: ${item['fecha_vencimiento_cl'] ?? 'S/F'}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                        ],
                      ),
                    ),
                    IconButton(icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)), onPressed: () { setState(() { _palletEnConstruccion.removeAt(idx); _actualizarSaldoCajasAsnEnVivo(); if (_palletEnConstruccion.isEmpty) _pasoRecepcion = 3; }); }),
                  ],
                ),
              );
            }),
            const SizedBox(height: 6),
            SizedBox(width: double.infinity, height: 52, child: ElevatedButton.icon(style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF047857), foregroundColor: Colors.white), onPressed: (_palletEnConstruccion.isEmpty || _guardandoPallet) ? null : _confirmarYCerrarPallet, icon: const Icon(Icons.verified_outlined), label: Text(_guardandoPallet ? 'GUARDANDO PALLET...' : 'CERRAR PALLET Y EMITIR AVISO DE INGRESO'))),
            _botonesNavRecepcion(atras: () => _irPasoRecepcion(3), textoAtras: 'AGREGAR OTRA LÍNEA'),
          ],
        ),
      );
    }

    final Widget pantalla;
    switch (_pasoRecepcion) {
      case 2:
        pantalla = pantallaLpn();
        break;
      case 3:
        pantalla = pantallaProductos();
        break;
      case 4:
        pantalla = pantallaCerrar();
        break;
      default:
        pantalla = pantallaDocumento();
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _indicadorPasosRecepcion(),
        if (_pasoRecepcion > 1) _resumenRecepcionActual(),
        pantalla,
      ],
    );
  }

  Widget _construirVistaPutaway() {
    final totalCajasLpn = _lineasLpnAlmacenamiento.fold<int>(0, (s, i) => s + ((i['cajas'] as int?) ?? 0));
    final totalUnidLpn = _lineasLpnAlmacenamiento.fold<int>(0, (s, i) => s + ((i['unidades_totales'] as int?) ?? 0));
    final lpnActual = _txtPutLpn.text.trim().toUpperCase();

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        // INDICADOR DE PASOS (PANTALLA 1 VS PANTALLA 2)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: _pasoAlmacenamiento == 1 ? const Color(0xFF10B981) : const Color(0xFF334155),
                child: const Text('1', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
              ),
              const SizedBox(width: 6),
              Text(
                '1. Escanear LPN',
                style: TextStyle(
                  color: _pasoAlmacenamiento == 1 ? Colors.white : const Color(0xFF94A3B8),
                  fontWeight: _pasoAlmacenamiento == 1 ? FontWeight.bold : FontWeight.normal,
                  fontSize: 12,
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10),
                child: Icon(Icons.arrow_forward_rounded, color: Color(0xFF64748B), size: 18),
              ),
              CircleAvatar(
                radius: 14,
                backgroundColor: _pasoAlmacenamiento == 2 ? const Color(0xFF10B981) : const Color(0xFF334155),
                child: const Text('2', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '2. Escanear Ubicación',
                  style: TextStyle(
                    color: _pasoAlmacenamiento == 2 ? Colors.white : const Color(0xFF94A3B8),
                    fontWeight: _pasoAlmacenamiento == 2 ? FontWeight.bold : FontWeight.normal,
                    fontSize: 12,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),

        if (_pasoAlmacenamiento == 1)
          _TarjetaMovil(
            borderColor: const Color(0xFF93C5FD),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: const [
                    Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF1D4ED8), size: 24),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'PANTALLA 1: ESCANEAR LPN A ALMACENAR',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF1E3A8A)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Para evitar errores operativos, primero escanee o digite el LPN del pallet. Una vez validado su contenido, se habilitará la pantalla de Ubicación.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _txtPutLpn,
                  autofocus: true,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [UpperCaseTextFormatter()],
                  onSubmitted: (_) => _validarLpnParaAlmacenamiento(),
                  decoration: InputDecoration(
                    labelText: 'Escanear o Digitar LPN / SSCC',
                    prefixIcon: const Icon(Icons.qr_code_2_rounded),
                    suffixIcon: IconButton(
                      tooltip: 'Escanear LPN con Cámara',
                      icon: const Icon(Icons.camera_alt_rounded, color: Color(0xFF1D4ED8)),
                      onPressed: _escanearLpnAlmacenamiento,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1D4ED8),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _validandoLpnAlmacenamiento ? null : _validarLpnParaAlmacenamiento,
                    icon: _validandoLpnAlmacenamiento
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.check_circle_outline_rounded),
                    label: Text(
                      _validandoLpnAlmacenamiento ? 'VALIDANDO LPN...' : 'VALIDAR LPN Y PASAR A UBICACIÓN',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          _TarjetaMovil(
            borderColor: const Color(0xFF6EE7B7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'PANTALLA 2: ESCANEAR UBICACIÓN DESTINO',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF065F46)),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _reiniciarPasoAlmacenamiento(mantenerUbicacion: false),
                      icon: const Icon(Icons.arrow_back_rounded, size: 16),
                      label: const Text('CAMBIAR LPN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'LPN VALIDADO: $lpnActual (Origen: $_origenLpnAlmacenamiento)',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF065F46)),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Contenido: ${_lineasLpnAlmacenamiento.length} línea(s) | $totalCajasLpn Cajas | $totalUnidLpn UN',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                      ),
                      const SizedBox(height: 6),
                      ..._lineasLpnAlmacenamiento.take(5).map((item) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              '• SKU: ${item['sku']} | ${item['cajas']} Cj (${item['unidades_totales']} UN) | Lote: ${item['lote']} | Venc: ${normalizarFechaSql(item['fecha_vencimiento_cl']?.toString()) ?? 'S/F'}',
                              style: const TextStyle(fontSize: 11, color: Color(0xFF334155)),
                            ),
                          )),
                    ],
                  ),
                ),
                if (_sugerenciasPutaway.isNotEmpty) ...[
                  const Text('UBICACIÓN SUGERIDA', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Color(0xFF065F46))),
                  const SizedBox(height: 4),
                  Text((_sugerenciasPutaway.first['motivo'] ?? '').toString(),
                      style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: _sugerenciasPutaway.map((sug) {
                    final u = (sug['ubicacion'] ?? '').toString();
                    final sel = _txtPutUbi.text.trim().toUpperCase() == u;
                    return ChoiceChip(
                      label: Text(u, style: TextStyle(fontWeight: FontWeight.w900, color: sel ? Colors.white : const Color(0xFF065F46))),
                      selected: sel,
                      selectedColor: const Color(0xFF047857),
                      tooltip: (sug['motivo'] ?? '').toString(),
                      onSelected: (_) => setState(() {
                        _txtPutUbi.text = u;
                        _validarUbicacionPutaway(u);
                      }),
                    );
                  }).toList()),
                  const SizedBox(height: 4),
                  const Text('Escanee la etiqueta de la ubicación para confirmar dónde lo dejó.',
                      style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: _txtPutUbi,
                  autofocus: true,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [UbicacionInputFormatter()],
                  onChanged: _validarUbicacionPutaway,
                  decoration: InputDecoration(
                    labelText: 'Escanear o Digitar Ubicación Destino (Ej: C-01-01)',
                    prefixIcon: const Icon(Icons.location_on_outlined),
                    suffixIcon: IconButton(
                      tooltip: 'Escanear Ubicación',
                      icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF047857)),
                      onPressed: () => _escanearUbicacion(_txtPutUbi, true),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: _colorBordeUbiPutaway, width: 2.0),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: _colorBordeUbiPutaway, width: 2.5),
                    ),
                  ),
                ),
                if (_msjUbiPutaway.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, left: 4),
                    child: Text(
                      _msjUbiPutaway,
                      style: TextStyle(fontSize: 11, color: _colorBordeUbiPutaway, fontWeight: FontWeight.bold),
                    ),
                  ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF047857),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            // B2501 / B25-01 / B 25 01 -> B-25-01
                            final String ubi = _normalizarRackOCodigo(_txtPutUbi.text);
                            if (ubi != _txtPutUbi.text.trim().toUpperCase()) _txtPutUbi.text = ubi;

                            if (lpnActual.isEmpty || ubi.isEmpty) {
                              _notificar('Escanee o digite la Ubicación Destino.', color: const Color(0xFFD97706));
                              return;
                            }

                            if (_maestraUbicaciones.isNotEmpty && !_maestraUbicaciones.contains(ubi)) {
                              _notificar('BLOQUEO: La ubicación $ubi no existe en la Maestra de $bodegaActiva.', color: Colors.red);
                              return;
                            }

                            if (_confirmandoPutaway) return;
                            setState(() => _confirmandoPutaway = true);
                            try {
                              // Transacción en el servidor: valida ubicación, mueve/inserta stock y escribe kardex
                              final dynamic res = await supabase.rpc('wms_almacenar_lpn', params: {
                                'p_bodega': bodegaActiva,
                                'p_lpn': lpnActual,
                                'p_ubicacion_destino': ubi,
                                'p_usuario': _usuarioRf(),
                              });
                              final r = Map<String, dynamic>.from(res as Map);
                              final mantenerUbi = await _preguntarMantenerDatos(
                                tituloMovimiento: 'Almacenamiento Confirmado',
                                detalleMovimiento: 'LPN $lpnActual almacenado en ${r['destino'] ?? ubi} ($bodegaActiva) · ${r['unidades'] ?? 0} UN',
                                camposQueSeMantienen: 'Ubicación Destino ($ubi) pre-cargada para el siguiente LPN',
                              );
                              _reiniciarPasoAlmacenamiento(mantenerUbicacion: mantenerUbi);
                              _cargarMisAlmacenamientos();
                            } catch (ex) {
                              _notificar('No se almacenó: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
                            } finally {
                              if (mounted) setState(() => _confirmandoPutaway = false);
                            }
                          },
                          icon: const Icon(Icons.warehouse_outlined),
                          label: const Text('CONFIRMAR EN RACK', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFDC2626),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: () async {
                          if (_confirmandoPutaway) return;
                          setState(() => _confirmandoPutaway = true);
                          try {
                            await supabase.rpc('wms_almacenar_lpn', params: {
                              'p_bodega': bodegaActiva,
                              'p_lpn': lpnActual,
                              'p_ubicacion_destino': 'ZONA-MERMA',
                              'p_usuario': _usuarioRf(),
                            });
                            _notificar('LPN $lpnActual enviado a ZONA-MERMA ($bodegaActiva).', color: const Color(0xFFDC2626));
                            _reiniciarPasoAlmacenamiento(mantenerUbicacion: false);
                            _cargarMisAlmacenamientos();
                          } catch (ex) {
                            _notificar('No se envió a merma: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
                          } finally {
                            if (mounted) setState(() => _confirmandoPutaway = false);
                          }
                        },
                        icon: const Icon(Icons.delete_sweep_outlined),
                        label: const Text('MERMA'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        _tarjetaHistorialAlmacenamiento(),
      ],
    );
  }

  Widget _construirVistaPickingFefo() {
    final hoy = DateTime.now();

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          borderColor: const Color(0xFF99F6E4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: const [
                  Icon(Icons.move_down_rounded, color: Color(0xFF0D9488), size: 24),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '1. MOVIMIENTO A PICKING (SUGERENCIA FEFO)',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0F766E)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Ingrese el SKU requerido y el sistema le indicará en qué ubicación está el lote con la fecha de vencimiento más próxima (FEFO).',
                style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _txtSkuPicking,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [UpperCaseTextFormatter()],
                      onChanged: _onChangedBusquedaSkuPicking,
                      onSubmitted: (_) => _buscarUbicacionesFefoPorSku(),
                      decoration: InputDecoration(
                        labelText: 'SKU (Últimos 3-4 dígitos o escanear)',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: IconButton(
                          tooltip: 'Escanear SKU',
                          icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF0D9488)),
                          onPressed: () async {
                            await _escanearParaCampo(_txtSkuPicking, 'Escanear SKU para Picking');
                            if (_txtSkuPicking.text.trim().isNotEmpty) {
                              await _buscarUbicacionesFefoPorSku();
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0D9488),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 46),
                    ),
                    onPressed: _buscandoFefo ? null : () => _buscarUbicacionesFefoPorSku(),
                    icon: _buscandoFefo
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.manage_search_rounded, size: 20),
                    label: const Text('Buscar FEFO'),
                  ),
                ],
              ),
              if (_sugerenciasSkuPicking.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDFA),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF5EEAD4), width: 1.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: const BoxDecoration(
                          color: Color(0xFFCCFBF1),
                          borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
                        ),
                        child: const Text(
                          'TOQUE EL SKU PARA CALCULAR UBICACIÓN FEFO:',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF115E59)),
                        ),
                      ),
                      ..._sugerenciasSkuPicking.map((sug) => InkWell(
                            onTap: () {
                              final skuSel = sug['sku'].toString().toUpperCase();
                              setState(() {
                                _txtSkuPicking.text = skuSel;
                                _sugerenciasSkuPicking = [];
                              });
                              _buscarUbicacionesFefoPorSku(skuForzado: skuSel);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: const BoxDecoration(
                                border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          sug['sku'].toString(),
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF0F172A)),
                                        ),
                                        Text(
                                          '${sug['descripcion']} (Múltiplo x${sug['multiplo']})',
                                          style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(Icons.touch_app_rounded, color: Color(0xFF0D9488), size: 20),
                                ],
                              ),
                            ),
                          )),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Text(_mensajeEstadoFefo, style: const TextStyle(fontSize: 11, color: Color(0xFF475569), fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Stock antiguo en ZONA-PICKING: asignarlo a su ubicación real de nivel 01
        if (_stockZonaPickingSku.isNotEmpty) ...[
          _TarjetaMovil(
            borderColor: const Color(0xFFF59E0B),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('STOCK EN ZONA-PICKING (SIN UBICACIÓN REAL)',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFFB45309))),
              const SizedBox(height: 4),
              const Text('El picking ahora es el nivel 01 de los racks. Asigne este stock a la ubicación (ej. B-25-01) donde está físicamente.',
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
              ..._stockZonaPickingSku.map((r) => Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                decoration: BoxDecoration(color: const Color(0xFFFFFBEB), borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCD34D))),
                child: Row(children: [
                  Expanded(child: Text(
                    'Lote ${r['lote'] ?? 'S/L'} · ${normalizarFechaSql(r['fecha_vencimiento_cl']?.toString()) ?? 'S/F'}\n'
                    '${r['cajas'] ?? 0} Cj (${r['cantidad_unidades'] ?? 0} UN)${(r['lpn'] ?? '').toString().isNotEmpty ? ' · ${r['lpn']}' : ''}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold))),
                  TextButton(onPressed: () => _asignarZonaPickingANivel1(r), child: const Text('ASIGNAR A NIVEL 01')),
                ]),
              )),
            ]),
          ),
          const SizedBox(height: 10),
        ],

        if (_stockFefoSeleccionado != null) ...[
          _TarjetaMovil(
            borderColor: const Color(0xFF10B981),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF047857),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: const [
                      Icon(Icons.priority_high_rounded, color: Colors.white, size: 20),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'UBICACIÓN SUGERIDA (FEFO - MÁS PRÓXIMA A VENCER)',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF6EE7B7), width: 1.5),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('IR A UBICACIÓN (RACK):', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF065F46))),
                            Text(
                              '${_stockFefoSeleccionado!['codigo_ubicacion']}',
                              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: Color(0xFF047857)),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'LPN: ${_stockFefoSeleccionado!['lpn'] ?? 'SIN LPN'} | Lote: ${_stockFefoSeleccionado!['lote'] ?? 'S/L'}',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                            ),
                            if (_lotesDelLpn(_stockFefoSeleccionado!).length > 1)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  'Este LPN tiene ${_lotesDelLpn(_stockFefoSeleccionado!).length} lotes. Si baja el pallet completo se mueve todo.',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFB45309)),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFCD34D), width: 1.5),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('FECHA VENCIMIENTO:', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF92400E))),
                            Text(
                              normalizarFechaSql(_stockFefoSeleccionado!['fecha_vencimiento_cl']?.toString()) ?? 'S/F',
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFFB45309)),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Disponible: ${_stockFefoSeleccionado!['cajas'] ?? 0} Cj (${_stockFefoSeleccionado!['cantidad_unidades'] ?? 0} UN)',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('2. CONFIRMAR REABASTECIMIENTO / MOVIMIENTO A PICKING', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _txtCajasMoverPicking,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        decoration: const InputDecoration(
                          labelText: 'Cajas a Mover',
                          prefixIcon: Icon(Icons.inventory_2_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _txtUbiDestinoPicking,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [UpperCaseTextFormatter()],
                        decoration: InputDecoration(
                          labelText: 'Destino picking (nivel 01)',
                          hintText: 'Ej: H-02-01',
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.qr_code_scanner, size: 18),
                            onPressed: () => _escanearUbicacion(_txtUbiDestinoPicking, false),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0D9488),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _ejecutarMovimientoAPicking,
                    icon: const Icon(Icons.move_down_rounded),
                    label: const Text(
                      'CONFIRMAR MOVIMIENTO A PICKING',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],

        if (_ubicacionesFefoPicking.length > 1)
          _TarjetaMovil(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'RANKING DE UBICACIONES POR VENCIMIENTO (ORDEN FEFO):',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
                const SizedBox(height: 6),
                ..._ubicacionesFefoPicking.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final item = entry.value;
                  final esSeleccionado = _stockFefoSeleccionado != null && _stockFefoSeleccionado!['id'] == item['id'];
                  final vencStr = normalizarFechaSql(item['fecha_vencimiento_cl']?.toString()) ?? 'S/F';
                  final dtVenc = _parsearFechaVencimientoFefo(item['fecha_vencimiento_cl']?.toString());
                  final diasRestantes = dtVenc.year < 2099 ? dtVenc.difference(hoy).inDays : null;

                  return InkWell(
                    onTap: () {
                      setState(() {
                        _stockFefoSeleccionado = item;
                        final cDisp = (item['cajas'] as num?)?.toInt() ?? 1;
                        _txtCajasMoverPicking.text = cDisp > 0 ? cDisp.toString() : '1';
                        _txtUbiDestinoPicking.text = _destinoPickingPara(item);
                      });
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: esSeleccionado ? const Color(0xFFF0FDFA) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: esSeleccionado ? const Color(0xFF0D9488) : const Color(0xFFE2E8F0),
                          width: esSeleccionado ? 2.0 : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: idx == 0 ? const Color(0xFF047857) : const Color(0xFF64748B),
                            child: Text('#${idx + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'UBICACIÓN: ${item['codigo_ubicacion']}${item['_picking_anterior'] == true ? (item['_zona'] == true ? ' (almacenamiento)' : ' (picking anterior)') : ''} | VENC: $vencStr',
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF0F172A)),
                                ),
                                Text(
                                  'LPN: ${item['lpn'] ?? '-'} | Lote: ${item['lote'] ?? 'S/L'} | Stock: ${item['cajas'] ?? 0} Cj (${item['cantidad_unidades'] ?? 0} UN)',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                ),
                              ],
                            ),
                          ),
                          if (diasRestantes != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                              decoration: BoxDecoration(
                                color: diasRestantes < 0
                                    ? const Color(0xFFFEE2E2)
                                    : (diasRestantes <= 90 ? const Color(0xFFFEF3C7) : const Color(0xFFD1FAE5)),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                diasRestantes < 0 ? 'VENCIDO' : '$diasRestantes d',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: diasRestantes < 0
                                      ? const Color(0xFF991B1B)
                                      : (diasRestantes <= 90 ? const Color(0xFF92400E) : const Color(0xFF065F46)),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _ejecutarBusquedaStockConCruceMaestra(String rawInput) async {
    var q = _normalizarRackOCodigo(rawInput);
    if (q.isEmpty) return;

    // Si es un código de barras numérico (EAN/GTIN), cruzar primero con maestra_sku
    if (RegExp(r'^\d{8,14}$').hasMatch(q)) {
      final info = await _resolverSkuDesdeCodigoOGtin(q);
      if (info['encontrado'] == true && info['sku'] != null) {
        q = info['sku'].toString().toUpperCase();
      }
    }

    setState(() => _txtScanConsulta.text = q);
    try {
      final res = await supabase
          .from('bodega_inventario_ubicacion')
          .select()
          .or('codigo_ubicacion.ilike.%$q%,lpn.ilike.%$q%,sku.ilike.%$q%');
      final filtrados = List< Map<String, dynamic> >.from(res)
          .where((r) => _perteneceABodegaActiva(r))
          .toList();
      setState(() => _resultadosConsulta = filtrados);
    } catch (ex) {
      _notificar('Error en consulta: ${_mensajeError(ex)}', color: const Color(0xFFDC2626));
    }
  }

  Widget _construirVistaConsulta() {
    final conteoDuplicados = <String, int>{};
    for (final r in _resultadosConsulta) {
      final k = _claveDuplicado(r);
      conteoDuplicados[k] = (conteoDuplicados[k] ?? 0) + 1;
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 86),
      children: [
        _TarjetaMovil(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('1. CONTROL DE STOCK E INVENTARIO', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _txtScanConsulta,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [UpperCaseTextFormatter()],
                      onSubmitted: (val) => _ejecutarBusquedaStockConCruceMaestra(val),
                      decoration: InputDecoration(
                        labelText: 'LPN, SKU, EAN o Ubicación (Ej: A-01-02)',
                        hintText: 'Ej: A-01-02',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF1D4ED8)),
                          onPressed: () async {
                            await _escanearParaCampo(_txtScanConsulta, 'Escanear Ubicación (A-01-02), LPN, EAN o SKU');
                            await _ejecutarBusquedaStockConCruceMaestra(_txtScanConsulta.text);
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white, minimumSize: const Size(0, 44)),
                    onPressed: () => _ejecutarBusquedaStockConCruceMaestra(_txtScanConsulta.text),
                    child: const Text('Buscar'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // RESULTADOS RAYOS-X CON MEJORA VISUAL LUDIPEK
        ..._resultadosConsulta.map((r) {
          final vencimientoStr = normalizarFechaSql(r['fecha_vencimiento_cl']?.toString()) ?? 'S/F';
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _TarjetaMovil(
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  setState(() {
                    _editandoConteoId = r['id'];
                    _cicloUbicacionCtrl.text = (r['codigo_ubicacion'] ?? '').toString();
                    _cicloLpnCtrl.text = (r['lpn'] ?? '').toString();
                    _cicloSkuCtrl.text = (r['sku'] ?? '').toString();
                    _cicloLoteCtrl.text = (r['lote'] ?? '').toString();

                    final vencimiento = r['fecha_vencimiento_cl']?.toString();
                    _cicloVencimientoCtrl.text = vencimiento != null ? (normalizarFechaSql(vencimiento) ?? '') : '';

                    _cicloCajasCtrl.text = (r['cajas'] ?? '').toString();
                  });

                  _validarUbicacionCiclico(_cicloUbicacionCtrl.text);

                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Datos cargados en el formulario listos para ser modificados.', style: TextStyle(fontWeight: FontWeight.bold)),
                      backgroundColor: Color(0xFF047857),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(right: 12),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFBFDBFE))),
                      child: const Icon(Icons.inventory_2_rounded, color: Color(0xFF1D4ED8), size: 28),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('RACK: ${r['codigo_ubicacion']} | LPN: ${r['lpn'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF1E3A8A))),
                          const SizedBox(height: 2),
                          Text('SKU: ${r['sku']} | Stock: ${r['cantidad_unidades']} UN (${r['cajas'] ?? 0} Cj)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A))),
                          const SizedBox(height: 4),
                          Row(children: [const Icon(Icons.sell_outlined, size: 12, color: Color(0xFF475569)), const SizedBox(width: 4), Text('Lote: ${r['lote'] ?? 'S/L'}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569)))]),
                          const SizedBox(height: 2),
                          Row(children: [const Icon(Icons.calendar_month_rounded, size: 12, color: Color(0xFF047857)), const SizedBox(width: 4), Text('Venc: $vencimientoStr', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF047857)))]),
                          if ((conteoDuplicados[_claveDuplicado(r)] ?? 0) > 1)
                            Container(
                              margin: const EdgeInsets.only(top: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFF59E0B))),
                              child: const Text('POSIBLE DUPLICADO (misma ubicación, lote y cantidad)',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF92400E))),
                            ),
                        ],
                      ),
                    ),
                    if (_puedeDepurarStock && (conteoDuplicados[_claveDuplicado(r)] ?? 0) > 1)
                      IconButton(
                        tooltip: 'Eliminar esta fila duplicada',
                        onPressed: () => _eliminarDuplicado(r),
                        icon: const Icon(Icons.delete_forever_rounded, color: Color(0xFFDC2626)),
                      ),
                  ],
                ),
              ),
            ),
          );
        }),
      
        _TarjetaMovil(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Image.asset(
                      'assets/icono.png',
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.warehouse_rounded,
                        size: 20,
                        color: Color(0xFF1D4ED8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '2. EJECUCIÓN DE CONTEO CÍCLICO',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        Text(
                          'LUDIPEK WMS | Auditoría en Piso y Vencimientos',
                          style: TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // 1. UBICACIÓN CON AUTO-FORMATO Y VERIFICACIÓN EN VIVO (BLOQUEO VISUAL)
              TextField(
                controller: _cicloUbicacionCtrl,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UbicacionInputFormatter()],
                onChanged: _validarUbicacionCiclico,
                decoration: InputDecoration(
                  labelText: '1. Digitar o Escanear Ubicación (Ej: C-01-N1)',
                  prefixIcon: const Icon(Icons.location_on),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF1D4ED8)),
                    onPressed: () => _escanearUbicacion(_cicloUbicacionCtrl, false),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: _colorBordeUbiCiclico, width: 2.0),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: _colorBordeUbiCiclico, width: 2.5),
                  ),
                ),
              ),
              if (_msjUbiCiclico.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 4),
                  child: Text(
                    _msjUbiCiclico,
                    style: TextStyle(
                      fontSize: 11,
                      color: _colorBordeUbiCiclico,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),

              const SizedBox(height: 8),
              // 2. LPN (OPCIONAL)
              TextFormField(
                controller: _cicloLpnCtrl,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UpperCaseTextFormatter()],
                decoration: InputDecoration(
                  labelText: '2. LPN (Opcional)',
                  prefixIcon: const Icon(Icons.qr_code_2),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF1D4ED8)),
                    onPressed: () => _escanearParaCampo(_cicloLpnCtrl, 'Escanear LPN'),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              // 3. SKU CON BÚSQUEDA POR ÚLTIMOS 3-4 DÍGITOS
              TextField(
                controller: _cicloSkuCtrl,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UpperCaseTextFormatter()],
                onChanged: _onChangedBusquedaSkuCiclico,
                onSubmitted: (_) => _sincronizarSkuCiclicoConMaestra(fijarSkuEnCampo: true),
                decoration: InputDecoration(
                  labelText: '3. SKU (Últimos 3-4 dígitos o escanear)',
                  prefixIcon: const Icon(Icons.inventory_2),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF1D4ED8)),
                    onPressed: () async {
                      final cod = await showDialog<String>(
                        context: context,
                        builder: (_) => const _DialogoEscanerVivo(titulo: 'Escanear SKU o EAN'),
                      );
                      if (cod != null && cod.trim().isNotEmpty) {
                        setState(() => _cicloSkuCtrl.text = cod.trim().toUpperCase());
                        await _sincronizarSkuCiclicoConMaestra(fijarSkuEnCampo: true);
                      }
                    },
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: _colorBordeSkuCiclico, width: 2.0),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: _colorBordeSkuCiclico, width: 2.5),
                  ),
                ),
              ),
              _construirListaSugerenciasSku(_sugerenciasSkuCiclico, esRecepcion: false),
              const SizedBox(height: 8),
              // 4. LOTE (OPCIONAL)
              TextFormField(
                controller: _cicloLoteCtrl,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [UpperCaseTextFormatter()],
                decoration: const InputDecoration(
                  labelText: '4. Lote (Opcional)',
                  prefixIcon: Icon(Icons.sell_outlined),
                ),
              ),
              const SizedBox(height: 8),
              // 5. FECHA DE VENCIMIENTO EN FORMATO CHILENO (DD/MM/YYYY) CON SEPARADOR AUTOMÁTICO /
              TextFormField(
                controller: _cicloVencimientoCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [FechaInputFormatter()],
                decoration: InputDecoration(
                  labelText: '5. Fecha Vencimiento (DD/MM/YYYY)',
                  hintText: 'Ej: 06/10/2028',
                  prefixIcon: const Icon(Icons.calendar_month_rounded, color: Color(0xFF047857)),
                  suffixIcon: IconButton(
                    tooltip: 'Elegir en calendario',
                    icon: const Icon(Icons.edit_calendar_rounded, color: Color(0xFF1D4ED8)),
                    onPressed: _seleccionarFechaCalendarioCiclico,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              // 6. CANTIDAD FÍSICA CONTADA (CAJAS)
              TextFormField(
                controller: _cicloCajasCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '6. Cantidad Física Contada (CAJAS)',
                  prefixIcon: Icon(Icons.inventory_2_outlined),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: _registrarConteoCiclico,
                icon: const Icon(Icons.fact_check),
                label: const Text('REGISTRAR CONTEO CÍCLICO'),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  backgroundColor: const Color(0xFF047857),
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
