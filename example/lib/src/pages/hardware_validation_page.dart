import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../hardware/case_model.dart';
import '../hardware/protocol_registry.dart';
import '../hardware/sha256.dart';
import '../transport/hardware_printer_transport.dart';

/// Recorded validation execution state for a single case.
class CaseExecutionRecord {
  final HardwareValidationCase testCase;
  final Uint8List? generatedBytes;
  final String? generatedSha256;
  final bool? isGoldenMatch;
  CaseResultStatus status;
  String? level2;
  String? level3;
  WriteDiagnosticInfo? diagnosticInfo;
  String? scannedPayload;
  String? notes;
  DateTime? executedAt;

  CaseExecutionRecord({
    required this.testCase,
    this.generatedBytes,
    this.generatedSha256,
    this.isGoldenMatch,
    this.status = CaseResultStatus.notTested,
    this.level2,
    this.level3,
    this.diagnosticInfo,
    this.scannedPayload,
    this.notes,
    this.executedAt,
  });
}

/// Universal Hardware Validation Test Bench supporting all 9 Portakal Protocols.
class HardwareValidationPage extends StatefulWidget {
  final HardwarePrinterTransport transport;
  final String targetDeviceName;

  /// Initial protocol and optional approved template case for that protocol.
  /// A custom case must use a distinct ID from the canonical suite cases.
  final ValidationProtocol? initialProtocol;
  final HardwareValidationCase? customCase;

  const HardwareValidationPage({
    super.key,
    required this.transport,
    this.targetDeviceName = 'Printer0001-328F',
    this.initialProtocol,
    this.customCase,
  }) : assert(customCase == null || initialProtocol != null);

  @override
  State<HardwareValidationPage> createState() => _HardwareValidationPageState();
}

class _HardwareValidationPageState extends State<HardwareValidationPage> {
  ValidationProtocol _activeProtocol = ValidationProtocol.escpos;

  final List<DiscoveredPrinter> _discoveredPrinters = [];
  DiscoveredPrinter? _selectedPrinter;
  bool _isScanning = false;
  bool _operationInProgress = false;
  int _selectionGeneration = 0;
  int _printerStreamRevision = 0;
  StreamSubscription<List<DiscoveredPrinter>>? _printerSubscription;
  bool _isConnecting = false;
  String _connectionStatus = 'Disconnected';

  // Preserve results per physical device, protocol and case. Never export a
  // result obtained on printer A as evidence for printer B.
  final Map<String?, Map<ValidationProtocol, Map<String, CaseExecutionRecord>>>
      _recordsByPrinter = {};
  CaseExecutionRecord? _lastActiveRecord;
  bool _overrideUnsupportedProbe = false;

  final TextEditingController _scanInputController = TextEditingController();

  ProtocolValidationSuite get _currentSuite =>
      ProtocolRegistry.getSuite(_activeProtocol);

  bool get _controlsLocked => _operationInProgress || _isScanning;

  Iterable<HardwareValidationCase> _casesFor(
    ProtocolValidationSuite suite,
  ) sync* {
    final custom = widget.customCase;
    if (custom != null &&
        widget.initialProtocol == suite.protocol &&
        !suite.cases.any((c) => c.id == custom.id)) {
      yield custom;
    }
    yield* suite.cases;
  }

  Map<ValidationProtocol, Map<String, CaseExecutionRecord>> _recordsFor(
    String? printerId,
  ) =>
      _recordsByPrinter.putIfAbsent(
        printerId,
        () => {
          for (final suite in ProtocolRegistry.allSuites)
            suite.protocol: {
              for (final c in _casesFor(suite))
                c.id: CaseExecutionRecord(
                  testCase: c,
                  status: c.isSupportedInSdk
                      ? CaseResultStatus.notTested
                      : CaseResultStatus.notSupportedSdk,
                  level2: c.isSupportedInSdk ? 'N/T' : 'N/S-SDK',
                  level3: c.isSupportedInSdk ? 'N/T' : 'N/S-SDK',
                ),
            },
        },
      );

