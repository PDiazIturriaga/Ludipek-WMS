import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:intl/intl.dart';
import 'package:excel/excel.dart' as excel_lib;
// Viene incluido con supabase_flutter: guarda el trabajo en curso en el teléfono
import 'package:shared_preferences/shared_preferences.dart';

// Partes de la app (cada archivo de lib/src es parte de este mismo main.dart)
part 'src/formateadores.dart';
part 'src/pdf_etiquetas.dart';
part 'src/splash_login.dart';
part 'src/widgets_comunes.dart';
part 'src/rf_base.dart';
part 'src/rf_ubicaciones_vacias.dart';
part 'src/rf_exportar_excel_pdf.dart';
part 'src/rf_ocupacion.dart';
part 'src/rf_inventario_general.dart';
part 'src/rf_inventario_sede.dart';
part 'src/rf_calidad_aql.dart';
part 'src/rf_conteo_ciclico.dart';
part 'src/rf_picking.dart';
part 'src/rf_packing.dart';
part 'src/rf_recepcion.dart';
part 'src/rf_almacenamiento.dart';
part 'src/rf_despacho_exportacion.dart';
part 'src/rf_carga_camion.dart';
part 'src/rf_recepcion_ccp.dart';
part 'src/rf_vistas.dart';
part 'src/rf_consulta_universal.dart';

