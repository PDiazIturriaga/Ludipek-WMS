// Pantalla de inicio (splash) y login.
// Parte de main.dart (se movió tal cual desde main.dart).
part of '../main.dart';

class SplashScreenLudipek extends StatefulWidget {
  const SplashScreenLudipek({super.key});

  @override
  State<SplashScreenLudipek> createState() => _SplashScreenLudipekState();
}

class _SplashScreenLudipekState extends State<SplashScreenLudipek> {
  int _faseAnimacion = 0; // 0 = Negro, 1 = Gato, 2 = Logo Ludipek

  @override
  void initState() {
    super.initState();
    _iniciarSecuenciaCinematografica();
  }

  Future<void> _iniciarSecuenciaCinematografica() async {
    // 1. Pequeña pausa en negro antes de empezar
    await Future.delayed(const Duration(milliseconds: 400));
    
    // 2. FASE 1: Aparece el gatito animado
    if (mounted) setState(() => _faseAnimacion = 1);
    
    // Esperamos 3.5 segundos viendo al gato hacer su gracia
    await Future.delayed(const Duration(milliseconds: 3500));
    
    // 3. FASE 2: El gato se desvanece y aparece el logo de Ludipek
    if (mounted) setState(() => _faseAnimacion = 2);

    // Esperamos 2.5 segundos con el logo brillando
    await Future.delayed(const Duration(milliseconds: 2500));

    // 4. Transición suave y profesional hacia el Login
    if (mounted) {
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 1000), // Transición lenta y elegante
          pageBuilder: (_, __, ___) => const LoginScreenLudipek(),
          transitionsBuilder: (_, animacion, __, hijo) {
            return FadeTransition(opacity: animacion, child: hijo);
          },
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A), // Fondo azul muy oscuro
      body: Stack(
        alignment: Alignment.center,
        children: [
          // ==========================================
          // FASE 1: EL GATITO ANIMADO
          // ==========================================
          AnimatedOpacity(
            duration: const Duration(milliseconds: 800),
            opacity: _faseAnimacion == 1 ? 1.0 : 0.0,
            child: AnimatedScale(
              duration: const Duration(milliseconds: 800),
              scale: _faseAnimacion == 1 ? 1.0 : 0.6,
              curve: Curves.easeOutBack,
              child: SizedBox(
                width: double.infinity, // <--- ESTO CENTRA TODO EL BLOQUE
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center, // <--- ASEGURA CENTRADO HORIZONTAL
                  children: [
                    // ✅ CORRECTO
                      Image.asset(
                      'assets/gato.gif',
                      height: 220,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Image.network(
                        'https://media.giphy.com/media/v1.Y2lkPTc5MGI3NjExYXA4bGJxZmJ4cnI0dGE2cmE0a2U3b3E2OWMxa2I3YnF3MmhzMGs5ayZlcD12MV9pbnRlcm5hbF9naWZfYnlfaWQmY3Q9Zw/VbnUQpnihPSIgIXuZv/giphy.gif',
                        height: 220,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.pets_rounded,
                          size: 110,
                          color: Color(0xFF3B82F6),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Preparando inventario...',
                      style: TextStyle(
                        color: Color(0xFF64748B), 
                        fontSize: 16, 
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2
                      ),
                      textAlign: TextAlign.center, // <--- CENTRA EL TEXTO
                    ),
                    const SizedBox(height: 10),
                    const SizedBox(
                      width: 100,
                      child: LinearProgressIndicator(
                        color: Color(0xFF3B82F6),
                        backgroundColor: Color(0xFF1E293B),
                      ),
                    )
                  ],
                ),
              ),
            ),
          ),

          // ==========================================
          // FASE 2: EL LOGO DE LUDIPEK WMS
          // ==========================================
          AnimatedOpacity(
            duration: const Duration(milliseconds: 1200),
            opacity: _faseAnimacion == 2 ? 1.0 : 0.0,
            child: AnimatedScale(
              duration: const Duration(milliseconds: 1200),
              scale: _faseAnimacion == 2 ? 1.0 : 0.5,
              curve: Curves.elasticOut,
              child: SizedBox(
                width: double.infinity, // <--- ESTO CENTRA TODO EL BLOQUE
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center, // <--- ASEGURA CENTRADO HORIZONTAL
                  children: [
                    Container(
                      width: 160,
                      height: 160,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(32),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF3B82F6).withOpacity(0.5),
                            blurRadius: 40,
                            spreadRadius: 5,
                          ),
                        ],
                      ),
                      child: Image.asset(
                        'assets/logo.png',
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.warehouse_rounded, 
                          size: 80, 
                          color: Color(0xFF1D4ED8)
                        ),
                      ),
                    ),
                    const SizedBox(height: 30),
                    const Text(
                      'LUDIPEK WMS',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2.5,
                      ),
                      textAlign: TextAlign.center, // <--- CENTRA EL TEXTO
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'TERMINAL DE RADIOFRECUENCIA',
                      style: TextStyle(
                        color: Color(0xFF3B82F6),
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                      textAlign: TextAlign.center, // <--- CENTRA EL TEXTO
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =====================================================================
// PANTALLA DE LOGIN DE USUARIOS CON SELECCIÓN DE BODEGA
// =====================================================================
class LoginScreenLudipek extends StatefulWidget {
  const LoginScreenLudipek({super.key});

  @override
  State<LoginScreenLudipek> createState() => _LoginScreenLudipekState();
}

class _LoginScreenLudipekState extends State<LoginScreenLudipek> {
  final TextEditingController _userCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  String _bodegaSeleccionada = bodegaActiva;
  bool _isLoading = false;

  Future<void> _iniciarSesion() async {
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text.trim();

    if (user.isEmpty || pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ingrese usuario y contraseña.'), backgroundColor: Colors.orange),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      // La contraseña se valida en el servidor. Con el script 24 además se VINCULA la sesión de
      // Supabase de este dispositivo al operador: desde ahí la base sabe quién opera (no se le cree al celular).
      dynamic res;
      try {
        await asegurarSesionSupabase();
        res = await supabase.rpc('wms_iniciar_sesion',
            params: {'p_usuario': user, 'p_password': pass, 'p_dispositivo': 'RF $_bodegaSeleccionada · v$kVersionApp'});
      } catch (e) {
        debugPrint('Sesión verificada no disponible, login clásico: $e');
        res = await supabase.rpc('wms_login', params: {'p_usuario': user, 'p_password': pass});
      }

      if (res == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Credenciales incorrectas.'), backgroundColor: Colors.red),
        );
        return;
      }
      final usr = Map<String, dynamic>.from(res as Map);
      if (usr['error'] == 'USUARIO_INACTIVO') {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Usuario inactivo. Contacte a Gerencia.'), backgroundColor: Colors.red),
        );
        return;
      }

      final rolUsr = (usr['rol'] ?? 'OPERADOR').toString().trim().toUpperCase();
      final bodegaAsignada = (usr['bodega'] ?? 'Bodega Santiago').toString().trim();
      final esUsuarioPeru = esBodegaPeru(bodegaAsignada);
      final tieneAccesoGlobal = !esUsuarioPeru &&
          (rolUsr.contains('ADMIN') ||
              bodegaAsignada.toUpperCase().contains('AMBAS') ||
              bodegaAsignada.toUpperCase().contains('TODAS'));

      // BLOQUEO ESTRICTO: Si es de Santiago y eligió Concepción (o viceversa), no lo deja entrar
      if (!esUsuarioPeru && !tieneAccesoGlobal && bodegaAsignada.toUpperCase() != _bodegaSeleccionada.toUpperCase()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'ACCESO DENEGADO: Tu usuario pertenece exclusivamente a $bodegaAsignada.',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            backgroundColor: const Color(0xFFB91C1C),
            duration: const Duration(seconds: 4),
          ),
        );
        return;
      }

      final minima = await versionMinimaServidor();
      if (versionDesactualizada(minima)) {
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('Actualice la aplicación', style: TextStyle(fontWeight: FontWeight.bold)),
            content: Text('Esta versión ($kVersionApp) ya no está permitida; se requiere $minima o superior.\n\n'
                'Cierre esta pestaña y abra de nuevo el enlace de la app (en PC: Ctrl + F5).'),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ENTENDIDO'))],
          ),
        );
        return;
      }

      usuarioActivo = usr;
      // Perú opera solo Perú (sin importar el rol)
      bodegaActiva = esUsuarioPeru ? kBodegaPeru : (tieneAccesoGlobal ? _bodegaSeleccionada : bodegaAsignada);

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const TerminalRfScreen()),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error de red: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.pets_rounded, size: 80, color: isDark ? Colors.white : const Color(0xFF1D4ED8)),
                Text('Versión $kVersionApp', style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                const SizedBox(height: 16),
                Text(
                  'INICIAR SESIÓN',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: isDark ? Colors.white : const Color(0xFF0F172A)),
                ),
                const Text('LUDIPEK WMS', style: TextStyle(fontSize: 14, color: Colors.grey)),
                const SizedBox(height: 32),
                TextField(
                  controller: _userCtrl,
                  decoration: const InputDecoration(labelText: 'Usuario / RUT', prefixIcon: Icon(Icons.person)),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Contraseña', prefixIcon: Icon(Icons.lock)),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  value: _bodegaSeleccionada,
                  decoration: const InputDecoration(
                    labelText: 'Seleccionar Bodega a Operar',
                    prefixIcon: Icon(Icons.warehouse_rounded, color: Color(0xFF1D4ED8)),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'Bodega Santiago', child: Text('BODEGA SANTIAGO (CD CENTRAL)')),
                    DropdownMenuItem(value: 'Bodega Concepcion', child: Text('BODEGA CONCEPCIÓN (CCP)')),
                    DropdownMenuItem(value: 'Bodega Peru', child: Text('BODEGA PERÚ (INVENTARIO)')),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _bodegaSeleccionada = val);
                  },
                ),
                const SizedBox(height: 28),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white),
                    onPressed: _isLoading ? null : _iniciarSesion,
                    icon: _isLoading
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.login),
                    label: Text(_isLoading ? 'VERIFICANDO...' : 'INGRESAR A ${_bodegaSeleccionada.toUpperCase()}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