  Map<String, CaseExecutionRecord> get _currentRecords =>
      _recordsFor(_selectedPrinter?.id)[_activeProtocol]!;

  void _clearActiveVerification() {
    _lastActiveRecord = null;
    _scanInputController.clear();
    _overrideUnsupportedProbe = false;
  }

  void _selectPrinter(DiscoveredPrinter? printer) {
    if (_selectedPrinter?.id != printer?.id ||
        (_selectedPrinter?.isConnected == true &&
            printer?.isConnected != true)) {
      _selectionGeneration++;
      _clearActiveVerification();
    }
    _selectedPrinter = printer;
    _connectionStatus =
        printer?.isConnected == true ? 'Connected' : 'Disconnected';
  }

  bool _isCurrentTransport(HardwarePrinterTransport transport) =>
      mounted && identical(widget.transport, transport);

  bool _beginOperation() {
    if (_operationInProgress) return false;
    setState(() => _operationInProgress = true);
    return true;
  }

  void _finishOperation() {
    if (mounted) setState(() => _operationInProgress = false);
  }

  DiscoveredPrinter? _findPrinter(String id) {
    for (final printer in _discoveredPrinters) {
      if (printer.id == id) return printer;
    }
    return null;
  }

  void _refreshDiscoveredPrinter(DiscoveredPrinter printer) {
    final index = _discoveredPrinters.indexWhere((p) => p.id == printer.id);
    if (index >= 0) _discoveredPrinters[index] = printer;
  }

  bool get _isProbeFailed {
    final probeId = _currentSuite.capabilityProbeCaseId;
    final probeRecord = _currentRecords[probeId];
    return probeRecord?.status == CaseResultStatus.notSupportedDevice ||
        probeRecord?.status == CaseResultStatus.fail;
  }

  @override
  void initState() {
    super.initState();
    _activeProtocol = widget.initialProtocol ?? ValidationProtocol.escpos;
    _listenToTransport();
  }

  void _listenToTransport() {
    final transport = widget.transport;
    _printerSubscription = transport.printersStream.listen(
      (printers) {
        if (!_isCurrentTransport(transport)) return;
        setState(() {
          _printerStreamRevision++;
          _discoveredPrinters
            ..clear()
            ..addAll(printers);
          final selected = _selectedPrinter;
          if (selected == null) {
            for (final p in _discoveredPrinters) {
              if (p.name.contains(widget.targetDeviceName)) {
                _selectPrinter(p);
                break;
              }
            }
          } else {
            // An absent printer must not retain a stale connected flag.
            _selectPrinter(
              _findPrinter(selected.id) ??
                  selected.copyWith(isConnected: false),
            );
          }
          if (_isScanning) _connectionStatus = 'Scanning';
        });
      },
      onError: (Object error) {
        if (!_isCurrentTransport(transport)) return;
        setState(() {
          _printerStreamRevision++;
          _discoveredPrinters.clear();
          _selectPrinter(_selectedPrinter?.copyWith(isConnected: false));
          _connectionStatus = 'Discovery Error: $error';
        });
      },
    );
  }

