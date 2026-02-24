import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

void main() {
  runApp(const MaterialApp(home: LedControllerPage()));
}

class LedControllerPage extends StatefulWidget {
  const LedControllerPage({super.key});

  @override
  State<LedControllerPage> createState() => _LedControllerPageState();
}

class _LedControllerPageState extends State<LedControllerPage> {
  // Variáveis de Estado
  List<ScanResult> _scanResults = [];
  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _writableCharacteristic;

  bool _isScanning = false;
  double _currentSliderValue = 0;
  String _status = "Toque em buscar para iniciar";

  @override
  void initState() {
    super.initState();

    // Monitora se o Bluetooth do celular está ligado
    FlutterBluePlus.adapterState.listen((BluetoothAdapterState state) {
      if (state != BluetoothAdapterState.on) {
        setState(() => _status = "Bluetooth desligado");
      }
    });

    // Atualiza a lista sempre que encontrar algo novo
    FlutterBluePlus.onScanResults.listen((results) {
      setState(() {
        _scanResults = results;
      });
    });
  }

  // 1. ESCANEAR
  void startScan() async {
    setState(() {
      _isScanning = true;
      _status = "Escaneando...";
      _scanResults.clear(); // Limpa a lista anterior
    });

    try {
      // Escaneia por 5 segundos sem filtro (pega tudo)
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 5));
    } catch (e) {
      setState(() => _status = "Erro no scan: $e");
    }

    Future.delayed(const Duration(seconds: 5), () {
      if (mounted) {
        setState(() {
          _isScanning = false;
          _status = _scanResults.isEmpty
              ? "Nenhum dispositivo encontrado"
              : "Selecione o ESP32:";
        });
      }
    });
  }

  // 2. CONECTAR E BUSCAR PORTA DE ESCRITA
  void _connectToDevice(BluetoothDevice device) async {
    await FlutterBluePlus.stopScan();

    setState(() => _status = "Conectando a ${device.platformName}...");

    try {
      await device.connect();

      setState(() => _status = "Descobrindo serviços...");
      List<BluetoothService> services = await device.discoverServices();

      BluetoothCharacteristic? foundCharacteristic;

      // Caça automática: Procura a primeira característica que aceita escrita
      for (var service in services) {
        for (var c in service.characteristics) {
          // Aceita WRITE (com resposta) ou WRITE_NO_RESPONSE (rápido)
          if (c.properties.write || c.properties.writeWithoutResponse) {
            foundCharacteristic = c;
            break;
          }
        }
        if (foundCharacteristic != null) break;
      }

      if (foundCharacteristic != null) {
        setState(() {
          _connectedDevice = device;
          _writableCharacteristic = foundCharacteristic;
          _status = "Conectado!";
          _currentSliderValue = 0;
        });
      } else {
        await device.disconnect();
        setState(() => _status = "Dispositivo sem permissão de escrita.");
      }
    } catch (e) {
      setState(() => _status = "Falha ao conectar: $e");
    }
  }

  // 3. ENVIAR DADOS (Rápido para LED)
  void _sendPWM(double value) async {
    if (_writableCharacteristic == null) return;

    int intValue = value.toInt(); // 0 a 255
    try {
      // Tenta modo RÁPIDO (sem confirmação) para o slider não travar
      // Requer NIMBLE_PROPERTY::WRITE_NR no ESP32
      await _writableCharacteristic!.write([intValue], withoutResponse: true);
    } catch (e) {
      // Se der erro (o ESP32 não suportar), tenta com confirmação
      try {
        await _writableCharacteristic!.write([
          intValue,
        ], withoutResponse: false);
      } catch (e2) {
        print("Erro de envio: $e2");
      }
    }
  }

  // 4. DESCONECTAR
  void _disconnect() async {
    if (_connectedDevice != null) {
      await _connectedDevice!.disconnect();
    }
    setState(() {
      _connectedDevice = null;
      _writableCharacteristic = null;
      _status = "Desconectado";
      _scanResults.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("ESP32 PWM Control")),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            color: Colors.amber[100],
            width: double.infinity,
            child: Text(
              _status,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.brown[900]),
            ),
          ),

          if (_connectedDevice != null) ...[
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    "Controlando: ${_connectedDevice!.platformName}",
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 30),

                  Icon(
                    Icons.lightbulb,
                    size: 100,
                    color: Colors.amber.withOpacity(_currentSliderValue / 255),
                  ), // Ícone muda brilho

                  const SizedBox(height: 20),
                  Text("Brilho: ${_currentSliderValue.toInt()}"),

                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Slider(
                      value: _currentSliderValue,
                      min: 0,
                      max: 255, // VOLTOU PARA 255
                      divisions: 255,
                      label: _currentSliderValue.round().toString(),
                      onChanged: (double value) {
                        setState(() => _currentSliderValue = value);
                        _sendPWM(value);
                      },
                    ),
                  ),
                  const SizedBox(height: 40),
                  ElevatedButton(
                    onPressed: _disconnect,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text("Desconectar"),
                  ),
                ],
              ),
            ),
          ] else ...[
            Expanded(
              child: ListView.separated(
                itemCount: _scanResults.length,
                separatorBuilder: (c, i) => const Divider(),
                itemBuilder: (context, index) {
                  final result = _scanResults[index];
                  final name = result.device.platformName.isNotEmpty
                      ? result.device.platformName
                      : "Dispositivo (${result.device.remoteId})";

                  return ListTile(
                    title: Text(
                      name,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(result.device.remoteId.toString()),
                    trailing: ElevatedButton(
                      child: const Text("Conectar"),
                      onPressed: () => _connectToDevice(result.device),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20.0),
              child: ElevatedButton(
                onPressed: _isScanning ? null : startScan,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 50),
                ),
                child: _isScanning
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text("BUSCAR ESP32"),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
