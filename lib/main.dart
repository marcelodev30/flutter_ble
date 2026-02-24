import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  runApp(
    const MaterialApp(
      home: InfusionPumpPage(),
      debugShowCheckedModeBanner: false,
    ),
  );
}

class InfusionPumpPage extends StatefulWidget {
  const InfusionPumpPage({super.key});

  @override
  State<InfusionPumpPage> createState() => _InfusionPumpPageState();
}

class _InfusionPumpPageState extends State<InfusionPumpPage> {
  List<ScanResult> _scanResults = [];
  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _writableCharacteristic;

  bool _isScanning = false;
  String _status = "Aguardando conexão...";

  // Variáveis da Bomba de Infusão
  double _flowRate = 0; // Vai de 0 a 100 (representa %)
  bool _isInfusing = false; // Controle de Play/Pause

  // Limites físicos do seu motor
  final int _minPWM = 210; // Força mínima para o motor começar a girar
  final int _maxPWM = 255;

  @override
  void initState() {
    super.initState();
    FlutterBluePlus.adapterState.listen((state) {
      if (state == BluetoothAdapterState.off) {
        setState(() => _status = "Bluetooth desligado!");
      }
    });
    FlutterBluePlus.onScanResults.listen((results) {
      if (mounted) setState(() => _scanResults = results);
    });
  }