  @override
  void didUpdateWidget(covariant HardwareValidationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.transport, widget.transport)) {
      unawaited(_printerSubscription?.cancel());
      _discoveredPrinters.clear();
      _recordsByPrinter.clear();
      _selectPrinter(null);
      _isScanning = false;
      _isConnecting = false;
      _listenToTransport();
    }
    if (oldWidget.initialProtocol != widget.initialProtocol ||
        !identical(oldWidget.customCase, widget.customCase)) {
      _selectionGeneration++;
      _recordsByPrinter.clear();
      _clearActiveVerification();
      _activeProtocol = widget.initialProtocol ?? _activeProtocol;
    }
  }

  @override
  void dispose() {
    // The app owns the transport; routes only borrow it.
    unawaited(_printerSubscription?.cancel());
    if (_isScanning && !_operationInProgress) {
      // Only stop the scan started by this route. The transport remains owned
      // by the app; virtual lab navigation is never blocked by physical I/O.
      unawaited(widget.transport.stopScan().catchError((Object _) {}));
    }
    _scanInputController.dispose();
    super.dispose();
  }

  Future<void> _startScan() async {
    if (_isScanning || !_beginOperation()) return;
    final transport = widget.transport;
    setState(() {
      _isScanning = true;
      _connectionStatus = 'Scanning';
    });
    try {
      await transport.startScan();
    } catch (error) {
      var stopped = false;
      try {
        await transport.stopScan();
        stopped = true;
      } catch (_) {
        // Discovery could have started before the failure was returned.
      }
      if (!_isCurrentTransport(transport)) return;
      setState(() {
        _isScanning = !stopped;
        _connectionStatus =
            'Scan Error: $error${stopped ? '' : '; Stop Scan to recover'}';
      });
    } finally {
      if (!mounted && _isScanning) {
        try {
          await transport.stopScan();
        } catch (_) {
          // A future physical session can explicitly stop/restart discovery.
        }
      }
      _finishOperation();
    }
  }

  Future<void> _stopScan() async {
    if (!_isScanning || !_beginOperation()) return;
    final transport = widget.transport;
    try {
      await transport.stopScan();
      if (!_isCurrentTransport(transport)) return;
      setState(() {
        _isScanning = false;
        _connectionStatus = _selectedPrinter?.isConnected == true
            ? 'Connected'
            : 'Disconnected';
      });
    } catch (error) {
      if (!_isCurrentTransport(transport)) return;
      // Scanning may still be active. Do not permit a concurrent write;
      // the operator may try Stop again.
      setState(() => _connectionStatus = 'Stop Scan Error: $error');
    } finally {
      _finishOperation();
    }
  }

  Future<void> _toggleConnect(DiscoveredPrinter printer) async {
    final latest = _findPrinter(printer.id);
    if (_controlsLocked || latest == null || !_beginOperation()) return;
    final transport = widget.transport;
    final revision = _printerStreamRevision;
    final disconnecting = latest.isConnected;
    setState(() {
      _selectPrinter(latest);
      _isConnecting = true;
      _connectionStatus = disconnecting ? 'Disconnecting' : 'Connecting';
    });
    try {
      final bool connected;
      if (disconnecting) {
        await transport.disconnect(latest);
        connected = false;
      } else {
        connected = await transport.connect(latest);
      }
      if (!_isCurrentTransport(transport)) return;
      final updated = _findPrinter(latest.id);
      // Do not replace a newer disconnect/loss event with a stale positive
      // return from connect. A positive return without stream changes is the
      // authoritative connect result for transports that do not emit immediately.
      final stillConnected = connected &&
          (revision == _printerStreamRevision || updated?.isConnected == true);
      final result = (updated ?? latest).copyWith(isConnected: stillConnected);
      setState(() {
        _refreshDiscoveredPrinter(result);
        _selectPrinter(result);
        if (!disconnecting && !stillConnected) {
          _connectionStatus = 'Connection Failed';
        }
      });
    } catch (error) {
      if (!_isCurrentTransport(transport)) return;
      setState(() {
        final result = (_findPrinter(latest.id) ?? latest).copyWith(
          isConnected: false,
        );
        _refreshDiscoveredPrinter(result);
        _selectPrinter(result);
        _connectionStatus = 'Connection Error: $error';
      });
    } finally {
      if (_isCurrentTransport(transport)) {
        setState(() => _isConnecting = false);
      }
      _finishOperation();
    }
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _executeCase(
    HardwareValidationCase c,
    ValidationProtocol protocol,
    String? printerId,
  ) async {
    if (_controlsLocked ||
        protocol != _activeProtocol ||
        printerId != _selectedPrinter?.id) {
      return;
    }
    if (!c.isSupportedInSdk) {
      _notice(
        c.unsupportedSdkReason ?? 'Feature not supported in current SDK.',
      );
      return;
    }
    if (!c.isDiagnostic && _isProbeFailed && !_overrideUnsupportedProbe) return;
    final printer = _selectedPrinter;
    if (printer == null || !printer.isConnected) {
      _notice('Please connect to a printer first.');
      return;
    }

    // Capture all execution identities and freeze the exact command stream
    // before any dialog or transport await. Never re-read a mutable selection
    // to choose the write target or the result's record map.
    final transport = widget.transport;
    final generation = _selectionGeneration;
    final records = _currentRecords;
    if (!records.containsKey(c.id) || !_beginOperation()) return;
    setState(() {
      _lastActiveRecord = null;
      _scanInputController.clear();
    });
    try {
      late final Uint8List bytes;
      late final String sha;
      try {
        bytes = Uint8List.fromList(c.generator());
        if (bytes.isEmpty) {
          throw StateError('Generated command stream is empty.');
        }
        sha = calculateSha256(bytes);
      } catch (error) {
        _notice('Could not generate print bytes: $error. Nothing sent.');
        return;
      }

      final isMatch = c.expectedSha256 != null
          ? sha.toLowerCase() == c.expectedSha256!.toLowerCase()
          : null;
      if (identical(c, widget.customCase) && isMatch == false) {
        _notice('Template bytes changed from the approved hash. Nothing sent.');
        return;
      }

      if (c.requiresCutter) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Cutter Warning'),
            content: const Text(
              'This test may activate the printer cutter.\n\n'
              'Ensure the paper path is clear. If this device lacks a cutter, '
              'do not proceed.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Proceed with Cut'),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
      }

      bool targetUnchanged() =>
          _isCurrentTransport(transport) &&
          generation == _selectionGeneration &&
          _activeProtocol == protocol &&
          _selectedPrinter?.id == printer.id &&
          _selectedPrinter?.isConnected == true;
      if (!targetUnchanged()) {
        if (_isCurrentTransport(transport)) {
          _notice('Printer changed or disconnected. Nothing sent.');
        }
        return;
      }

      setState(() {
        records[c.id]?.status = CaseResultStatus.sending;
        _lastActiveRecord = null;
        _scanInputController.clear();
      });

      final started = DateTime.now();
      WriteDiagnosticInfo diag;
      try {
        diag = await transport.write(printer, Uint8List.fromList(bytes));
      } catch (error) {
        // Some transports throw instead of returning diagnostics. A failure
        // may follow a partial transfer; never silently retry the command.
        diag = WriteDiagnosticInfo(
          byteCount: bytes.length,
          hexPreview: WriteDiagnosticInfo.formatHex(bytes),
          sha256: sha,
          startTime: started,
          duration: DateTime.now().difference(started),
          isSuccess: false,
          exceptionType: error.runtimeType.toString(),
          exceptionMessage: error.toString(),
        );
      }

      if (!_isCurrentTransport(transport)) return;
      final record = CaseExecutionRecord(
        testCase: c,
        generatedBytes: bytes,
        generatedSha256: sha,
        isGoldenMatch: isMatch,
        status: diag.isSuccess
            ? CaseResultStatus.sent
            : CaseResultStatus.transportError,
        // A successful transfer is not evidence of physical printing.
        level2: 'N/T',
        level3: 'N/T',
        diagnosticInfo: diag,
        executedAt: DateTime.now(),
      );

      setState(() {
        records[c.id] = record;
        if (targetUnchanged()) {
          _lastActiveRecord = record;
        }
      });

      if (!diag.isSuccess) {
        _notice(
          'Transport Error (${diag.exceptionType}): '
          '${diag.exceptionMessage}. Check physical output before retrying.',
        );
      }
    } finally {
      _finishOperation();
    }
  }

  bool _canReview(CaseExecutionRecord record) =>
      !_controlsLocked &&
      _selectedPrinter?.isConnected == true &&
      identical(_lastActiveRecord, record) &&
      identical(_currentRecords[record.testCase.id], record) &&
      record.diagnosticInfo?.isSuccess == true;

  bool _canPass(CaseExecutionRecord record) =>
      _canReview(record) &&
      (!record.testCase.requiresScanner ||
          (record.testCase.expectedPayload != null &&
              _scanInputController.text == record.testCase.expectedPayload));

  void _updateActiveResult(
    CaseExecutionRecord record,
    CaseResultStatus status,
  ) {
    if (!_canReview(record)) return;
    if (status == CaseResultStatus.pass && !_canPass(record)) return;

    String l2 = 'PASS';
    String l3 = 'PASS';

    switch (status) {
      case CaseResultStatus.pass:
        break;
      case CaseResultStatus.printed:
        l3 = 'N/T';
        break;
      case CaseResultStatus.partial:
        l3 = 'PARTIAL';
        break;
      case CaseResultStatus.fail:
        l2 = 'FAIL';
        l3 = 'FAIL';
        break;
      case CaseResultStatus.notSupportedDevice:
        l2 = 'N/S-DEVICE';
        l3 = 'N/S-DEVICE';
        break;
      default:
        return;
    }

    setState(() {
      record.status = status;
      record.level2 = l2;
      record.level3 = l3;
      record.scannedPayload =
          _scanInputController.text.isEmpty ? null : _scanInputController.text;
    });
  }

  void _showSessionExportDialog() {
    if (_controlsLocked) return;
    final sessionMap = {
      'schema_version': 1,
      'timestamp': DateTime.now().toIso8601String(),
      'portakal_version': '1.3.0',
      'protocol': _activeProtocol.id,
      'device': {
        'id': _selectedPrinter?.id,
        'display_name': _selectedPrinter?.name ?? 'Unknown',
        'connection_type':
            _selectedPrinter?.connectionType.name.toUpperCase() ?? 'UNKNOWN',
        'status': _connectionStatus,
      },
      'results': _currentRecords.values.map((r) {
        return {
          'case_id': r.testCase.id,
          'title': r.testCase.title,
          'is_diagnostic': r.testCase.isDiagnostic,
          'is_supported_in_sdk': r.testCase.isSupportedInSdk,
          'unsupported_sdk_reason': r.testCase.unsupportedSdkReason,
          'byte_count': r.generatedBytes?.length ?? 0,
          'actual_sha256': r.generatedSha256,
          'expected_sha256': r.testCase.expectedSha256,
          'golden_match': r.isGoldenMatch,
          'transport_attempted': r.diagnosticInfo != null,
          'transport_success': r.diagnosticInfo?.isSuccess ?? false,
          'duration_ms': r.diagnosticInfo?.duration.inMilliseconds,
          'hex_preview': r.diagnosticInfo?.hexPreview,
          'operator_status': r.status.label,
          'level2': r.level2,
          'level3': r.level3,
          'scanned_payload': r.scannedPayload,
          'notes': r.notes,
        };
      }).toList(),
    };

    final jsonStr = const JsonEncoder.withIndent('  ').convert(sessionMap);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Export ${_currentSuite.displayName} Session JSON'),
        content: SizedBox(
          width: 550,
          child: SingleChildScrollView(
            child: SelectableText(
              jsonStr,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: jsonStr));
                if (!ctx.mounted || !mounted) return;
                Navigator.pop(ctx);
                _notice('Copied to clipboard!');
              } catch (error) {
                if (mounted) _notice('Could not copy session: $error');
              }
            },
            child: const Text('Copy JSON'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isConnected = _selectedPrinter?.isConnected ?? false;
    final cases = _casesFor(_currentSuite);
    final diagnosticCases = cases.where((c) => c.isDiagnostic).toList();
    final protocolCases = cases.where((c) => !c.isDiagnostic).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Portakal Hardware Test Bench — ${_currentSuite.displayName}',
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.share),
            tooltip: 'Export Session JSON',
            onPressed: _controlsLocked ? null : _showSessionExportDialog,
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          final printers = SizedBox(
            width: wide ? 340 : double.infinity,
            height: wide ? null : 400,
            child: Card(
              margin: const EdgeInsets.all(12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Select Protocol',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Dropdown for all 9 protocols
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.grey.withValues(alpha: 0.5),
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<ValidationProtocol>(
                          isExpanded: true,
                          value: _activeProtocol,
                          items: ValidationProtocol.values.map((proto) {
                            return DropdownMenuItem(
                              value: proto,
                              child: Text(
                                proto.displayName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );
                          }).toList(),
                          onChanged: _controlsLocked
                              ? null
                              : (val) {
                                  if (val != null) {
                                    setState(() {
                                      _activeProtocol = val;
                                      _clearActiveVerification();
                                    });
                                  }
                                },
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _currentSuite.description,
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                    const Divider(height: 24),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Flexible(
                          child: Text(
                            'Printer Transport',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_isScanning)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _operationInProgress
                              ? null
                              : (_isScanning ? _stopScan : _startScan),
                          icon: Icon(_isScanning ? Icons.stop : Icons.search),
                          label: Text(
                            _isScanning ? 'Stop scan' : 'Scan printers',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text(
                          'Status: ',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Flexible(
                          child: Text(
                            _connectionStatus,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isConnected
                                  ? Colors.green
                                  : _isConnecting
                                      ? Colors.orange
                                      : Colors.grey[700],
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    const Text(
                      'Detected Printers:',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: _discoveredPrinters.isEmpty
                          ? Center(
                              child: Text(
                                _isScanning
                                    ? 'Scanning for BLE/USB devices...'
                                    : 'No printers detected. Tap Scan printers.',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            )
                          : ListView.builder(
                              itemCount: _discoveredPrinters.length,
                              itemBuilder: (context, idx) {
                                final p = _discoveredPrinters[idx];
                                final isTarget = p.name.contains(
                                  widget.targetDeviceName,
                                );
                                final isSelected = _selectedPrinter?.id == p.id;

                                return Card(
                                  color: isSelected
                                      ? Colors.blue.withValues(alpha: 0.1)
                                      : (isTarget
                                          ? Colors.amber.withValues(
                                              alpha: 0.15,
                                            )
                                          : null),
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  child: ListTile(
                                    dense: true,
                                    title: Text(
                                      p.name,
                                      style: TextStyle(
                                        fontWeight: isTarget
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${p.connectionType.name.toUpperCase()} • ${p.isConnected ? "Connected" : "Disconnected"}',
                                    ),
                                    trailing: ElevatedButton(
                                      onPressed: _controlsLocked
                                          ? null
                                          : () => _toggleConnect(p),
                                      child: Text(
                                        p.isConnected
                                            ? 'Disconnect'
                                            : 'Connect',
                                      ),
                                    ),
                                    onTap: _controlsLocked
                                        ? null
                                        : () =>
                                            setState(() => _selectPrinter(p)),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
          final cases = Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Physical test bench: Print sends real bytes to the selected printer. No virtual test or transport success proves physical output.',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                ),
                const SizedBox(height: 8),
                // Protocol Warning / Notes Banner
                if (_currentSuite.warning != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.1),
                      border: Border.all(color: Colors.amber),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, color: Colors.amber),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _currentSuite.warning!,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Active Transmission Banner with Full Diagnostics
                if (_lastActiveRecord != null) _buildActiveVerificationPanel(),

                const SizedBox(height: 12),
                Text(
                  'Step 1: ${_currentSuite.displayName} Capability Probes',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: Colors.indigo,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Establish whether raw bytes physically reach and print in this protocol.',
                  style: TextStyle(fontSize: 12, color: Colors.black87),
                ),
                const SizedBox(height: 10),

                // Diagnostic Cases Grid
                _buildCaseGrid(
                  diagnosticCases,
                  isConnected,
                  allowExecution: true,
                ),

                // Stop-on-Unsupported Warning & Override
                if (_isProbeFailed && !_overrideUnsupportedProbe) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.1),
                      border: Border.all(color: Colors.red),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.warning, color: Colors.red),
                            SizedBox(width: 8),
                            Text(
                              'Protocol Capability Notice',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.red,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'This connected printer does not appear to support this protocol command language. '
                          'Advanced cases are gated to prevent undefined device states.',
                          style: TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: _controlsLocked
                              ? null
                              : () {
                                  setState(() {
                                    _overrideUnsupportedProbe = true;
                                  });
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.red[800],
                          ),
                          icon: const Icon(Icons.lock_open, size: 16),
                          label: const Text(
                            'Continue Anyway (Advanced Override)',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 20),
                const Divider(),
                const SizedBox(height: 8),

                Text(
                  'Step 2: ${_currentSuite.displayName} Validation Suite',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Execute full protocol feature cases against the connected hardware.',
                  style: TextStyle(fontSize: 12, color: Colors.black87),
                ),
                const SizedBox(height: 10),

                // Protocol Cases Grid
                _buildCaseGrid(
                  protocolCases,
                  isConnected,
                  allowExecution: !_isProbeFailed || _overrideUnsupportedProbe,
                ),
              ],
            ),
          );
          if (!wide) {
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [printers, cases],
              ),
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              printers,
              Expanded(child: SingleChildScrollView(child: cases)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCaseGrid(
    List<HardwareValidationCase> cases,
    bool isConnected, {
    required bool allowExecution,
  }) {
    final protocol = _activeProtocol;
    final printerId = _selectedPrinter?.id;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: cases.map((c) {
        final record = _currentRecords[c.id];
        final status = record?.status ??
            (c.isSupportedInSdk
                ? CaseResultStatus.notTested
                : CaseResultStatus.notSupportedSdk);

        return SizedBox(
          width: 270,
          child: Card(
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          c.id,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Chip(
                        label: Text(
                          status.label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        backgroundColor: status.color,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    c.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    c.isSupportedInSdk
                        ? c.description
                        : (c.unsupportedSdkReason ?? 'Not supported in SDK'),
                    style: TextStyle(
                      fontSize: 11,
                      color:
                          c.isSupportedInSdk ? Colors.grey : Colors.deepOrange,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: (!_controlsLocked &&
                              isConnected &&
                              allowExecution &&
                              c.isSupportedInSdk)
                          ? () => _executeCase(c, protocol, printerId)
                          : null,
                      icon: const Icon(Icons.print, size: 16),
                      label: Text(
                        c.isSupportedInSdk ? 'Print ${c.id}' : 'N/S-SDK',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildActiveVerificationPanel() {
    final record = _lastActiveRecord!;
    final c = record.testCase;
    final isMatch = record.isGoldenMatch;
    final diag = record.diagnosticInfo;
    final canReview = _canReview(record);

    return Card(
      color: record.status == CaseResultStatus.transportError
          ? Colors.red.withValues(alpha: 0.05)
          : Colors.blue.withValues(alpha: 0.05),
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: record.status == CaseResultStatus.transportError
              ? Colors.red
              : Colors.blue,
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    'Active Verification: ${c.title}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Chip(
                  label: Text(
                    isMatch == null
                        ? 'Golden: N/A'
                        : (isMatch ? 'Golden: MATCH' : 'Golden: DIFFERENT'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                  backgroundColor: isMatch == null
                      ? Colors.grey[700]
                      : (isMatch ? Colors.green : Colors.orange),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Diagnostic Transmission Details Table
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.grey.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Transmission Diagnostics:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '• Protocol: ${_currentSuite.displayName}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '• Target Device: ${_selectedPrinter?.name ?? "None"} (${_selectedPrinter?.connectionType.name.toUpperCase() ?? "UNKNOWN"})',
                    style: const TextStyle(fontSize: 11),
                  ),
                  Text(
                    '• Byte Count: ${record.generatedBytes?.length ?? 0} bytes',
                    style: const TextStyle(fontSize: 11),
                  ),
                  Text(
                    '• First 32 Bytes (Hex): ${diag?.hexPreview ?? WriteDiagnosticInfo.formatHex(record.generatedBytes ?? Uint8List(0))}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
                  ),
                  Text(
                    '• Actual SHA-256: ${record.generatedSha256 ?? "N/A"}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
                  ),
                  if (c.expectedSha256 != null)
                    Text(
                      '• Expected Golden SHA: ${c.expectedSha256}',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: Colors.indigo,
                      ),
                    ),
                  if (diag != null) ...[
                    Text(
                      '• Write Start: ${diag.startTime.toIso8601String().substring(11, 23)} • Duration: ${diag.duration.inMilliseconds}ms',
                      style: const TextStyle(fontSize: 11),
                    ),
                    if (diag.isSuccess && diag.duration.inMicroseconds > 0)
                      Text(
                        '• Transport throughput: ${(diag.byteCount * 1000000 / diag.duration.inMicroseconds).toStringAsFixed(0)} B/s (not physical print speed)',
                        style: const TextStyle(fontSize: 11),
                      ),
                    Row(
                      children: [
                        const Text(
                          '• Write Result: ',
                          style: TextStyle(fontSize: 11),
                        ),
                        Flexible(
                          child: Text(
                            diag.isSuccess
                                ? 'SENT (Not Physical PASS)'
                                : 'EXCEPTION / TRANSPORT ERROR',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: diag.isSuccess ? Colors.green : Colors.red,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!diag.isSuccess && diag.exceptionType != null)
                      Text(
                        '• Exception [${diag.exceptionType}]: ${diag.exceptionMessage}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.red,
                          fontFamily: 'monospace',
                        ),
                      ),
                  ],
                ],
              ),
            ),

            // Barcode & QR comparison field
            if (c.expectedPayload != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Expected Payload: "${c.expectedPayload}"',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _scanInputController,
                            decoration: const InputDecoration(
                              labelText: 'Scanned Payload (Paste or scan here)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            enabled: canReview,
                            onChanged: (val) {
                              if (!_canReview(record)) return;
                              setState(() {
                                record.scannedPayload = val;
                                // Editing scan evidence invalidates an earlier
                                // full PASS until the operator confirms again.
                                if (record.status == CaseResultStatus.pass &&
                                    val != c.expectedPayload) {
                                  record.status = CaseResultStatus.printed;
                                  record.level3 = val.isEmpty ? 'N/T' : 'FAIL';
                                }
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_scanInputController.text.isNotEmpty)
                          Chip(
                            label: Text(
                              _scanInputController.text == c.expectedPayload
                                  ? 'MATCH'
                                  : 'MISMATCH',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            backgroundColor:
                                _scanInputController.text == c.expectedPayload
                                    ? Colors.green
                                    : Colors.red,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),
            const Text(
              'Operator Physical Verification Decision:',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
            const SizedBox(height: 6),
            Text(
              diag?.isSuccess == true
                  ? 'Bytes sent; physical output remains unverified until checked.'
                  : 'Transfer failed or is uncertain. Inspect physical output before retrying.',
              style: const TextStyle(fontSize: 12),
            ),
            if (c.requiresScanner && !_canPass(record))
              const Text(
                'Scan the expected matching payload before marking PASS.',
                style: TextStyle(fontSize: 12),
              ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  onPressed: _canPass(record)
                      ? () => _updateActiveResult(record, CaseResultStatus.pass)
                      : null,
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text('PASS — Printed Correctly'),
                  style: FilledButton.styleFrom(backgroundColor: Colors.green),
                ),
                OutlinedButton.icon(
                  onPressed: canReview
                      ? () => _updateActiveResult(
                            record,
                            CaseResultStatus.printed,
                          )
                      : null,
                  icon: const Icon(Icons.print, size: 16),
                  label: const Text('PRINTED (Output Seen)'),
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.teal),
                ),
                OutlinedButton.icon(
                  onPressed: canReview
                      ? () => _updateActiveResult(
                            record,
                            CaseResultStatus.notSupportedDevice,
                          )
                      : null,
                  icon: const Icon(Icons.block, size: 16),
                  label: const Text('N/S-DEVICE (No Command Support)'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.indigo,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: canReview
                      ? () => _updateActiveResult(
                            record,
                            CaseResultStatus.partial,
                          )
                      : null,
                  icon: const Icon(Icons.remove, size: 16),
                  label: const Text('PARTIAL'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.orange,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: canReview
                      ? () => _updateActiveResult(record, CaseResultStatus.fail)
                      : null,
                  icon: const Icon(Icons.close, size: 16),
                  label: const Text('FAIL (Error / Corrupted)'),
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
