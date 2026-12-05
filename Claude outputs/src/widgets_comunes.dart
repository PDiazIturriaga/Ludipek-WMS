// Consulta universal, escáner en vivo y tarjeta móvil.
// Parte de main.dart (se movió tal cual desde main.dart).
part of '../main.dart';

// =====================================================================
// 6. WIDGET MODAL DE ESCÁNER EN VIVO
// =====================================================================

class _ConsultaUniversalBottomSheet extends StatefulWidget {
  final String queryBusqueda;
  const _ConsultaUniversalBottomSheet({required this.queryBusqueda});

  @override
  State<_ConsultaUniversalBottomSheet> createState() => _ConsultaUniversalBottomSheetState();
}

class _ConsultaUniversalBottomSheetState extends State<_ConsultaUniversalBottomSheet> {
  bool _cargando = true;
  List< Map<String, dynamic> > _resultadosInv = [];
  List< Map<String, dynamic> > _resultadosRec = [];
  Map<String, dynamic>? _infoMaestra;

  @override
  void initState() {
    super.initState();
    _ejecutarBusqueda();
  }

  Future<void> _ejecutarBusqueda() async {
    final q = widget.queryBusqueda;
    try {
      // 1. Buscar en Maestra (para traer detalles físicos)
      final resM = await supabase.from('maestra_sku').select().or('sku.eq.$q,codigo_barras.eq.$q').limit(1);
      if (resM.isNotEmpty) _infoMaestra = resM.first;

      // 2. Buscar en Inventario en Piso (Racks) filtrado por la bodega activa
      final resInv = await supabase.from('bodega_inventario_ubicacion').select().or('codigo_ubicacion.ilike.%$q%,lpn.eq.$q,sku.eq.$q');
      _resultadosInv = List< Map<String, dynamic> >.from(resInv)
          .where((r) => _perteneceABodegaActiva(r))
          .toList();

      // 3. Buscar en Recepción Activa (Andén) filtrado por la bodega activa
      final resRec = await supabase.from('registro_recepcion').select().or('lpn.eq.$q,sku.eq.$q');
      _resultadosRec = List< Map<String, dynamic> >.from(resRec)
          .where((r) => _perteneceABodegaActiva(r))
          .toList();
      
    } catch (e) {
      debugPrint('Error en Consulta Universal: $e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: const BoxDecoration(
        color: Color(0xFFF1F5F9),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
            decoration: const BoxDecoration(
              color: Color(0xFF0F172A),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Row(
              children: [
                const Icon(Icons.manage_search_rounded, color: Colors.white, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('VISOR RAYOS-X • ${bodegaActiva.toUpperCase()}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10, fontWeight: FontWeight.bold)),
                      Text(widget.queryBusqueda, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
                    ],
                  ),
                ),
                IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
              ],
            ),
          ),
          
          if (_cargando)
            const Expanded(child: Center(child: CircularProgressIndicator(color: Color(0xFF1D4ED8))))
          else
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // TARJETA MAESTRA (Si aplica)
                  if (_infoMaestra != null) ...[
                    const Text('FICHA TÉCNICA DEL PRODUCTO', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE2E8F0)), boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)]),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${_infoMaestra!['descripcion']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF1E3A8A))),
                          const Divider(height: 20),
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('EAN/GTIN:', style: TextStyle(color: Colors.grey[600])), Text('${_infoMaestra!['codigo_barras'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.bold))]),
                          const SizedBox(height: 6),
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Marca:', style: TextStyle(color: Colors.grey[600])), Text('${_infoMaestra!['marca'] ?? 'ESTÁNDAR'}', style: const TextStyle(fontWeight: FontWeight.bold))]),
                          const SizedBox(height: 6),
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Empaque:', style: TextStyle(color: Colors.grey[600])), Text('CAJA x${_infoMaestra!['multiplo'] ?? 1} ${_infoMaestra!['unidad_medida']}', style: const TextStyle(fontWeight: FontWeight.bold))]),
                          const SizedBox(height: 6),
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Dimensiones:', style: TextStyle(color: Colors.grey[600])), Text('${_infoMaestra!['alto_cm'] ?? 0}x${_infoMaestra!['ancho_cm'] ?? 0}x${_infoMaestra!['largo_cm'] ?? 0} cm | ${_infoMaestra!['peso_kg'] ?? 0} kg', style: const TextStyle(fontWeight: FontWeight.bold))]),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],

                  // TARJETA STOCK EN RACKS
                  if (_resultadosInv.isNotEmpty) ...[
                    Row(
                      children: [
                        const Icon(Icons.warehouse_rounded, color: Color(0xFF047857), size: 18),
                        const SizedBox(width: 6),
                        Text('INVENTARIO EN PISO (${_resultadosInv.length} Registros)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF047857))),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ..._resultadosInv.map((r) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: const Color(0xFFECFDF5), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFA7F3D0))),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('${r['codigo_ubicacion']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF065F46))),
                                  Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: const Color(0xFF10B981), borderRadius: BorderRadius.circular(6)), child: Text('${r['cantidad_unidades']} UN (${r['cajas']} CJ)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11))),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text('SKU: ${r['sku']} | LPN: ${r['lpn'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                              Text('Lote: ${r['lote'] ?? 'S/L'} | Venc: ${normalizarFechaSql(r['fecha_vencimiento_cl']?.toString()) ?? 'S/F'}', style: const TextStyle(color: Color(0xFF475569), fontSize: 11)),
                            ],
                          ),
                        )),
                    const SizedBox(height: 14),
                  ],

                  // TARJETA RECEPCIONES
                  if (_resultadosRec.isNotEmpty) ...[
                    Row(
                      children: [
                        const Icon(Icons.local_shipping_rounded, color: Color(0xFFD97706), size: 18),
                        const SizedBox(width: 6),
                        Text('EN TRÁNSITO / ANDÉN (${_resultadosRec.length} LPNs)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFD97706))),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ..._resultadosRec.map((r) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: const Color(0xFFFFFBEB), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFFDE68A))),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('${r['lpn']}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF92400E))),
                                  Text('${r['unidades_totales']} UN (${r['cajas']} CJ)', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFB45309), fontSize: 12)),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text('SKU: ${r['sku']} | Lote: ${r['lote'] ?? 'S/L'}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 11)),
                              Text('Asignado a ASN/PO N°: ${r['asn_id'] ?? 'Ingreso Libre'}', style: const TextStyle(color: Color(0xFF475569), fontSize: 11)),
                            ],
                          ),
                        )),
                  ],

                  if (_infoMaestra == null && _resultadosInv.isEmpty && _resultadosRec.isEmpty)
                    Center(child: Padding(padding: const EdgeInsets.all(30), child: Text('No se encontraron registros activos en $bodegaActiva para esta consulta.', textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey)))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DialogoEscanerVivo extends StatefulWidget {
  final String titulo;
  const _DialogoEscanerVivo({required this.titulo});

  @override
  State<_DialogoEscanerVivo> createState() => _DialogoEscanerVivoState();
}

