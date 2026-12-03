import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_services.dart';
import '../sync/personal_packet_builder.dart';
import '../sync/saf_channel.dart';

/// Build a packet from a PDF, on this tablet (item 9).
///
/// Personal profile ONLY: the screen refuses to run under any other
/// profile, and the builder writes into the Personal profile's Inbox
/// only. It never uses OneDrive or any sync source — the PDF is picked
/// with the system document picker (a one-shot grant, copied
/// immediately) and the packet is built and imported locally.
class PersonalPacketBuilderScreen extends StatefulWidget {
  const PersonalPacketBuilderScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<PersonalPacketBuilderScreen> createState() =>
      _PersonalPacketBuilderScreenState();
}

class _PersonalPacketBuilderScreenState
    extends State<PersonalPacketBuilderScreen> {
  File? _pickedFile;
  String? _pickedName;
  bool _picking = false;
  bool _building = false;
  String? _progress;
  String? _error;
  String? _builtPacketId;

  AppServices get s => widget.services;

  bool get _isPersonal => s.profile.id == 'personal';

  Future<void> _pickPdf() async {
    if (_picking || _building) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final uri = await s.saf.pickPdfFile();
      if (uri == null) return; // user cancelled the picker
      var name = await s.saf.documentName(uri) ?? 'document.pdf';
      name = p.basename(name.replaceAll('\\', '/'));
      if (name.isEmpty) name = 'document.pdf';
      final staging =
          Directory(p.join(s.documentsDir.path, 'PersonalPdfStaging'));
      await staging.create(recursive: true);
      final dest = File(p.join(staging.path, name));
      await s.saf.readDocument(uri, dest.path);
      if (!mounted) return;
      setState(() {
        _pickedFile = dest;
        _pickedName = name;
        _builtPacketId = null;
      });
    } on SafException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not read the PDF: $e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _build() async {
    final picked = _pickedFile;
    final name = _pickedName;
    if (picked == null || name == null || _building) return;
    setState(() {
      _building = true;
      _error = null;
      _builtPacketId = null;
      _progress = 'Starting…';
    });
    try {
      final builder = PersonalPacketBuilder(
        store: s.store,
        db: s.db,
        sync: s.sync,
        profileId: s.profile.id,
      );
      final result = await builder.buildAndImport(
        picked,
        name,
        onProgress: (message) {
          if (mounted) setState(() => _progress = message);
        },
      );
      if (!mounted) return;
      setState(() {
        _builtPacketId = result.packetId;
        _progress = null;
      });
    } on PersonalPacketBuildException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _progress = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not build the packet: $e';
          _progress = null;
        });
      }
    } finally {
      if (mounted) setState(() => _building = false);
    }
  }

  Future<void> _openBuilt() async {
    final packetId = _builtPacketId;
    if (packetId == null) return;
    await s.db.setSetting('selected_packet', packetId);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_isPersonal) {
      return Scaffold(
        appBar: AppBar(title: const Text('Build packet from PDF')),
        body: const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Personal profile only.'),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Build packet from PDF')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Build a packet from a PDF on this tablet. '
              'Personal profile only — it never uses OneDrive.',
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: _picking || _building ? null : _pickPdf,
              child: Text(_picking ? 'Picking…' : 'Pick a PDF'),
            ),
            const SizedBox(height: 8),
            Text(_pickedName ?? 'No PDF picked yet.'),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed:
                  _pickedFile == null || _building ? null : _build,
              child: Text(_building ? 'Building…' : 'Build packet'),
            ),
            if (_building) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(_progress ?? 'Building…'),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_builtPacketId != null) ...[
              const SizedBox(height: 16),
              Text('Built $_builtPacketId.'),
              const SizedBox(height: 8),
              ElevatedButton(
                onPressed: _openBuilt,
                child: const Text('Open it'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