// =====================================================================
// 1. CONFIGURACIÓN DE SUPABASE Y SERVICIO DE VISIÓN IA
// =====================================================================
// Producción por defecto. Para publicar la app de PRUEBAS (otro sitio en Render) se compila con:
//   flutter build web --dart-define=WMS_AMBIENTE=PRUEBAS --dart-define=SUPABASE_URL=https://<pruebas>.supabase.co
//                     --dart-define=SUPABASE_KEY=<llave pública de pruebas>
const String kAmbiente = String.fromEnvironment('WMS_AMBIENTE', defaultValue: 'PRODUCCION');
const bool kEsPruebas = kAmbiente == 'PRUEBAS';
const String kSupabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: 'https://kylgmgmwrtncmzcsbxtc.supabase.co');
const String kSupabaseKey = String.fromEnvironment('SUPABASE_KEY', defaultValue: 'sb_publishable_6gfO-vXxw2aaz3185uQWTg_zOz5rkjV');
const String kGeminiEdgeFunction = 'analizar-etiqueta';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Errores de pantalla (Flutter) también quedan registrados para el supervisor
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    registrarErrorApp('PANTALLA', details.exception, details.stack);
  };

  ErrorWidget.builder = (FlutterErrorDetails details) {
    return MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.red.shade900,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Text(
              'ERROR DE DISEÑO/UI:\n\n${details.exceptionAsString()}\n\nRevisa la consola para más detalles.',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      ),
    );
  };

  try {
    await Supabase.initialize(
      url: kSupabaseUrl,
      anonKey: kSupabaseKey,
    );
    runApp(const LudipekWmsApp());
  } catch (e) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Text(
                'ERROR DE INICIO (SUPABASE):\n$e\n\nVerifica que el teléfono tenga Internet y los permisos de red.',
                style: const TextStyle(
                  color: Colors.red,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

late final supabase = Supabase.instance.client;

// VARIABLES GLOBALES DE SESIÓN, BODEGA ACTIVA Y TEMA
Map<String, dynamic>? usuarioActivo;
String bodegaActiva = 'Bodega Santiago';
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.light);

// Validador Multi-Bodega con respaldo seguro para registros antiguos sin columna bodega
bool _perteneceABodegaActiva(Map<dynamic, dynamic> fila) {
  final rawBod = (fila['bodega'] ?? '').toString().trim();
  if (rawBod.isEmpty || rawBod.toUpperCase() == 'NULL' || rawBod.toUpperCase() == 'NONE') {
    return bodegaActiva.toUpperCase() == 'BODEGA SANTIAGO';
  }
  return rawBod.toUpperCase() == bodegaActiva.toUpperCase();
}

/// Guarda en Supabase (wms_log_errores, script 26) un error INESPERADO de la app para que el
/// supervisor lo vea en el PC. Nunca lanza excepción ni bloquea al operador.
String _ultimoErrorRegistrado = '';
DateTime _ultimoErrorEn = DateTime.fromMillisecondsSinceEpoch(0);

/// Errores que no se pudieron enviar (sin señal): se reintentan con el siguiente envío.
final List<Map<String, dynamic>> _erroresPendientesEnvio = [];

/// true si el error es de conexión (sin WiFi / señal, servidor inalcanzable o tiempo agotado),
/// no una falla del programa.
bool esErrorDeConexion(Object e) {
  final m = e.toString().toLowerCase();
  return m.contains('failed to fetch') || m.contains('clientexception') || m.contains('socketexception') ||
      m.contains('xmlhttprequest error') || m.contains('timeoutexception') || m.contains('connection closed') ||
      m.contains('connection refused') || m.contains('network is unreachable') || m.contains('failed host lookup');
}

void registrarErrorApp(String modulo, Object error, [StackTrace? pila]) {
  try {
    var msg = error.toString();
    if (msg.isEmpty || msg.startsWith('WMS:')) return;   // validaciones normales: no son fallas
    if (esErrorDeConexion(error) && !msg.startsWith('SIN CONEXIÓN')) msg = 'SIN CONEXIÓN · $msg';
    final ahora = DateTime.now();
    if (msg == _ultimoErrorRegistrado && ahora.difference(_ultimoErrorEn).inSeconds < 60) return;
    _ultimoErrorRegistrado = msg;
    _ultimoErrorEn = ahora;
    final detalle = pila?.toString() ?? '';
    final hora = ahora.toUtc().toIso8601String();
    _erroresPendientesEnvio.add({
      'p_origen': 'RF',
      'p_modulo': modulo,
      'p_mensaje': msg.length > 500 ? msg.substring(0, 500) : msg,
      'p_detalle': '${detalle.length > 3000 ? detalle.substring(0, 3000) : detalle}\nOcurrió (UTC): $hora',
      'p_version': kVersionApp,
      'p_usuario': (usuarioActivo?['usuario'] ?? '').toString(),
      'p_bodega': bodegaActiva,
    });
    while (_erroresPendientesEnvio.length > 20) {
      _erroresPendientesEnvio.removeAt(0);
    }
    () async {
      // Envía la cola en orden; si no hay señal, queda guardada para el próximo intento
      while (_erroresPendientesEnvio.isNotEmpty) {
        final p = _erroresPendientesEnvio.first;
        try {
          await supabase.rpc('wms_registrar_error', params: p);
          _erroresPendientesEnvio.remove(p);
        } catch (_) {
          break;
        }
      }
    }();
  } catch (_) {}
}

/// Llamada de SOLO LECTURA con un reintento si falla la conexión (la señal WiFi se corta un instante).
/// No usar para guardar: un reintento podría duplicar un movimiento.
Future<dynamic> rpcLectura(String funcion, Map<String, dynamic> params) async {
  try {
    return await (() async => await supabase.rpc(funcion, params: params))().timeout(const Duration(seconds: 20));
  } catch (e) {
    if (!esErrorDeConexion(e)) rethrow;
    await Future.delayed(const Duration(milliseconds: 1500));
    return await (() async => await supabase.rpc(funcion, params: params))().timeout(const Duration(seconds: 25));
  }
}

Future<Session?> asegurarSesionSupabase() async {
  var sesion = supabase.auth.currentSession;
  if (sesion == null) {
    final res = await supabase.auth.signInAnonymously();
    sesion = res.session;
  }
  return sesion;
}

// =====================================================================
// 1b. UTILIDADES COMPARTIDAS (PAGINACIÓN, QA, SKU, STOCK)
// =====================================================================

/// Si es true, al FINALIZAR PICKING se descuenta el stock pickeado de
/// bodega_inventario_ubicacion y se registra SALIDA_PICKING en el kardex.
const bool kDescontarStockAlPickear = true;

/// Versión de esta app (AAAA.MM.DD). Debe ser >= wms_config.version_minima_rf (script 12);
/// si no, la app pide recargar para que nadie trabaje con una versión antigua.
const String kVersionApp = '2026.12.05.6';

/// Bodega Perú (script 80): sus usuarios solo ven el Inventario Perú (esquema "peru").
const String kBodegaPeru = 'Bodega Peru';
bool esBodegaPeru(String? b) => (b ?? '').toUpperCase().replaceAll('Ú', 'U').contains('PERU');

/// Devuelve la versión mínima exigida por el servidor, o null si no se pudo consultar.
Future<String?> versionMinimaServidor() async {
  try {
    final v = await supabase.rpc('wms_version_minima');
    return v?.toString();
  } catch (_) {
    return null; // sin el script 12 no se bloquea a nadie
  }
}

/// Compara por números (2026.11.19.10 es mayor que 2026.11.19.9; como texto daba al revés).
int compararVersiones(String a, String b) {
  final pa = a.split('.').map((x) => int.tryParse(x.trim()) ?? 0).toList();
  final pb = b.split('.').map((x) => int.tryParse(x.trim()) ?? 0).toList();
  for (var i = 0; i < (pa.length > pb.length ? pa.length : pb.length); i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}

bool versionDesactualizada(String? minima) =>
    minima != null && minima.trim().isNotEmpty && compararVersiones(kVersionApp, minima.trim()) < 0;

/// Supabase (PostgREST) entrega como máximo 1.000 filas por consulta.
/// Este helper pide páginas sucesivas hasta traer todas las filas.
Future<List<Map<String, dynamic>>> leerTodoPaginado(
  Future<List<dynamic>> Function(int desde, int hasta) leerPagina, {
  int paso = 1000,
  int maxFilas = 100000,
}) async {
  final List<Map<String, dynamic>> filas = [];
  int desde = 0;
  while (desde < maxFilas) {
    final lote = await leerPagina(desde, desde + paso - 1);
    if (lote.isEmpty) break;
    for (final f in lote) {
      filas.add(Map<String, dynamic>.from(f as Map));
    }
    desde += lote.length;
  }
  return filas;
}

/// Un lote con sufijo "|QA:" (CUARENTENA / RECHAZADO) no está liberado para despacho.
bool loteBloqueadoPorQa(dynamic lote) =>
    (lote ?? '').toString().toUpperCase().contains('|QA:');

/// SKU base sin el sufijo de farmacia "-FA" (igual que normalizar_sku del PC).
String skuBase(dynamic sku) {
  var s = (sku ?? '').toString().trim().toUpperCase();
  if (s.endsWith('-FA')) s = s.substring(0, s.length - 3).trim();
  return s;
}


// =====================================================================
// 4. APLICACIÓN PRINCIPAL Y PANTALLA DE INICIO CON LOGO LUDIPEK
// =====================================================================
class LudipekWmsApp extends StatelessWidget {
  const LudipekWmsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (_, ThemeMode currentMode, __) {
        return MaterialApp(
          title: 'LUDIPEK WMS | Terminal RF',
          debugShowCheckedModeBanner: false,
          themeMode: currentMode,
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.light,
            scaffoldBackgroundColor: const Color(0xFFF1F5F9),
            colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1D4ED8), brightness: Brightness.light),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: Colors.white,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            scaffoldBackgroundColor: const Color(0xFF0F172A),
            colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3B82F6), brightness: Brightness.dark),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: const Color(0xFF1E293B),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF334155))),
            ),
            textTheme: const TextTheme(
              bodyLarge: TextStyle(color: Colors.white),
              bodyMedium: TextStyle(color: Color(0xFFE2E8F0)),
            ),
          ),
          builder: (context, child) => kEsPruebas
              ? Banner(
                  message: 'PRUEBAS',
                  location: BannerLocation.topEnd,
                  color: const Color(0xFFC2410C),
                  child: child ?? const SizedBox.shrink(),
                )
              : (child ?? const SizedBox.shrink()),
          home: const SplashScreenLudipek(),
        );
      },
    );
  }
}