class _DialogoEscanerVivoState extends State<_DialogoEscanerVivo> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal, // <-- Cambiar a normal para Web
    facing: CameraFacing.back,
  );
  bool _detectado = false;

  @override
  void dispose() { _controller.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.titulo, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 340, height: 340,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            alignment: Alignment.center,
            children: [
              MobileScanner(
                controller: _controller,
                onDetect: (capture) {
                  if (_detectado) return;
                  for (final barcode in capture.barcodes) {
                    final valor = barcode.rawValue;
                    if (valor != null && valor.trim().isNotEmpty) {
                      _detectado = true; Navigator.of(context).pop(valor.trim().toUpperCase()); break;
                    }
                  }
                },
              ),
              Container(width: 220, height: 140, decoration: BoxDecoration(border: Border.all(color: Colors.greenAccent, width: 2.5), borderRadius: BorderRadius.circular(12))),
            ],
          ),
        ),
      ),
      actions: [IconButton(tooltip: 'Linterna Flash', icon: const Icon(Icons.flash_on_rounded), onPressed: () => _controller.toggleTorch()), TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar'))],
    );
  }
}

class _TarjetaMovil extends StatelessWidget {
  final Widget child;
  final Color borderColor;
  const _TarjetaMovil({required this.child, this.borderColor = const Color(0xFFE2E8F0)});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF1E293B) : Colors.white;
    final bColor = isDark && borderColor == const Color(0xFFE2E8F0) ? const Color(0xFF334155) : borderColor;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: bColor),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 8, offset: Offset(0, 2))],
      ),
      child: child,
    );
  }
}
