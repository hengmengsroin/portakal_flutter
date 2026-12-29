import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:portakal_flutter/portakal_flutter.dart';

import '../examples/example_case.dart';
import '../print_lab/lab_file_save.dart';
import '../print_lab/lab_profiles.dart';
import '../print_lab/lab_diagnostics.dart';
import '../print_lab/virtual_print_job.dart';

/// Local-only command-stream inspection; no platform printer transport.
class RawPrintLabPage extends StatefulWidget {
  final Uint8List? initialBytes;
  final ExampleProtocol? initialProtocol;
  final PrinterProfile? initialProfile;
  final String jobName;
  final LabFileSaver fileSaver;
  final Future<XFile?> Function()? filePicker;

  const RawPrintLabPage({
    super.key,
    this.initialBytes,
    this.initialProtocol,
    this.initialProfile,
    this.jobName = 'print_job',
    this.fileSaver = saveLabFile,
    this.filePicker,
  });

  @override
  State<RawPrintLabPage> createState() => _RawPrintLabPageState();
}

class _RawPrintLabPageState extends State<RawPrintLabPage> {
  final _hex = TextEditingController();
  LabJob? _job;
  PreviewFromBytesResult? _preview;
  LabSimulationResult? _simulation;
  String? _error;
  String? _previewError;
  String _source = 'No job loaded';
  String _protocol = 'auto';
  double _receiptWidth = 80;
  String _profileId = 'legacy';
  double? _pitchOverride;
  bool? _invertOverride;
  int? _chunkOverride;
  final _pitch = TextEditingController();

  Map<String, PrinterProfile> get _availableProfiles => {
    ...labProfiles,
    if (widget.initialProfile != null) 'custom': widget.initialProfile!,
  };

  PrinterProfile? get _activeProfile {
    final base = _availableProfiles[_profileId];
    return base == null ? null : profileWithPreviewOverrides(base,
        dotsPerMm: _pitchOverride,
        tsplBitmapInverted: _invertOverride,
        chunkSize: _chunkOverride);
  }

  void _changeProfile(String id) {
    _profileId = id;
    _pitchOverride = null;
    _invertOverride = null;
    _chunkOverride = null;
    _pitch.clear();
    _simulation = null;
    _refreshPreview();
  }
  bool _pendingHex = false;
  bool _busy = false;
  LabFailureMode _mode = LabFailureMode.none;

  ExampleProtocol? get _selectedProtocol => _protocol == 'auto'
      ? null
      : ExampleProtocol.values.firstWhere((p) => p.id == _protocol);

  bool get _canUseJob => _job != null && !_pendingHex && !_busy;

  @override
  void initState() {
    super.initState();
    _protocol = widget.initialProtocol?.id ?? 'auto';
    final initialProfile = widget.initialProfile;
    if (initialProfile != null &&
        (_protocol == 'auto' || _protocol == initialProfile.language)) {
      _profileId = 'custom';
    }
    final initial = widget.initialBytes;
    if (initial != null) {
      try {
        _job = LabJob(initial);
        _source = widget.jobName;
        _refreshPreview();
      } on FormatException catch (error) {
        _error = error.message;
      }
    }
  }

  @override
  void dispose() {
    _hex.dispose();
    _pitch.dispose();
    super.dispose();
  }

  void _refreshPreview() {
    _preview = null;
    _previewError = null;
    final job = _job;
    if (job == null) return;
    try {
      _preview = job.inspect(
        protocol: _selectedProtocol,
        receiptWidthMm: _receiptWidth,
        printerProfile: _activeProfile,
      );
      if (_preview == null) {
        _previewError = job.bytes.length > maxLabPreviewBytes
            ? 'Visual reconstruction skipped for jobs above 256 KiB.'
            : 'Raw preview is not supported for this protocol yet.';
      }
    } catch (error) {
      _previewError = 'Cannot reconstruct this byte stream: $error';
    }
  }

  void _replaceJob(Uint8List bytes, String source) {
    final job = LabJob(bytes);
    setState(() {
      _job = job;
      _source = source;
      _pendingHex = false;
      _simulation = null;
      _error = null;
      _refreshPreview();
    });
  }

  void _loadHex() {
    if (_busy) return;
    try {
      _replaceJob(parseLabHex(_hex.text), 'Pasted hexadecimal bytes');
    } on FormatException catch (error) {
      setState(() {
        _pendingHex = true;
        _error = error.message;
      });
    }
  }