// 5. PANTALLA DE OPERACIÓN Y MENÚ CENTRAL
// =====================================================================
class TerminalRfScreen extends StatefulWidget {
  const TerminalRfScreen({super.key});

  @override
  State<TerminalRfScreen> createState() => _TerminalRfScreenState();
}

class _TerminalRfScreenState extends State<TerminalRfScreen> {
  // ==================================================
  // VARIABLE DE ESTADO PARA MODIFICACIÓN DE CONTEO
  // ==================================================
  int? _editandoConteoId;

  bool _mostrarMenuCentral = true;

  // ===================================================================
  // MIS TAREAS DE CONTEO (asignadas desde el PC: Inventario -> Tareas de conteo)
  // ===================================================================
  List<Map<String, dynamic>> _misTareasConteo = [];
  DateTime? _tareasConteoLeidas;
  bool _hayVersionNueva = false;


  int _tabActual = 0;

  // Banderas anti doble-toque: evitan registros duplicados en Supabase
  bool _guardandoPallet = false;
  bool _finalizandoRecepcion = false;
  // Recepción por pantallas: 1 OC y contenedor · 2 LPN · 3 productos · 4 cerrar pallet
  int _pasoRecepcion = 1;
  List<Map<String, dynamic>> _contenedoresOc = [];
  bool _cargandoContenedoresOc = false;
  bool _confirmandoPutaway = false;
  bool _moviendoAPicking = false;
  bool _registrandoConteo = false;
  bool _finalizandoPicking = false;
  // IDs exactos de inventario que se mueven en una reubicación (Putaway desde rack)
  List<dynamic> _idsOrigenAlmacenamiento = [];

  // Variables Maestras de Ubicaciones para validación
  List<String> _maestraUbicaciones = [];

  // Variables Módulo 1: Recepción
  int? _asnActualId;
  String _asnSeleccionadoKey = 'SIN_ASN';
  List< Map<String, dynamic> > _asnsCabecera = [];
  List< Map<String, dynamic> > _lineasAsnActual = [];
  final List< Map<String, dynamic> > _palletEnConstruccion = [];
  Map<String, int> _cajasRecibidasBdPorSku = {};

  final TextEditingController _txtLpnManual = TextEditingController();
  final TextEditingController _txtScanGs1 = TextEditingController();
  final TextEditingController _txtSkuDirecto = TextEditingController();
  final TextEditingController _txtContenedorManual = TextEditingController();

  int _cajasEsperadasSkuActual = 0;
  final TextEditingController _txtCajasTotalesASN = TextEditingController(text: '0');
  final TextEditingController _txtCantAIngresar = TextEditingController(text: '1');
  final TextEditingController _txtMultiplo = TextEditingController(text: '1');

  final TextEditingController _txtLote = TextEditingController(text: 'S/L');
  final TextEditingController _txtVencimiento = TextEditingController();

  List<String> _opcionesLote = [];
  List<String> _opcionesVencimiento = [];

  List< Map<String, dynamic> > _sugerenciasSkuRecepcion = [];
  List< Map<String, dynamic> > _sugerenciasSkuCiclico = [];
  Timer? _debounceSku;

  String _resumenAsn = 'Modo Recepción Libre activo.';
  String _estadoGs1 = 'Escáner activo para lectura láser, QR o Visión IA.';
  Color _colorEstadoGs1 = const Color(0xFF1D4ED8);
  String _infoSkuTitulo = 'Esperando lectura de artículo.';
  String _infoSkuSub = 'Escriba los últimos 3-4 dígitos del SKU o escanee el código.';
  Color _colorBordeSku = const Color(0xFFCBD5E1);
  String _estadoCalidad = 'LIBERADO';
  bool _embalajeOk = true;
  String _calculoEnVivo = 'Total a Almacenar: 1 UN (1 Bultos x 1 UN)';

  Map<String, dynamic> _infoMedidasActiva = {
    'peso_kg': 0.0, 'alto_cm': 0.0, 'ancho_cm': 0.0, 'largo_cm': 0.0, 'unidad_medida': 'UNIDAD', 'descripcion': 'INGRESO DIRECTO',
  };

  // Variables Módulo 2: Almacenamiento (Paso a Paso)
  int _pasoAlmacenamiento = 1;
  List< Map<String, dynamic> > _lineasLpnAlmacenamiento = [];
  String _origenLpnAlmacenamiento = 'ANDEN_TRANSITO';
  bool _validandoLpnAlmacenamiento = false;
  final TextEditingController _txtPutLpn = TextEditingController();
  final TextEditingController _txtPutUbi = TextEditingController();
  String _detalleLpnPut = 'Seleccione o escanee un LPN para verificar contenido.';
  Color _colorBordeUbiPutaway = const Color(0xFFCBD5E1);
  String _msjUbiPutaway = 'Escanee o digite (Ej: C01N1)';

  // Variables Módulo 3: Movimiento a Picking (FEFO)
  final TextEditingController _txtSkuPicking = TextEditingController();
  final TextEditingController _txtCajasMoverPicking = TextEditingController(text: '1');
  final TextEditingController _txtUbiDestinoPicking = TextEditingController();
  // Picking = nivel 01 de los racks (ej. H-02-01). Merma = ZONA-MERMA y zona de mermas de arena (ME-..).
  List<Map<String, dynamic>> _stockPickingSku = [];
  String? _pickingFijoSku;   // ubicación de picking asignada al SKU buscado (wms_picking_fijo_sku)

