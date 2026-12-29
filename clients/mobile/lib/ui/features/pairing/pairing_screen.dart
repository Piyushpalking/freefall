import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/device_repository.dart';
import '../../../data/repositories/session_repository.dart';
import '../../../data/services/platform_bridge_service.dart';
import '../../../domain/models/app_models.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

class PairingScreen extends StatefulWidget {
  const PairingScreen({
    super.key,
    required this.devices,
    required this.session,
    required this.platformBridge,
  });

  final DeviceRepository devices;
  final SessionRepository session;
  final PlatformBridgeService platformBridge;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  final _nameCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _uriCtrl = TextEditingController();
  DesktopPlatform _platform = DesktopPlatform.auto;
  bool _allowInsecureLan = false;
  bool _obscureToken = true;
  bool _busy = false;
  String? _formError;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _uriCtrl.dispose();
    super.dispose();
  }

  Future<void> _importUri() async {
    setState(() {
      _formError = null;
      _busy = true;
    });
    final result = await widget.devices.importPairingUri(
      _uriCtrl.text,
      allowInsecureLan: _allowInsecureLan,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.isOk) {
        _uriCtrl.clear();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Paired "${result.value!.name}".')),
        );
      } else {
        _formError = result.error;
      }
    });
  }

  Future<void> _pasteUri() async {
    final text = await widget.platformBridge.readClipboard();
    if (!mounted) return;
    if (text != null && text.trim().isNotEmpty) {
      setState(() {
        _uriCtrl.text = text.trim();
        _formError = null;
      });
    }
  }

  Future<void> _saveManual() async {
    setState(() {
      _formError = null;
      _busy = true;
    });
    final result = await widget.devices.saveDevice(
      name: _nameCtrl.text,
      rawUrl: _urlCtrl.text,
      token: _tokenCtrl.text,
      platform: _platform,
      allowInsecureLan: _allowInsecureLan,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.isOk) {
        _nameCtrl.clear();
        _urlCtrl.clear();
        _tokenCtrl.clear();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved "${result.value!.name}".')),
        );
      } else {
        _formError = result.error;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.devices, widget.session]),
      builder: (context, _) {
        final devices = widget.devices.devices;
        final snap = widget.session.snapshot;
        return ResponsiveContentBox(
          padding: const EdgeInsets.all(16),
          child: ListView(
            children: [
              Text(
                'Pair with Freefall Engine',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                'Connects over Freefall protocol v1 (/v1/session) using Authorization: Bearer <FREEFALL_MCP_TOKEN>. '
                'No credentials are embedded in this app.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 12),
              Card(
                color: FreefallTheme.warningAmber.withValues(alpha: 0.08),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 18,
                        color: FreefallTheme.warningAmber,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Protocol v1 pairing note: the engine uses a shared bearer token and does not terminate TLS itself. '
                          'Use wss:// via Caddy, Tailscale, Cloudflare Tunnel, or an SSH tunnel to 127.0.0.1:8765.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (snap.lastError != null &&
                  snap.connectionState == FreefallConnectionState.error) ...[
                Card(
                  color: FreefallTheme.stopRed.withValues(alpha: 0.1),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      snap.lastError!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: FreefallTheme.stopRed,
                          ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                'Saved Engines (${devices.length})',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              if (devices.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No engines paired yet. Import a pairing URI or enter your engine URL and token below.',
                    ),
                  ),
                )
              else
                for (final device in devices)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: Icon(
                        snap.activeDeviceId == device.id && snap.isConnected
                            ? Icons.cloud_done_rounded
                            : Icons.dns_outlined,
                        color:
                            snap.activeDeviceId == device.id && snap.isConnected
                                ? FreefallTheme.connectedGreen
                                : null,
                      ),
                      title: Text(device.name),
                      subtitle: Text(
                        '${device.url}\n'
                        'Platform hint: ${device.platform.label} • '
                        'Token: ${device.hasToken ? "stored securely" : "none (loopback only)"}',
                      ),
                      isThreeLine: true,
                      trailing: Wrap(
                        spacing: 4,
                        children: [
                          if (snap.activeDeviceId == device.id &&
                              snap.isConnected)
                            OutlinedButton(
                              onPressed: () => widget.session.disconnect(),
                              child: const Text('Disconnect'),
                            )
                          else
                            FilledButton.tonal(
                              onPressed: () => widget.session.connect(device),
                              child: const Text('Connect'),
                            ),
                          IconButton(
                            tooltip: 'Remove engine',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () async {
                              if (snap.activeDeviceId == device.id) {
                                await widget.session
                                    .disconnect(clearDevice: true);
                              }
                              await widget.devices.deleteDevice(device.id);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
              const SizedBox(height: 16),
              if (_formError != null) ...[
                Text(
                  _formError!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: FreefallTheme.stopRed,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
              ],
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Import Pairing URI',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _uriCtrl,
                        decoration: InputDecoration(
                          labelText: 'freefall://pair?url=...&token=...',
                          suffixIcon: IconButton(
                            tooltip: 'Paste from clipboard',
                            icon: const Icon(Icons.paste_rounded),
                            onPressed: _pasteUri,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.tonalIcon(
                        onPressed: _busy ? null : _importUri,
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Import Pairing URI'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Manual Engine Setup',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('pairing_name_field'),
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Display name (e.g. Studio Mac)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('pairing_url_field'),
                        controller: _urlCtrl,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'WebSocket URL',
                          hintText: 'wss://freefall.example.com/v1/session',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('pairing_token_field'),
                        controller: _tokenCtrl,
                        obscureText: _obscureToken,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: 'Bearer token (FREEFALL_MCP_TOKEN)',
                          helperText:
                              '32+ printable ASCII chars, no spaces. Stored in OS keystore.',
                          suffixIcon: IconButton(
                            tooltip: _obscureToken ? 'Show token' : 'Hide token',
                            icon: Icon(
                              _obscureToken
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () =>
                                setState(() => _obscureToken = !_obscureToken),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<DesktopPlatform>(
                        initialValue: _platform,
                        decoration: const InputDecoration(
                          labelText: 'Target host platform hint (protocol v1)',
                        ),
                        items: DesktopPlatform.values
                            .map(
                              (p) => DropdownMenuItem(
                                value: p,
                                child: Text(p.label),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _platform = value);
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Allow insecure LAN (ws://)'),
                        subtitle: const Text(
                          'Only for trusted local networks. Loopback (127.0.0.1) is always allowed for SSH tunnels.',
                        ),
                        value: _allowInsecureLan,
                        onChanged: (val) =>
                            setState(() => _allowInsecureLan = val),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        key: const Key('pairing_save_button'),
                        onPressed: _busy ? null : _saveManual,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Save Engine'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }
}