  Future<void> _importFile() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = widget.filePicker != null
          ? await widget.filePicker!()
          : await openFile();
      if (file == null) return;
      final length = await file.length();
      if (length < 1 || length > maxLabJobBytes) {
        throw const FormatException('File must contain 1 byte to 2 MiB.');
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      _hex.clear();
      _replaceJob(bytes, file.name);
    } catch (error) {
      if (mounted) {
        setState(() {
          // A failed import is not a new approved job. Never leave a
          // previous payload send/export enabled after a rejected file.
          _job = null;
          _preview = null;
          _simulation = null;
          _source = 'No job loaded';
          _previewError = null;
          _error = '$error';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _simulate() async {
    if (!_canUseJob) return;
    final job = _job!;
    final mode = _mode;
    final profile = _activeProfile;
    setState(() {
      _busy = true;
      _simulation = null;
      _error = null;
    });
    try {
      final result = await simulateLabJob(job, mode: mode, printerProfile: profile);
      if (mounted) setState(() => _simulation = result);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _fileBase {
    final clean = widget.jobName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return clean.isEmpty ? 'print_job' : clean;
  }

  Future<void> _export({required bool svg}) async {
    if (!_canUseJob) return;
    final scene = _preview?.scene;
    if (svg && scene == null) return;
    final file = '$_fileBase.${svg ? 'svg' : 'bin'}';
    setState(() => _busy = true);
    try {
      final bytes = svg
          ? Uint8List.fromList(utf8.encode(renderPreviewScene(scene!)))
          : _job!.bytes;
      final location = await widget.fileSaver(
        file,
        bytes,
        svg ? 'image/svg+xml' : 'application/octet-stream',
      );
      if (mounted && location != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Saved $file: $location')));
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Export failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _hexPreview(Uint8List bytes, {int limit = 128}) => bytes
      .take(limit)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join(' ');

  Future<void> _copyHex() async {
    if (!_canUseJob) return;
    final job = _job!;
    setState(() => _busy = true);
    try {
      await Clipboard.setData(
        ClipboardData(text: _hexPreview(job.bytes, limit: job.bytes.length)),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Copied exact hexadecimal bytes')),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Copy failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _outcomeText(LabSimulationResult result) => switch (result.outcome) {
        LabWriteOutcome.accepted => 'Virtual sink accepted the job.',
        LabWriteOutcome.rejected => 'Connection rejected; no bytes sent.',
        LabWriteOutcome.uncertain =>
          'Uncertain delivery: acknowledgement lost. No automatic replay.',
      };

  @override
  Widget build(BuildContext context) {
    final job = _job;
    final preview = _preview;
    final chunkSize = _chunkOverride ?? _activeProfile?.chunkSize ?? 512;
    final chunkDelay = _activeProfile?.chunkDelayMs ?? 0;
    final transfer = job == null || chunkSize <= 0 || chunkDelay < 0
        ? null
        : planPrintTransfer(
            job.bytes.length,
            chunks: ChunkOptions(chunkSize: chunkSize, chunkDelay: chunkDelay),
          );
    final simulation = _simulation;
    return Scaffold(
      appBar: AppBar(title: const Text('Virtual Print Lab')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Virtual testing only. Nothing is sent to a physical printer.',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('lab_hex_input'),
            controller: _hex,
            enabled: !_busy,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Paste hexadecimal bytes',
              hintText: '1b 40 48 65 6c 6c 6f 0a',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {
              _pendingHex = true;
              _simulation = null;
            }),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const Key('lab_load_hex'),
                onPressed: _busy ? null : _loadHex,
                child: const Text('Load hex'),
              ),
              OutlinedButton.icon(
                key: const Key('lab_import_file'),
                onPressed: _busy ? null : _importFile,
                icon: const Icon(Icons.folder_open),
                label: const Text('Import .bin / .prn'),
              ),
            ],
          ),
          if (_pendingHex)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Hex edits not loaded. Load them before testing/exporting.',
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const Key('lab_protocol'),
            initialValue: _protocol,
            decoration: const InputDecoration(
              labelText: 'Byte-stream protocol',
            ),
            items: [
              const DropdownMenuItem(value: 'auto', child: Text('Auto detect')),
              for (final p in ExampleProtocol.values)
                DropdownMenuItem(value: p.id, child: Text(p.displayName)),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    if (value == null) return;
                    setState(() {
                      _protocol = value;
                      final base = _availableProfiles[_profileId];
                      if (base != null && value != 'auto' && base.language != value) {
                        _changeProfile('legacy');
                      } else {
                        _simulation = null;
                        _refreshPreview();
                      }
                    });
                  },
          ),
          DropdownButtonFormField<double>(
            key: const Key('lab_receipt_width'),
            initialValue: _receiptWidth,
            decoration: const InputDecoration(
              labelText: 'Receipt width fallback',
            ),
            items: [
              for (final width in [58.0, 72.0, 80.0, 104.0])
                DropdownMenuItem(
                  value: width,
                  child: Text('${width.toInt()} mm'),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    if (value == null) return;
                    setState(() {
                      _receiptWidth = value;
                      _refreshPreview();
                    });
                  },
          ),
          ExpansionTile(
            title: const Text('Printer profile & preview calibration'),
            subtitle: Text(_activeProfile?.name ?? 'Legacy assumptions (no profile)'),
            children: [
              DropdownButtonFormField<String>(
                key: ValueKey('lab_profile_${_protocol}_$_profileId'),
                initialValue: _profileId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Preview profile'),
                items: [
                  const DropdownMenuItem(value: 'legacy', child: Text('Legacy / no profile')),
                  for (final entry in _availableProfiles.entries)
                    if (_protocol == 'auto' || entry.value.language == _protocol)
                      DropdownMenuItem(value: entry.key,
                          child: Text(entry.value.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: _busy ? null : (value) {
                  if (value != null) setState(() => _changeProfile(value));
                },
              ),
              if (_activeProfile != null) ...[
                Text('${_activeProfile!.paperWidth} mm paper • '
                    '${_activeProfile!.dotsPerLine} printable dots • '
                    '${_activeProfile!.dpi} nominal DPI'),
                Text('Pitch: ${(_activeProfile!.dotsPerMm ?? _activeProfile!.dpi / 25.4).toStringAsFixed(3)} dots/mm'),
                if (_activeProfile!.language == 'tsc') ...[
                  DropdownButtonFormField<String>(
                    key: ValueKey('lab_polarity_$_profileId'),
                    initialValue: _invertOverride == null ? 'profile'
                        : (_invertOverride! ? 'inverted' : 'normal'),
                    decoration: const InputDecoration(labelText: 'TSPL bitmap polarity'),
                    items: const [
                      DropdownMenuItem(value: 'profile', child: Text('Use profile (or assume 1 = black)')),
                      DropdownMenuItem(value: 'normal', child: Text('1 = black')),
                      DropdownMenuItem(value: 'inverted', child: Text('0 = black (inverted)')),
                    ],
                    onChanged: _busy ? null : (value) {
                      if (value == null) return;
                      setState(() {
                        _invertOverride = value == 'profile' ? null : value == 'inverted';
                        _refreshPreview();
                      });
                    },
                  ),
                  TextField(
                    controller: _pitch,
                    enabled: !_busy,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Custom dots/mm (optional)',
                      hintText: 'e.g. 8, 11.8 or 12; submit to apply',
                    ),
                    onSubmitted: (value) {
                      final v = double.tryParse(value);
                      if (value.trim().isNotEmpty &&
                          (v == null || !v.isFinite || v <= 0 || v > 400)) {
                        setState(() => _error = 'Enter positive dots/mm up to 400.');
                        return;
                      }
                      setState(() {
                        _pitchOverride = v;
                        _error = null;
                        _refreshPreview();
                      });
                    },
                  ),
                ],
                DropdownButtonFormField<int>(
                  key: ValueKey('lab_chunk_$_profileId'),
                  initialValue: _chunkOverride ?? _activeProfile!.chunkSize ?? 512,
                  decoration: const InputDecoration(labelText: 'Virtual chunk size'),
                  items: [
                    for (final size in {20, 128, 256, 512, 1024, 2048, 4096, if (_activeProfile!.chunkSize != null) _activeProfile!.chunkSize!})
                      DropdownMenuItem(value: size, child: Text('$size bytes')),
                  ],
                  onChanged: _busy ? null : (value) {
                    setState(() {
                      _chunkOverride = value;
                      _simulation = null;
                    });
                  },
                ),
                Text('Connection: ${_activeProfile!.connectionKind?.name ?? "not specified"} • '
                    'Pacing: ${_activeProfile!.chunkDelayMs ?? 0} ms • '
                    'Speed: ${_activeProfile!.speed ?? "not specified"} • '
                    'Density: ${_activeProfile!.density ?? "not specified"}'),
                const Text('Profile controls affect simulated preview and virtual pacing only. '
                    'Connection preference, speed and density are device-specific.'),
              ],
            ],
          ),
          if (job != null) ...[
            const SizedBox(height: 18),
            Text(
              'Loaded: $_source',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('${job.bytes.length} bytes'),
            if (transfer != null)
              Text('${transfer.chunkCount} ${transfer.chunkCount == 1 ? 'write' : 'writes'} • '
                  '${transfer.pacingMilliseconds.toStringAsFixed(0)} ms minimum pacing '
                  '(excludes transport latency)')
            else
              const Text('Invalid transfer settings; correct the printer profile.'),
            SelectableText('SHA-256: ${job.sha256}'),
            SelectableText(
              '${_hexPreview(job.bytes)}${job.bytes.length > 128 ? ' …' : ''}',
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            const Divider(height: 32),
            Text(
              'Byte-stream preview',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (_previewError != null) Text(_previewError!),
            if (preview != null) ...[
              Text(
                'Fidelity: ${preview.fidelity.name.toUpperCase()} (simulated, not hardware verified)',
              ),
              if (preview.scene != null) ...[
                Text(
                  '${preview.effectiveWidthDots} × ${preview.effectiveHeightDots} dots, ${preview.dpi} DPI',
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 320,
                  child: LabelPreview.scene(scene: preview.scene!),
                ),
                ExpansionTile(
                  title: const Text('Layout and barcode diagnostics'),
                  children: [
                    for (final note in inspectLabScene(preview.scene!, profile: _activeProfile))
                      Text('• $note'),
                  ],
                ),
              ],
              for (final diagnostic in preview.diagnostics.take(8))
                Text('• ${diagnostic.code}: ${diagnostic.message}'),
              if (preview.diagnostics.length > 8)
                Text('+ ${preview.diagnostics.length - 8} more diagnostics'),
            ],
            const Divider(height: 32),
            Text(
              'Simulate transmission',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            DropdownButtonFormField<LabFailureMode>(
              key: const Key('lab_failure_mode'),
              initialValue: _mode,
              isExpanded: true,
              items: [
                for (final mode in LabFailureMode.values)
                  DropdownMenuItem(
                    value: mode,
                    child: Text(mode.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (mode) {
                      if (mode == null) return;
                      setState(() {
                        _mode = mode;
                        _simulation = null;
                      });
                    },
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('lab_simulate'),
              onPressed: _canUseJob ? _simulate : null,
              icon: const Icon(Icons.science_outlined),
              label: const Text('Simulate print'),
            ),
            if (simulation != null) ...[
              Text(
                _outcomeText(simulation),
                key: const Key('lab_simulation_outcome'),
              ),
              Text(
                'Virtual bytes received: ${simulation.receivedBytes} / ${job.bytes.length}',
              ),
              Text(
                'Acknowledged: ${simulation.acknowledgedBytes} • Writes: ${simulation.writeCalls}',
              ),
              Text('Virtual elapsed: ${(simulation.elapsedMicroseconds / 1000).toStringAsFixed(2)} ms'),
              if (simulation.virtualBytesPerSecond != null)
                Text('Virtual sink: ${simulation.virtualBytesPerSecond!.toStringAsFixed(0)} B/s (not hardware speed)'),
              SelectableText('Received SHA-256: ${simulation.receivedSha256}'),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  key: const Key('lab_save_binary'),
                  onPressed: _canUseJob ? () => _export(svg: false) : null,
                  child: const Text('Export .bin'),
                ),
                OutlinedButton(
                  key: const Key('lab_save_svg'),
                  onPressed: _canUseJob && preview?.scene != null
                      ? () => _export(svg: true)
                      : null,
                  child: const Text('Export simulated SVG'),
                ),
                OutlinedButton(
                  onPressed: _canUseJob ? _copyHex : null,
                  child: const Text('Copy hex'),
                ),
              ],
            ),
          ],
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }
}