  List< Map<String, dynamic> > _sugerenciasSkuPicking = [];
  List< Map<String, dynamic> > _ubicacionesFefoPicking = [];
  Map<String, dynamic>? _stockFefoSeleccionado;
  bool _buscandoFefo = false;
  String _mensajeEstadoFefo = 'Ingrese o escanee un SKU para buscar la ubicación con fecha más próxima a vencer (FEFO).';

  // Variables Módulo 3: Consulta y Conteo Cíclico
  final TextEditingController _txtScanConsulta = TextEditingController();
  List< Map<String, dynamic> > _resultadosConsulta = [];

  final TextEditingController _cicloUbicacionCtrl = TextEditingController();
  final TextEditingController _cicloLpnCtrl = TextEditingController();
  final TextEditingController _cicloSkuCtrl = TextEditingController();
  final TextEditingController _cicloLoteCtrl = TextEditingController();
  final TextEditingController _cicloVencimientoCtrl = TextEditingController();
  final TextEditingController _cicloCajasCtrl = TextEditingController();
  
  Color _colorBordeUbiCiclico = const Color(0xFFCBD5E1);
  String _msjUbiCiclico = 'Escanee o digite (Ej: C01N1)';
  Color _colorBordeSkuCiclico = const Color(0xFFCBD5E1);

  // Variables Módulo 4: Maestra
  final TextEditingController _txtMSku = TextEditingController();
  final TextEditingController _txtMEan = TextEditingController();
  final TextEditingController _txtMDesc = TextEditingController();
  final TextEditingController _txtMMarca = TextEditingController(text: 'ESTANDAR');
  final TextEditingController _txtMMult = TextEditingController(text: '1');
  final TextEditingController _txtMPeso = TextEditingController(text: '0.0');
  final TextEditingController _txtMAlto = TextEditingController(text: '0.0');
  final TextEditingController _txtMAncho = TextEditingController(text: '0.0');
  final TextEditingController _txtMLargo = TextEditingController(text: '0.0');
  String _mUnidadSeleccionada = 'UNIDAD';

  @override
  void initState() {
    super.initState();
    if (esBodegaPeru(bodegaActiva)) return;   // Perú: menú normal con su módulo; no se cargan datos de Chile
    _cargarAsnsActivos();
    _cargarMaestraUbicaciones();
    _cargarOVsPendientes();
    // Primero se recupera el trabajo en curso guardado en el teléfono y después se cargan las vacías
    _restaurarBorradores().whenComplete(_cargarUbicacionesVacias);
  }