  Future<bool> _requestAndroidPermissions() async {
    if (Platform.isAndroid) {
      Map<Permission, PermissionStatus> statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.location,
      ].request();

      if (statuses[Permission.bluetoothScan]!.isDenied ||
          statuses[Permission.bluetoothConnect]!.isDenied ||
          statuses[Permission.location]!.isDenied) {
        setState(() => _status = "Permissões negadas.");
        return false;
      }
    }
    return true;
  }

  void startScan() async {
    bool hasPermissions = await _requestAndroidPermissions();
    if (!hasPermissions) return;

    if (await FlutterBluePlus.adapterState.first != BluetoothAdapterState.on) {
      setState(() => _status = "Ative o Bluetooth.");
      return;
    }

    setState(() {
      _isScanning = true;
      _status = "Buscando equipamento...";
      _scanResults.clear();
    });

    await FlutterBluePlus.stopScan();

    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 10),
        androidUsesFineLocation: true,
      );
    } catch (e) {
      setState(() => _status = "Erro: $e");
    }

    Future.delayed(const Duration(seconds: 10), () {
      if (mounted) {
        setState(() {
          _isScanning = false;
          _status = _scanResults.isEmpty
              ? "Nenhum equipamento encontrado."
              : "Selecione o equipamento:";
        });
      }
    });
  }

  void _connectToDevice(BluetoothDevice device) async {
    await FlutterBluePlus.stopScan();
    setState(() => _status = "Conectando...");

    try {
      await device.connect();
      List<BluetoothService> services = await device.discoverServices();
      BluetoothCharacteristic? foundChar;

      for (var s in services) {
        for (var c in s.characteristics) {
          if (c.properties.write || c.properties.writeWithoutResponse) {
            foundChar = c;
            break;
          }
        }
        if (foundChar != null) break;
      }

      if (foundChar != null) {
        setState(() {
          _connectedDevice = device;
          _writableCharacteristic = foundChar;
          _status = "Equipamento Pronto";
          _flowRate = 0;
          _isInfusing = false;
        });
      } else {
        await device.disconnect();
        setState(() => _status = "Falha de compatibilidade.");
      }
    } catch (e) {
      setState(() => _status = "Erro ao conectar.");
    }
  }

  // --- LÓGICA DE MAPEAMENTO (O SEGREDO DO MOTOR) ---
  void _applyMotorPower() {
    if (_writableCharacteristic == null) return;

    int pwmValue = 0;

    // Só envia energia se estiver em "Play" e a taxa for maior que 0
    if (_isInfusing && _flowRate > 0) {
      // Mapeia 1-100% para 210-255 PWM
      pwmValue = _minPWM + ((_flowRate / 100) * (_maxPWM - _minPWM)).round();
    }

    _sendPWM(pwmValue);
  }

  void _sendPWM(int value) async {
    try {
      await _writableCharacteristic!.write([value], withoutResponse: true);
    } catch (e) {
      try {
        await _writableCharacteristic!.write([value], withoutResponse: false);
      } catch (e2) {
        debugPrint("Erro: $e2");
      }
    }
  }

  void _disconnect() async {
    _sendPWM(0); // Garante que o motor pare antes de desconectar
    if (_connectedDevice != null) await _connectedDevice!.disconnect();
    setState(() {
      _connectedDevice = null;
      _writableCharacteristic = null;
      _status = "Desconectado";
      _isInfusing = false;
      _flowRate = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Cores estilo equipamento médico
    const Color medTeal = Color(0xFF008080);
    const Color medDark = Color(0xFF1E293B);

    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        title: const Text("Sistema de Infusão"),
        backgroundColor: medTeal,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        children: [
          // Barra de status superior
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 8),
            color: medDark,
            child: Text(
              _status.toUpperCase(),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.greenAccent,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
          ),

          if (_connectedDevice != null) ...[
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    // TELA LCD DIGITAL
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(30),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(color: medTeal, width: 3),
                        boxShadow: [
                          BoxShadow(
                            color: medTeal.withOpacity(0.3),
                            blurRadius: 15,
                            spreadRadius: 5,
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          Text(
                            "TAXA DE FLUXO",
                            style: TextStyle(
                              color: Colors.grey[400],
                              fontSize: 16,
                              letterSpacing: 2,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                _flowRate.toInt().toString(),
                                style: TextStyle(
                                  color: _isInfusing
                                      ? Colors.greenAccent
                                      : Colors.white,
                                  fontSize: 80,
                                  fontWeight: FontWeight.bold,
                                  fontFamily:
                                      'monospace', // Dá um ar mais digital
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                "%",
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 30,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            _isInfusing ? "INFUSÃO EM ANDAMENTO" : "PAUSADO",
                            style: TextStyle(
                              color: _isInfusing
                                  ? Colors.greenAccent
                                  : Colors.redAccent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // CONTROLES DE AJUSTE (+ e -)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _buildAdjustButton(Icons.remove, () {
                          setState(
                            () => _flowRate = (_flowRate - 5).clamp(0, 100),
                          );
                          _applyMotorPower();
                        }),
                        _buildAdjustButton(Icons.add, () {
                          setState(
                            () => _flowRate = (_flowRate + 5).clamp(0, 100),
                          );
                          _applyMotorPower();
                        }),
                      ],
                    ),

                    // SLIDER PARA AJUSTE RÁPIDO
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: medTeal,
                        thumbColor: medTeal,
                        trackHeight: 10,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 15,
                        ),
                      ),
                      child: Slider(
                        value: _flowRate,
                        min: 0,
                        max: 100,
                        divisions: 100,
                        onChanged: (val) {
                          setState(() => _flowRate = val);
                          _applyMotorPower();
                        },
                      ),
                    ),

                    // BOTÕES DE AÇÃO (START / STOP)
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () {
                              setState(() => _isInfusing = !_isInfusing);
                              _applyMotorPower();
                            },
                            icon: Icon(
                              _isInfusing ? Icons.pause : Icons.play_arrow,
                              size: 30,
                            ),
                            label: Text(
                              _isInfusing ? "PAUSAR" : "INICIAR",
                              style: const TextStyle(fontSize: 18),
                            ),
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 20),
                              backgroundColor: _isInfusing
                                  ? Colors.orange
                                  : Colors.green,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    // DESCONECTAR
                    TextButton.icon(
                      onPressed: _disconnect,
                      icon: const Icon(
                        Icons.power_settings_new,
                        color: Colors.red,
                      ),
                      label: const Text(
                        "Desligar Equipamento",
                        style: TextStyle(color: Colors.red),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ] else ...[
            // TELA DE SCAN
            Expanded(
              child: ListView.builder(
                itemCount: _scanResults.length,
                itemBuilder: (context, index) {
                  final result = _scanResults[index];
                  final name = result.device.platformName.isNotEmpty
                      ? result.device.platformName
                      : "Hardware Desconhecido";
                  return Card(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: ListTile(
                      leading: const Icon(
                        Icons.medical_services_outlined,
                        color: medTeal,
                        size: 30,
                      ),
                      title: Text(
                        name,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: const Text("Equipamento pronto para parear"),
                      trailing: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: medTeal,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => _connectToDevice(result.device),
                        child: const Text("CONECTAR"),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20.0),
              child: ElevatedButton.icon(
                onPressed: _isScanning ? null : startScan,
                icon: _isScanning
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.search),
                label: Text(
                  _isScanning ? "BUSCANDO..." : "PROCURAR BOMBA DE INFUSÃO",
                  style: const TextStyle(fontSize: 16),
                ),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 60),
                  backgroundColor: medDark,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // Widget auxiliar para os botões de + e -
  Widget _buildAdjustButton(IconData icon, VoidCallback onPressed) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(50),
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.grey.withOpacity(0.3),
              blurRadius: 5,
              spreadRadius: 2,
            ),
          ],
          border: Border.all(color: Colors.grey[300]!),
        ),
        child: Icon(icon, size: 35, color: const Color(0xFF008080)),
      ),
    );
  }
}