  // ===================================================================
  // TRABAJO EN CURSO GUARDADO EN EL TELÉFONO
  // Nada se pierde al salir de una pantalla, al bloquear el teléfono, si el navegador recarga la
  // página o se vuelve a iniciar sesión. Se borra solo al terminar (enviar el reporte) o si el
  // operador presiona "Descartar".
  // ===================================================================
  Timer? _timerBorradores;
  bool _borradoresListos = false;   // no guardar nada antes de haber restaurado


  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (_borradoresListos) {
      _timerBorradores?.cancel();
      _timerBorradores = Timer(const Duration(milliseconds: 700), _guardarBorradores);
    }
  }


  Future<void> _restaurarBorradores() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawV = prefs.getString(_claveBorrador('VACIAS'));
      if (rawV != null) {
        final v = Map<String, dynamic>.from(jsonDecode(rawV) as Map);
        _vaciasVerificadas = {...((v['verificadas'] as List?) ?? [])};
        _vaciasConHallazgoRojo = {...((v['rojas'] as List?) ?? [])};
        final det = Map<String, dynamic>.from((v['detalle_rojas'] as Map?) ?? {});
        det.forEach((k, val) => _vaciasOcupadasDetalle[k] = val);
        _pasilloFiltro = (v['pasillo'] ?? 'TODOS').toString();
      }
      final rawS = prefs.getString(_claveBorrador('CICLICO_SKU'));
      if (rawS != null) {
        final c = Map<String, dynamic>.from(jsonDecode(rawS) as Map);
        _skuDirigidoActivo = (c['sku'] ?? '').toString();
        _txtSkuCiclicoDirigido.text = (c['texto'] ?? _skuDirigidoActivo).toString();
        _estadoAuditoriaPorId
          ..clear()
          ..addAll(Map<String, dynamic>.from((c['estados'] as Map?) ?? {})
              .map((k, val) => MapEntry(int.tryParse(k) ?? -1, val.toString()))
            ..remove(-1));
        _motivoIncidenciaPorId
          ..clear()
          ..addAll(Map<String, dynamic>.from((c['motivos'] as Map?) ?? {})
              .map((k, val) => MapEntry(int.tryParse(k) ?? -1, val.toString()))
            ..remove(-1));
        _itemsAuditadosSkuMemoria
          ..clear()
          ..addAll(Map<String, dynamic>.from((c['items'] as Map?) ?? {})
              .map((k, val) => MapEntry(int.tryParse(k) ?? -1, Map<String, dynamic>.from(val as Map)))
            ..remove(-1));
        _ubicacionesSkuDirigido = List<dynamic>.from((c['filas'] as List?) ?? []);
      }
      if (mounted && (rawV != null || rawS != null)) {
        super.setState(() {});
        final partes = [
          if (rawV != null) 'Ubicaciones vacías (${_vaciasVerificadas.length + _vaciasConHallazgoRojo.length} revisadas)',
          if (rawS != null) 'Conteo por SKU $_skuDirigidoActivo (${_estadoAuditoriaPorId.length} marcadas)',
        ];
        _notificar('Se recuperó su trabajo en curso: ${partes.join(' · ')}', color: const Color(0xFF1D4ED8));
      }
    } catch (e) {
      debugPrint('No se pudo recuperar el trabajo en curso: $e');
    } finally {
      _borradoresListos = true;
    }
  }


  @override
  void dispose() {
    _timerBorradores?.cancel();
    _guardarBorradores();   // último guardado al cerrar sesión
    _debounceSku?.cancel();
    super.dispose();
  }

  // ===================================================================
  // PERMISOS RF (columna modulos_rf de wms_usuarios, configurada desde el PC)
  // ===================================================================
  static const Map<int, List<String>> _permisosRfPorModulo = {
    0: ['RF_RECEPCION'],
    1: ['RF_PUTAWAY'],
    2: ['RF_REABASTECIMIENTO'],
    3: ['RF_CONSULTA', 'RF_INVENTARIO'],
    4: ['RF_RECEPCION'],
    5: ['RF_PICKING'],
    6: ['RF_INVENTARIO'],
    7: ['RF_INVENTARIO'],
    8: ['RF_PICKING'],
    9: ['RF_PICKING'],
    10: ['RF_RECEPCION', 'RF_TRASLADOS'],
    12: ['RF_PICKING'],
    13: ['RF_PICKING'],
    15: ['RF_INVENTARIO'],
    16: ['RF_INVENTARIO'],
    17: ['RF_INVENTARIO'],
    18: ['RF_INVENTARIO'],
    19: ['RF_INVENTARIO'],
  };


  /// Un permiso por módulo de la app. Al crear un módulo nuevo: agregarlo aquí y en
  /// la tabla wms_modulos_app (script 31) para que aparezca en los permisos del PC.
  /// Módulos que existen en Bodega Concepción (para TODOS los usuarios, incluido ADMIN).
  /// Para habilitar uno nuevo en Concepción basta con agregar su número aquí
  /// (ver la lista _permisoAppPorModulo de abajo) y marcarlo al usuario en el PC.
  static const Set<int> _modulosConcepcion = {
    10, // Recibir traslados de Santiago (APP_TRASLADOS)
    11, // Consulta de stock (APP_CONSULTA_STOCK)
    19, // Inventario Concepción (APP_INVENTARIO_CCP)
    // 0, // Recepción en andén (APP_RECEPCION): quitar las // para habilitarla
  };


  static const Map<int, String> _permisoAppPorModulo = {
    0: 'APP_RECEPCION',
    1: 'APP_ALMACENAMIENTO',
    2: 'APP_REABASTECIMIENTO',
    3: 'APP_STOCK_CONTEO',
    4: 'APP_MAESTRA',
    5: 'APP_PICKING_FARMACIA',
    6: 'APP_VACIAS',
    7: 'APP_CICLICO_SKU',
    8: 'APP_PACKING',
    9: 'APP_PICKING',
    10: 'APP_TRASLADOS',
    11: 'APP_CONSULTA_STOCK',
    12: 'APP_PICKING_OT',
    13: 'APP_CARGA_CAMION',
    14: 'APP_DESPACHO_EXPORT',
    15: 'APP_OCUPACION',
    16: 'APP_INVENTARIO_GENERAL',
    17: 'APP_CALIDAD_AQL',
    18: 'APP_INVENTARIO_PERU',
    19: 'APP_INVENTARIO_CCP',
  };


  // ===================================================================
  // MESAS DE PACKING (MESA 1 a MESA 6, QR "Mesa N" pegado en cada mesa)
  // ===================================================================
  static const int _cantidadMesasPacking = 6;


  /// Mensaje legible de un error de Supabase (las funciones wms_* responden "WMS: ...").
  bool _saliendoPorSesion = false;


  // ===================================================================
  // MÓDULO: UBICACIONES VACÍAS (1 TOQUE = VERDE | DOBLE TOQUE = OCUPADA CON MOTIVO OBLIGATORIO)
  // ===================================================================
  List _ubicacionesVacias = [];
  int _vaciasPickingSinStock = 0;   // ubicaciones de picking sin stock (dato, no se auditan)
  Set _vaciasVerificadas = {}; // 1 Toque: Verde (Realmente vacía)
  Set _vaciasConHallazgoRojo = {}; // Doble Toque: Reportada ocupada
  Map _vaciasOcupadasDetalle = {}; // Ubicación -> Detalle opcional (se limpia sola al ingresar a inventario)
  bool _cargandoVacias = false;
  String _pasilloFiltro = 'TODOS';


  // ===================================================================
  // MOTOR CENTRAL DE EXPORTACIÓN A EXCEL (.XLSX) Y PDF
  // ===================================================================
  bool _enviandoReporteVacias = false;


  // ===================================================================
  // MÓDULO 15: OCUPACIÓN DE BODEGA (medición semanal del % de uso)
  // 1 toque = VACÍA (0%) · doble toque = % de uso + familia/marca · piso = pallets por marca
  // ===================================================================
  Map<String, dynamic>? _ocupMedicion;
  List<Map<String, dynamic>> _ocupRacks = [];
  List<Map<String, dynamic>> _ocupZonas = [];
  List<String> _ocupMarcas = [];
  Map<String, dynamic>? _ocupResumen;
  bool _cargandoOcup = false;
  bool _ocupSoloPendientes = false;
  String _ocupPasillo = 'TODOS';
  final Set<String> _ocupGuardando = {};


  static const List<double> _ocupOpcionesPct = [0.1, 0.2, 0.25, 0.3, 0.4, 0.5, 0.6, 0.7, 0.75, 0.8, 0.9, 1.0];


  // ===================================================================
  // MÓDULO 16: INVENTARIO GENERAL (conteo total por pasillo asignado, conteo ciego)
  // Altura: escanear LPN + cajas · Picking: escanear producto + lote + cajas · o VACÍA.
  // Cualquier diferencia la reconteo OTRO usuario (lo decide el servidor).
  // ===================================================================
  Map<String, dynamic>? _invgenEvento;
  List<Map<String, dynamic>> _invgenTareas = [];
  bool _cargandoInvgen = false;
  bool _guardandoInvgen = false;
  bool _invgenVerHechas = false;
  String _invgenFiltroTipo = 'TODAS';
  Map<String, dynamic>? _invgenTarea;              // tarea que se está contando
  bool _invgenUbicacionValidada = false;
  bool? _invgenOcupada;                             // conteo ciego: lo responde el operador (null = aún no)
  final Map<int, List<Map<String, dynamic>>> _invgenBorradores = {};   // líneas por tarea (no se pierden al salir)
  final TextEditingController _txtInvgenUbic = TextEditingController();
  final TextEditingController _txtInvgenCodigo = TextEditingController();

  static const List<String> _invgenMotivosHallazgo = [
    'Pallet/producto sin ubicar en el WMS',
    'Estaba registrado en otra ubicación',
    'LPN sin etiqueta o ilegible',
    'Producto mezclado en el pallet',
    'Otro',
  ];


  // ===================================================================
  // MÓDULOS 18 y 19: INVENTARIO POR SEDE · Perú (esquema "peru", pe_*) y Concepción (esquema "ccp", cc_*). Script 83.
  // Mismo código para las dos sedes: cambia solo el prefijo de las funciones. Conteo ciego por ubicación:
  // escanear ubicación → escanear etiqueta del producto (SKU), código de barras o buscar por texto
  // → lote, vencimiento, cajas + sueltas. Sin nada: VACÍA. Reconteos los asigna el PC a otro usuario.
  // ===================================================================
  String _invPre = 'pe';                                   // 'pe' Perú · 'cc' Concepción
  Map<String, dynamic>? _peEvento;
  List<Map<String, dynamic>> _peTareas = [];
  bool _cargandoPe = false;
  bool _guardandoPe = false;
  bool _peVerHechas = false;
  Map<String, dynamic>? _peTarea;
  bool _peUbicacionValidada = false;
  // Picking OT a Concepción: foto ya subida por SKU + lote + fecha (no se vuelve a pedir en la misma OT)
  // y subidas de fotos que van en segundo plano mientras el operador completa el registro.
  final Map<String, String> _otFotoPorLote = {};
  final Map<String, Future<bool>> _otSubidasFoto = {};
  bool? _peOcupada;                                 // conteo ciego: lo responde el contador (null = aún no)
  final Map<int, List<Map<String, dynamic>>> _peBorradores = {};
  final TextEditingController _txtPeUbic = TextEditingController();
  final TextEditingController _txtPeCodigo = TextEditingController();


  // ===================================================================
  // MÓDULO 17: AUDITORÍA DE CALIDAD AQL (MIL-STD-105E) SOBRE STOCK EN RACK
  // El sistema sortea un SKU + lote (o el auditor escanea uno), muestra de dónde vino
  // (proveedor, OC, contenedor) y calcula la muestra. Rechazo: solo registra y avisa.
  // ===================================================================
  List<Map<String, dynamic>> _aqlLista = [];
  Map<String, dynamic>? _aqlActiva;
  bool _cargandoAql = false;
  bool _guardandoAql = false;
  int _aqlCriticos = 0, _aqlMayores = 0, _aqlMenores = 0;
  final Set<String> _aqlDefectos = {};
  String _aqlResultadoManual = 'AUTORIZADA';
  final TextEditingController _txtAqlCodigo = TextEditingController();
  final TextEditingController _txtAqlObs = TextEditingController();
  final TextEditingController _txtAqlMuestra = TextEditingController();

  static const List<String> _aqlNiveles = ['S-1', 'S-2', 'S-3', 'S-4', 'I', 'II', 'III', 'PERSONALIZADO'];
  static const Map<String, List<String>> _aqlTiposDefecto = {
    'CRÍTICO': ['Producto contaminado o con plagas', 'Producto vencido', 'Producto equivocado (no es el SKU)', 'Olor o aspecto anormal'],
    'MAYOR': ['Envase roto o perforado', 'Lote/vencimiento no coincide', 'Etiqueta faltante o ilegible', 'Cantidad por caja incorrecta',
              'Caja mojada o con humedad'],
    'MENOR': ['Caja abollada', 'Etiqueta mal pegada', 'Suciedad exterior', 'Film o embalaje dañado'],
  };


  // ===================================================================
  // MÓDULO 7: CONTEO CÍCLICO DIRIGIDO POR SKU (PERSISTENTE HASTA CERRAR CON PDF/EXCEL)
  // ===================================================================
  final TextEditingController _txtSkuCiclicoDirigido = TextEditingController();
  List<dynamic> _sugerenciasSkuDirigido = [];
  List<dynamic> _ubicacionesSkuDirigido = [];
  final Map<int, String> _estadoAuditoriaPorId = {};
  final Map<int, String> _motivoIncidenciaPorId = {};   // motivo obligatorio de cada INCIDENCIA
  final Map<int, Map<String, dynamic>> _itemsAuditadosSkuMemoria = {}; // Persiste todo hasta cerrar con PDF
  bool _buscandoSkuDirigido = false;
  bool _enviandoCiclicoSku = false;
  String _skuDirigidoActivo = '';


  // ===================================================================
  // MÓDULOS DE PICKING (NORMAL VS FARMACIA) + PACKING POR BULTOS
  // ===================================================================
  String _ovSeleccionadaKey = 'SIN_OV';
  Map? _ovCabeceraActiva;
  List _ovsCabecera = [];
  List _lineasOvFarmacia = [];
  final TextEditingController _txtBuscarOvPicking = TextEditingController();
  final TextEditingController _txtScanFarmacia = TextEditingController();
  bool _cargandoOv = false;


  // ---------------- RUTA DE PICKING (Bodega Santiago) ----------------
  // Cada pasillo se sube por un rack y se baja por el otro (el muro no deja pasar arriba):
  // sube H desde H-01-01 y baja G desde arriba hasta G-01-01; luego F sube / E baja,
  // D sube / C baja, B sube / A baja (termina junto a recepción y los andenes).
  static const List<String> _rutaRacks = ['H', 'G', 'F', 'E', 'D', 'C', 'B', 'A'];
  static final RegExp _reUbicRack = RegExp(r'^([A-H])-(\d{1,2})-(\d{1,2})$');


  // ---------------- OT A CONCEPCIÓN: PALLET LPN Y FOTO DE LA FECHA EN EL PICKING (script 38) ----------------
  Map<String, dynamic>? _otEstado;          // {lpn_abierto, pallets:[{lpn, estado, cajas, unidades, lineas}]}
  bool _otOcupado = false;
  // Picking OT por pasos: 1 OT → 2 pallet (escanear LPN) → 3 productos
  final TextEditingController _txtLpnOt = TextEditingController();
  bool _otBuscarOtra = false;


  // ===================================================================
  // MÓDULO 8: ESTACIÓN DE PACKING POR BULTOS / PALLET -> ENVÍA A FACTURACIÓN
  // ===================================================================
  String _ovPackingAuditKey = 'SIN_OV';
  Map? _ovPackingCabeceraActiva;
  List _lineasAuditoriaPacking = [];
  final Map _lpnConsolidadoMapa = {};
  // Pallets/LPN ya cerrados dentro de la misma OV. Cada LPN conserva sus SKU.
  final Map<String, List<Map<String, dynamic>>> _palletsPackingCerrados = {};
  final TextEditingController _txtBuscarOvPacking = TextEditingController();
  final TextEditingController _txtLpnConsolidadoPack = TextEditingController();
  final TextEditingController _txtComunaDespachoPack = TextEditingController(text: 'SANTIAGO');
  final TextEditingController _txtCantidadBultosPack = TextEditingController(text: '1');
  String _tipoEmpaquePack = 'BULTO';
  final TextEditingController _txtScanAuditoriaPack = TextEditingController();
  bool _cargandoAuditoriaPack = false;
  bool _guardandoPackingLpn = false;
  // 0: buscar orden, 1: solicitar LPN, 2: agregar productos al pallet.
  int _pasoPackingLpn = 0;
  int? _packingDraftId;
  bool _sincronizandoPacking = false;
  // Modo de packing: OV normal/farmacia = BULTOS (cuenta bultos y peso); traslado OT = PALLETS (LPN obligatorio)
  bool _packingEsTraslado = false;
  bool _cajaPorCajaPack = true;
  // Consulta de stock del operador (módulo 11)
  final TextEditingController _txtConsultaStockOp = TextEditingController();
  List<Map<String, dynamic>> _resConsultaStockOp = [];
  bool _buscandoStockOp = false;
  String _ultimaConsultaStockOp = '';   // traslados: cada caja escaneada se agrega de a 1 con su lote/fecha
  // Cierre con faltante (requiere motivo; el PC lo muestra como alerta)
  String? _motivoFaltantePack;
  bool _dialogoLotePackAbierto = false;
  // BULTOS: unidades verificadas por línea (id_detalle -> UN)
  final Map<int, int> _verificadoBultos = {};
  // BULTOS: lote y vencimiento confirmados por línea (id_detalle -> {"LOTE|DD-MM-AAAA": UN})
  final Map<int, Map<String, int>> _lotesVerificadosBultos = {};
  // Lotes del sistema por SKU (sin ubicaciones), para la lista desplegable
  final Map<String, List<Map<String, dynamic>>> _cacheLotesSistemaPacking = {};
  final TextEditingController _txtPesoRealPack = TextEditingController();


  List<Map<String, dynamic>> _ordenesEnMesa = [];
  String? _mesaPackingActiva;
  bool _cargandoMesa = false;


  // ===================================================================
  // ALMACENAMIENTO: historial del operador y reportes / correcciones
  // ===================================================================
  List<Map<String, dynamic>> _misAlmacenamientos = [];
  List<Map<String, dynamic>> _sugerenciasPutaway = [];

  bool _cargandoMisAlm = false;

  // ===================================================================
  // CONTROL DE STOCK: filas duplicadas (eliminar solo usuarios autorizados)
  // ===================================================================
  bool _puedeDepurarStock = false;

  // ===================================================================
  // MOVIMIENTO A PICKING: stock antiguo en ZONA-PICKING -> su ubicación real de nivel 01
  // ===================================================================
  List<Map<String, dynamic>> _stockZonaPickingSku = [];


  // ===================================================================
  // MÓDULO 14: DESPACHO EXPORTACIÓN (script 50) — ej. traslado Chile → Perú
  // Se elige el despacho (creado en el PC con su pedido) y se escanea cada LPN que sube.
  // El WMS lee del stock el SKU, lote, vencimiento y unidades y calcula cajas y displays.
  // ===================================================================
  List<Map<String, dynamic>> _despachos = [];
  Map<String, dynamic>? _despachoActivo; // wms_despacho_detalle
  bool _cargandoDespachos = false;
  bool _ocupadoDespacho = false;
  bool _verLpnsDespacho = false;
  final TextEditingController _txtScanDespacho = TextEditingController();
  final FocusNode _focoScanDespacho = FocusNode();

  // ===================================================================
  // MÓDULO 13: CARGA DE CAMIÓN (script 40)
  // Patente/contenedor -> se anclan OT u OV -> se escanea cada pallet o bulto al subirlo.
  // Al cerrar la carga la OT sale de Santiago (EN_TRANSITO_CCP). Las OV solo quedan registradas.
  // ===================================================================
  List<Map<String, dynamic>> _cargasCamion = [];
  Map<String, dynamic>? _cargaActiva;
  bool _cargandoCargas = false;
  bool _ocupadoCarga = false;
  final TextEditingController _txtOrdenCarga = TextEditingController();
  final TextEditingController _txtScanCarga = TextEditingController();
  final FocusNode _focoScanCarga = FocusNode();

  List<Map<String, dynamic>> _trasladosCcp = [];
  bool _cargandoTraslados = false;
  bool _guardandoTraslado = false;
  int _pasoTraslado = 0;
  Map<String, dynamic>? _trasladoActivo;
  Map<String, dynamic>? _palletTraslado;
  final Map<String, int> _recibidoTraslado = {}; // clave -> UN contadas (línea revisada)
  final Map<String, String> _loteRecibidoTraslado = {};
  final Map<String, String> _vencRecibidoTraslado = {};
  // Lotes adicionales de una línea (Santiago mandó cajas de otro lote/fecha): clave -> [{lote, venc, unidades}]
  final Map<String, List<Map<String, dynamic>>> _partesExtraTraslado = {};
  final TextEditingController _txtLpnTraslado = TextEditingController();
  final TextEditingController _txtScanTraslado = TextEditingController();


  @override
  Widget build(BuildContext context) {

    return WillPopScope(
      onWillPop: () async {
        // 1. Si está en el Paso 2 de Almacenamiento, regresar al Paso 1
        if (!_mostrarMenuCentral && _tabActual == 1 && _pasoAlmacenamiento == 2) {
          setState(() => _pasoAlmacenamiento = 1);
          return false;
        }
        // Recepción de traslados: volver un paso (pallet -> OT -> bandeja)
        if (!_mostrarMenuCentral && _tabActual == 10 && _pasoTraslado > 0) {
          if (_pasoTraslado == 2) {
            setState(() { _pasoTraslado = 1; _palletTraslado = null; });
          } else {
            _volverBandejaTraslados();
          }
          return false;
        }
        // Carga de camión: de la carga abierta vuelve a la lista de cargas
        if (!_mostrarMenuCentral && _tabActual == 13 && _cargaActiva != null) {
          _volverListaCargas();
          return false;
        }
        // Despacho exportación: del despacho abierto vuelve a la lista
        if (!_mostrarMenuCentral && _tabActual == 14 && _despachoActivo != null) {
          _volverListaDespachos();
          return false;
        }
        // Auditoría AQL: de la auditoría abierta vuelve a la lista (sigue EN CURSO)
        if (!_mostrarMenuCentral && _tabActual == 17 && _aqlActiva != null) {
          setState(() => _aqlActiva = null);
          return false;
        }
        // Inventario por sede: del conteo abierto vuelve a la lista (lo ingresado queda en el teléfono)
        if (!_mostrarMenuCentral && (_tabActual == 18 || _tabActual == 19) && _peTarea != null) {
          setState(() => _peTarea = null);
          return false;
        }
        // Inventario general: del conteo abierto vuelve a la lista (lo ingresado queda en borrador)
        if (!_mostrarMenuCentral && _tabActual == 16 && _invgenTarea != null) {
          setState(() => _invgenTarea = null);
          return false;
        }
        // 2. Si está dentro de cualquier módulo, regresar al Menú Principal sin perder datos
        if (!_mostrarMenuCentral) {
          setState(() => _mostrarMenuCentral = true);
          return false;
        }
        // 3. Si ya está en el Menú Principal, confirmar antes de cerrar la aplicación
        final salir = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('¿Salir de LUDIPEK WMS?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            content: const Text('¿Desea cerrar la aplicación? Sus conteos no enviados se perderán.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('PERMANECER EN LA APP'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('SALIR'),
              ),
            ],
          ),
        );
        return salir ?? false;
      },
      child: Scaffold(
        drawer: _construirDrawer(),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: Colors.white,
          title: Row(
            children: [
              const Icon(Icons.scanner_rounded, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('LUDIPEK WMS RF', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                    Text(
                      'OPERADOR: ${(usuarioActivo?['nombre_completo'] ?? usuarioActivo?['usuario'] ?? 'EN LÍNEA').toString().toUpperCase()} • ${bodegaActiva.toUpperCase()}',
                      style: const TextStyle(fontSize: 9, color: Color(0xFF93C5FD), fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            if (!_mostrarMenuCentral && (_tabActual == 0 || _tabActual == 1 || _tabActual == 2))
              IconButton(
                tooltip: 'Reportar un problema al supervisor',
                icon: const Icon(Icons.report_problem_rounded, color: Color(0xFFFBBF24)),
                onPressed: _dialogoReporteOperador,
              ),
            if (!_mostrarMenuCentral)
              IconButton(
                tooltip: 'Volver al Menú Principal',
                icon: const Icon(Icons.home_rounded, color: Colors.white),
                onPressed: () => setState(() => _mostrarMenuCentral = true),
              ),
            Container(
              margin: const EdgeInsets.only(right: 12),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xFFD1FAE5), borderRadius: BorderRadius.circular(6)),
              child: const Text('ONLINE', style: TextStyle(color: Color(0xFF065F46), fontSize: 10, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        body: _mostrarMenuCentral ? _construirMenuCentral() : _vistaPorIndice(_tabActual),
        // En la revisión de un pallet de traslado la lupa tapaba el botón RECIBIR PALLET: ahí no se muestra.
        floatingActionButton: (_tabActual == 10 && _pasoTraslado == 2 && !_mostrarMenuCentral) ? null : FloatingActionButton(
          onPressed: _abrirConsultaUniversal,
          backgroundColor: const Color(0xFF1D4ED8),
          foregroundColor: Colors.white,
          tooltip: 'Consulta Universal (LPN, SKU, Ubi)',
          elevation: 4,
          child: const Icon(Icons.search_rounded, size: 28),
        ),
      ),
    );
  }
}

