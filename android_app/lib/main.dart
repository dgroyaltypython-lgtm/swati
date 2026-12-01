import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:convert';

const bg = Color(0xFF0B1020);
const panel = Color(0xFF141F35);
const panelDeep = Color(0xFF0D172A);
const mint = Color(0xFF8DFFD0);
const cyan = Color(0xFF6DE5FF);
const muted = Color(0xFFA5B4CC);
const line = Color(0xFF2A3B58);
const storage = FlutterSecureStorage();

void main() => runApp(const SwatisTrackerApp());

class SwatisTrackerApp extends StatelessWidget {
  const SwatisTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "Swati's Tracker",
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: const ColorScheme.dark(primary: mint, secondary: cyan, surface: panel),
        fontFamily: 'Roboto',
        useMaterial3: true,
        appBarTheme: const AppBarTheme(backgroundColor: bg, elevation: 0, centerTitle: false),
        inputDecorationTheme: InputDecorationTheme(
          filled: true, fillColor: panelDeep,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: line)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: line)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: mint, width: 1.4)),
          labelStyle: const TextStyle(color: muted),
        ),
      ),
      home: const TrackerHome(),
    );
  }
}

class ApiClient {
  ApiClient(this.baseUrl, this.ownerToken);
  final String baseUrl;
  final String? ownerToken;
  Uri _uri(String path) => Uri.parse('$baseUrl$path');
  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (ownerToken != null) 'Authorization': 'Bearer $ownerToken',
  };

  Future<String> register() async {
    final response = await http.post(_uri('/api/v1/register'), headers: _headers).timeout(const Duration(seconds: 20));
    if (response.statusCode != 201) throw Exception('Server registration failed (${response.statusCode}).');
    return (jsonDecode(response.body) as Map<String, dynamic>)['owner_token'] as String;
  }

  Future<Map<String, dynamic>> createSession(int minutes) async {
    final response = await http.post(_uri('/api/v1/sessions'), headers: _headers,
      body: jsonEncode({'duration_minutes': minutes})).timeout(const Duration(seconds: 20));
    if (response.statusCode != 201) throw Exception(_error(response));
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> listSessions() async {
    final response = await http.get(_uri('/api/v1/sessions'), headers: _headers).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw Exception(_error(response));
    final rows = (jsonDecode(response.body) as Map<String, dynamic>)['sessions'] as List<dynamic>;
    return rows.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> getSession(String id) async {
    final response = await http.get(_uri('/api/v1/sessions/$id'), headers: _headers).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw Exception(_error(response));
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> closeSession(String id) async {
    final response = await http.post(_uri('/api/v1/sessions/$id/close'), headers: _headers).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw Exception(_error(response));
  }

  String _error(http.Response response) {
    try { return (jsonDecode(response.body) as Map<String, dynamic>)['error']?.toString() ?? 'Request failed (${response.statusCode}).'; }
    catch (_) { return 'Request failed (${response.statusCode}).'; }
  }
}

class TrackerHome extends StatefulWidget {
  const TrackerHome({super.key});
  @override
  State<TrackerHome> createState() => _TrackerHomeState();
}

class _TrackerHomeState extends State<TrackerHome> {
  String? _baseUrl;
  String? _ownerToken;
  bool _loading = true;
  bool _creating = false;
  bool _refreshing = false;
  int _duration = 60;
  List<Map<String, dynamic>> _sessions = [];
  String? _error;

  ApiClient? get _api => _baseUrl != null && _ownerToken != null ? ApiClient(_baseUrl!, _ownerToken) : null;

  @override
  void initState() { super.initState(); _boot(); }

  Future<void> _boot() async {
    final base = await storage.read(key: 'api_base_url');
    final token = await storage.read(key: 'owner_token');
    if (!mounted) return;
    setState(() { _baseUrl = base; _ownerToken = token; _loading = false; });
    if (base != null && token != null) await _refresh();
  }

  String _normalizeUrl(String value) => value.trim().replaceFirst(RegExp(r'/+$'), '');

  Future<void> _connect(String raw) async {
    final base = _normalizeUrl(raw);
    final uri = Uri.tryParse(base);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty || !['https', 'http'].contains(uri.scheme)) {
      throw Exception('Enter a valid server URL, including https://');
    }
    if (uri.scheme != 'https' && !['localhost', '10.0.2.2'].contains(uri.host)) {
      throw Exception('Use HTTPS for a deployed server.');
    }
    final token = await ApiClient(base, null).register();
    await storage.write(key: 'api_base_url', value: base);
    await storage.write(key: 'owner_token', value: token);
    if (!mounted) return;
    setState(() { _baseUrl = base; _ownerToken = token; _error = null; });
    await _refresh();
  }

  Future<void> _refresh() async {
    if (_api == null) return;
    setState(() { _refreshing = true; _error = null; });
    try {
      final rows = await _api!.listSessions();
      if (mounted) setState(() => _sessions = rows);
    } catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    if (mounted) setState(() => _refreshing = false);
  }

  Future<void> _createLink() async {
    if (_api == null) return;
    setState(() { _creating = true; _error = null; });
    try {
      final session = await _api!.createSession(_duration);
      await _refresh();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShareCardPage(
        shareUrl: session['share_url'] as String,
        expiresAt: session['expires_at'] as String,
      )));
    } catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    if (mounted) setState(() => _creating = false);
  }

  Future<void> _settings() async {
    final controller = TextEditingController(text: _baseUrl ?? '');
    final result = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: panel, title: const Text('Server connection'),
      content: TextField(controller: controller, keyboardType: TextInputType.url,
        decoration: const InputDecoration(labelText: 'HTTPS backend URL', hintText: 'https://your-service.onrender.com')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('CONNECT'))],
    ));
    if (result == null || result.trim().isEmpty) return;
    setState(() { _loading = true; _error = null; });
    try { await _connect(result); }
    catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator(color: mint)));
    if (_api == null) return SetupScreen(onConnect: _connect);
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [BrandMark(size: 34), SizedBox(width: 11), Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text("SWATI'S TRACKER", style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
          Text('LOCATION CONTROL CENTER', style: TextStyle(fontSize: 9, color: muted, letterSpacing: 1.5)),
        ])]),
        actions: [IconButton(onPressed: _settings, icon: const Icon(Icons.tune_rounded, color: muted)), const SizedBox(width: 6)],
      ),
      body: RefreshIndicator(color: mint, backgroundColor: panel, onRefresh: _refresh,
        child: ListView(padding: const EdgeInsets.fromLTRB(18, 12, 18, 30), children: [
          const _HeroPanel(),
          const SizedBox(height: 20),
          Row(children: [const Expanded(child: Text('CREATE A CONSENT LINK', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.8, color: mint))),
            Text('EXPIRES AUTOMATICALLY', style: TextStyle(fontSize: 9, color: muted.withOpacity(.8), letterSpacing: 1))]),
          const SizedBox(height: 10),
          NeumorphicPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Link validity', style: TextStyle(fontWeight: FontWeight.w700)), const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [15, 30, 60, 120].map((m) => ChoiceChip(
              label: Text(m < 60 ? '$m min' : '${m ~/ 60} hr${m == 60 ? '' : 's'}'), selected: _duration == m,
              onSelected: (_) => setState(() => _duration = m), selectedColor: mint, backgroundColor: panelDeep,
              labelStyle: TextStyle(color: _duration == m ? bg : muted, fontWeight: FontWeight.w800), side: BorderSide(color: _duration == m ? mint : line),
            )).toList()),
            const SizedBox(height: 14),
            PrimaryButton(label: _creating ? 'CREATING SECURE LINK…' : 'GENERATE SHARE LINK', icon: Icons.add_link_rounded, onTap: _creating ? null : _createLink),
            const SizedBox(height: 10), const Text('The link never collects GPS by itself. The recipient must review the consent page, tap Share my live location, and allow browser location access.', style: TextStyle(color: muted, fontSize: 11, height: 1.45)),
          ])),
          if (_error != null) ...[const SizedBox(height: 12), _ErrorBanner(message: _error!)],
          const SizedBox(height: 23),
          Row(children: [const Expanded(child: Text('YOUR SHARING SESSIONS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.8, color: mint))),
            IconButton(onPressed: _refresh, icon: _refreshing ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: mint)) : const Icon(Icons.refresh_rounded, color: muted))]),
          if (_sessions.isEmpty) NeumorphicPanel(child: Column(children: [Icon(Icons.radar_rounded, size: 32, color: muted.withOpacity(.7)), const SizedBox(height: 10), const Text('No links created yet', style: TextStyle(fontWeight: FontWeight.w700)), const SizedBox(height: 5), const Text('Create a consent link above. Shared locations will appear here after the recipient approves GPS access.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12, height: 1.4))]))
          else ..._sessions.map((s) => Padding(padding: const EdgeInsets.only(bottom: 10), child: SessionTile(session: s, onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TrackingScreen(api: _api!, sessionId: s['id'] as String))).then((_) => _refresh())))),
          const SizedBox(height: 12), const Center(child: Text('BUILT FOR TRANSPARENT, CONSENT-BASED SHARING', style: TextStyle(color: Color(0xFF65748F), fontSize: 9, letterSpacing: 1.2))),
        ])),
    );
  }
}

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.onConnect});
  final Future<void> Function(String) onConnect;
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _controller = TextEditingController(text: const String.fromEnvironment('API_BASE_URL'));
  bool _busy = false;
  String? _error;
  Future<void> _submit() async {
    setState(() { _busy = true; _error = null; });
    try { await widget.onConnect(_controller.text); }
    catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    if (mounted) setState(() => _busy = false);
  }
  @override
  Widget build(BuildContext context) => Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(24), children: [
    const SizedBox(height: 48), const Center(child: BrandMark(size: 74)), const SizedBox(height: 25),
    const Text("SWATI'S TRACKER", textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 2)),
    const SizedBox(height: 8), const Text('ETHICAL LOCATION SHARING', textAlign: TextAlign.center, style: TextStyle(color: mint, fontSize: 10, letterSpacing: 2)),
    const SizedBox(height: 35), NeumorphicPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Connect your private server', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)), const SizedBox(height: 8),
      const Text('Deploy the included backend first, then paste its HTTPS URL here. Your owner key will be stored securely on this device.', style: TextStyle(color: muted, height: 1.5, fontSize: 12)),
      const SizedBox(height: 20), TextField(controller: _controller, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Backend URL', hintText: 'https://your-service.onrender.com')),
      if (_error != null) ...[const SizedBox(height: 10), _ErrorBanner(message: _error!)], const SizedBox(height: 16),
      PrimaryButton(label: _busy ? 'CONNECTING…' : 'CONNECT SECURELY', icon: Icons.lock_open_rounded, onTap: _busy ? null : _submit),
    ])), const SizedBox(height: 20), const Text('No stealth tracking. No location is accessed until the recipient actively chooses to share and grants permission.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11, height: 1.5)),
  ])));
}

class ShareCardPage extends StatefulWidget {
  const ShareCardPage({super.key, required this.shareUrl, required this.expiresAt});
  final String shareUrl;
  final String expiresAt;
  @override
  State<ShareCardPage> createState() => _ShareCardPageState();
}

class _ShareCardPageState extends State<ShareCardPage> {
  final _cardKey = GlobalKey();
  File? _photo;
  bool _sharing = false;
  String? _error;

  Future<void> _pickPhoto() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 88, maxWidth: 1600);
    if (picked != null && mounted) setState(() => _photo = File(picked.path));
  }

  Future<void> _share() async {
    setState(() { _sharing = true; _error = null; });
    try {
      await WidgetsBinding.instance.endOfFrame;
      final context = _cardKey.currentContext;
      if (context == null) throw Exception('Share card is not ready.');
      final boundary = context.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) throw Exception('Could not render the share card.');
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/swatis_tracker_share.png');
      await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
      final expiry = DateTime.tryParse(widget.expiresAt)?.toLocal();
      final expiryText = expiry == null ? '' : ' This link expires at ${TimeOfDay.fromDateTime(expiry).format(context)}.';
      await Share.shareXFiles([XFile(file.path)],
        text: "Swati's Tracker — I am inviting you to share your live location only if you choose. Open this link, review the details, and tap ‘Share my live location’ if you agree: ${widget.shareUrl}.$expiryText You can stop sharing at any time.");
    } catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    if (mounted) setState(() => _sharing = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Your share invitation', style: TextStyle(fontWeight: FontWeight.w800)), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))),
    body: ListView(padding: const EdgeInsets.fromLTRB(18, 8, 18, 28), children: [
      const Text('MAKE IT PERSONAL', style: TextStyle(color: mint, fontSize: 10, letterSpacing: 2, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6), const Text('Add your own photo', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
      const SizedBox(height: 6), const Text('Your photo becomes a branded invitation card. The consent notice and QR link remain visible on the card.', style: TextStyle(color: muted, fontSize: 12, height: 1.4)),
      const SizedBox(height: 16),
      Center(child: RepaintBoundary(key: _cardKey, child: _ShareArtwork(photo: _photo, url: widget.shareUrl))),
      const SizedBox(height: 16), OutlinedButton.icon(onPressed: _pickPhoto, icon: const Icon(Icons.add_a_photo_outlined), label: Text(_photo == null ? 'CHOOSE A PHOTO' : 'CHANGE PHOTO'), style: OutlinedButton.styleFrom(foregroundColor: mint, side: const BorderSide(color: line), padding: const EdgeInsets.all(14))),
      const SizedBox(height: 10), PrimaryButton(label: _sharing ? 'PREPARING SHARE…' : 'SHARE IMAGE + LINK', icon: Icons.share_rounded, onTap: _sharing ? null : _share),
      const SizedBox(height: 8), OutlinedButton.icon(onPressed: () async { await Clipboard.setData(ClipboardData(text: widget.shareUrl)); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invitation link copied'))); }, icon: const Icon(Icons.copy_rounded), label: const Text('COPY INVITATION LINK'), style: OutlinedButton.styleFrom(foregroundColor: cyan, side: const BorderSide(color: line), padding: const EdgeInsets.all(13))),
      if (_error != null) ...[const SizedBox(height: 10), _ErrorBanner(message: _error!)],
      const SizedBox(height: 13), SelectableText(widget.shareUrl, textAlign: TextAlign.center, style: const TextStyle(color: cyan, fontSize: 11)),
      const SizedBox(height: 7), const Text('Send the invitation transparently. The recipient must actively approve location sharing.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 10)),
    ]));
}

class _ShareArtwork extends StatelessWidget {
  const _ShareArtwork({required this.photo, required this.url});
  final File? photo;
  final String url;
  @override
  Widget build(BuildContext context) => Container(
    width: 330, height: 445, clipBehavior: Clip.antiAlias, decoration: BoxDecoration(borderRadius: BorderRadius.circular(26), border: Border.all(color: const Color(0xFF54718F)), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 22, offset: Offset(8, 12))]),
    child: Stack(fit: StackFit.expand, children: [
      if (photo != null) Image.file(photo!, fit: BoxFit.cover) else Container(decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF183B52), Color(0xFF171B3C), Color(0xFF080E1C)]))),
      Container(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black.withOpacity(.12), Colors.black.withOpacity(.15), const Color(0xFF07101F).withOpacity(.97)], stops: const [0, .25, .74]))),
      Positioned(left: 22, top: 22, child: Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), decoration: BoxDecoration(color: const Color(0xDD0B1425), borderRadius: BorderRadius.circular(12), border: Border.all(color: mint.withOpacity(.65))), child: const Text("SWATI'S TRACKER  /  ST", style: TextStyle(color: mint, letterSpacing: 1.3, fontSize: 10, fontWeight: FontWeight.w900)))),
      Positioned(left: 22, right: 22, bottom: 19, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('LOCATION SHARING', style: TextStyle(color: cyan, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 2)),
        const SizedBox(height: 4), const Text('Your choice.\nYour location.', style: TextStyle(color: Colors.white, height: 1.02, fontSize: 28, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8), const Text('Scan to open the invitation. GPS is shared only after you agree and allow permission.', style: TextStyle(color: Color(0xFFD6E3F5), fontSize: 10, height: 1.35)),
        const SizedBox(height: 10), Row(children: [Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)), child: QrImageView(data: url, size: 75, backgroundColor: Colors.white, padding: EdgeInsets.zero)), const SizedBox(width: 9), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('OPEN INVITATION', style: TextStyle(color: mint, fontWeight: FontWeight.w900, fontSize: 9, letterSpacing: 1.2)), const SizedBox(height: 5), Text(url, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 9, height: 1.25)), const SizedBox(height: 5), const Text('No GPS access without your action.', style: TextStyle(color: Color(0xFFB2C5D8), fontSize: 8))]))]),
      ])),
    ]),
  );
}

class TrackingScreen extends StatefulWidget {
  const TrackingScreen({super.key, required this.api, required this.sessionId});
  final ApiClient api;
  final String sessionId;
  @override
  State<TrackingScreen> createState() => _TrackingScreenState();
}

class _TrackingScreenState extends State<TrackingScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;
  Timer? _timer;
  @override
  void initState() { super.initState(); _load(); _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load(silent: true)); }
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
  Future<void> _load({bool silent = false}) async {
    try { final data = await widget.api.getSession(widget.sessionId); if (mounted) setState(() { _data = data; _error = null; _loading = false; }); }
    catch (e) { if (mounted) setState(() { _error = e.toString().replaceFirst('Exception: ', ''); _loading = false; }); }
  }
  Future<void> _close() async {
    final confirm = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(backgroundColor: panel,
      title: const Text('Close this link?'), content: const Text('The recipient will no longer be able to share a location through this link.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CLOSE LINK'))]));
    if (confirm != true) return;
    try { await widget.api.closeSession(widget.sessionId); await _load(); }
    catch (e) { if (mounted) setState(() => _error = e.toString()); }
  }
  @override
  Widget build(BuildContext context) {
    final d = _data;
    final lat = d?['latitude']; final lon = d?['longitude'];
    final hasLocation = lat != null && lon != null;
    final status = d?['status']?.toString() ?? 'waiting';
    return Scaffold(appBar: AppBar(title: const Text('Live location', style: TextStyle(fontWeight: FontWeight.w800)), actions: [IconButton(onPressed: _close, tooltip: 'Close link', icon: const Icon(Icons.link_off_rounded, color: Color(0xFFFF91AD)))]),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        NeumorphicPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Expanded(child: Text('SESSION STATUS', style: TextStyle(color: mint, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 2))), _StatusPill(status: status)]),
          const SizedBox(height: 14), Text(status == 'sharing' ? 'Location is being shared' : status == 'waiting' ? 'Waiting for permission' : status == 'stopped' ? 'Sharing was stopped' : 'This link is closed or expired', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6), const Text('The recipient controls sharing from their browser page. Updates refresh automatically while the link is active.', style: TextStyle(color: muted, fontSize: 12, height: 1.4)),
          if (_loading) const Padding(padding: EdgeInsets.only(top: 15), child: LinearProgressIndicator(color: mint, backgroundColor: line)),
        ])),
        if (_error != null) ...[const SizedBox(height: 12), _ErrorBanner(message: _error!)],
        const SizedBox(height: 15),
        if (hasLocation) ...[
          NeumorphicPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('LATEST GPS COORDINATES', style: TextStyle(color: mint, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.8)), const SizedBox(height: 14),
            _CoordinateLine(label: 'LATITUDE', value: (lat as num).toStringAsFixed(6)), const SizedBox(height: 12),
            _CoordinateLine(label: 'LONGITUDE', value: (lon as num).toStringAsFixed(6)), const SizedBox(height: 12),
            _CoordinateLine(label: 'ACCURACY', value: '${(d?['accuracy'] as num?)?.toStringAsFixed(0) ?? '—'} metres'), const SizedBox(height: 12),
            _CoordinateLine(label: 'LAST UPDATE', value: _formatDate(d?['position_at']?.toString())), const SizedBox(height: 17),
            PrimaryButton(label: 'OPEN IN MAPS', icon: Icons.map_outlined, onTap: () async { final url = Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lon'); await launchUrl(url, mode: LaunchMode.externalApplication); }),
          ])),
        ] else NeumorphicPanel(child: Column(children: [Icon(status == 'waiting' ? Icons.hourglass_top_rounded : Icons.location_disabled_rounded, color: muted, size: 34), const SizedBox(height: 10),
          Text(status == 'waiting' ? 'No location shared yet' : 'No active GPS update', style: const TextStyle(fontWeight: FontWeight.w800)), const SizedBox(height: 5),
          const Text('Coordinates appear here only after the recipient accepts the location request and their browser sends a GPS update.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11, height: 1.45))])),
        const SizedBox(height: 12),
        if (d?['expires_at'] != null) Text('LINK EXPIRY  ·  ${_formatDate(d!['expires_at'] as String)}', textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 10, letterSpacing: .5)),
        const SizedBox(height: 12), OutlinedButton.icon(onPressed: () => _load(), icon: const Icon(Icons.refresh_rounded), label: const Text('REFRESH NOW'), style: OutlinedButton.styleFrom(foregroundColor: mint, side: const BorderSide(color: line), padding: const EdgeInsets.all(13))),
      ]));
  }
}

String _formatDate(String? raw) {
  if (raw == null) return '—';
  final dt = DateTime.tryParse(raw)?.toLocal();
  if (dt == null) return raw;
  final date = '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  final time = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
  return '$date $time';
}

class SessionTile extends StatelessWidget {
  const SessionTile({super.key, required this.session, required this.onTap});
  final Map<String, dynamic> session;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final status = session['status']?.toString() ?? 'waiting';
    final hasLocation = session['latitude'] != null;
    return NeumorphicPanel(child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(18), child: Row(children: [
      Container(width: 43, height: 43, decoration: BoxDecoration(color: panelDeep, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)), child: Icon(hasLocation ? Icons.my_location_rounded : Icons.radar_rounded, color: hasLocation ? mint : cyan)),
      const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(hasLocation ? 'GPS location received' : 'Location request', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)), const SizedBox(height: 4), Text('Created ${_formatDate(session['created_at']?.toString())}', style: const TextStyle(color: muted, fontSize: 10))])),
      _StatusPill(status: status), const SizedBox(width: 5), const Icon(Icons.chevron_right_rounded, color: muted),
    ])));
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});
  final String status;
  @override
  Widget build(BuildContext context) {
    final color = status == 'sharing' ? mint : status == 'waiting' ? cyan : const Color(0xFFFFA4BD);
    final text = status.toUpperCase();
    return Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5), decoration: BoxDecoration(color: color.withOpacity(.09), borderRadius: BorderRadius.circular(20), border: Border.all(color: color.withOpacity(.45))), child: Text(text, style: TextStyle(color: color, fontSize: 8, fontWeight: FontWeight.w900, letterSpacing: .8)));
  }
}

class _CoordinateLine extends StatelessWidget {
  const _CoordinateLine({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Row(children: [SizedBox(width: 100, child: Text(label, style: const TextStyle(color: muted, fontSize: 9, letterSpacing: 1.2, fontWeight: FontWeight.w800))), Expanded(child: SelectableText(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)))]);
}

class _HeroPanel extends StatelessWidget {
  const _HeroPanel();
  @override
  Widget build(BuildContext context) => NeumorphicPanel(child: Row(children: [
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('ETHICAL HACKER MODE', style: TextStyle(color: mint, fontSize: 9, letterSpacing: 1.8, fontWeight: FontWeight.w900)), const SizedBox(height: 7), const Text('Signal, not\nsurveillance.', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900, height: 1.05, letterSpacing: -.6)), const SizedBox(height: 8), const Text('A transparent location-sharing console.', style: TextStyle(color: muted, fontSize: 11))]),
    Container(width: 75, height: 75, decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), color: panelDeep, border: Border.all(color: line), boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 10, offset: Offset(5, 5)), BoxShadow(color: Color(0x223E5C7D), blurRadius: 10, offset: Offset(-4, -4))]), child: const Icon(Icons.radar_rounded, color: cyan, size: 38)),
  ]));
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 44});
  final double size;
  @override
  Widget build(BuildContext context) => Container(width: size, height: size, alignment: Alignment.center, decoration: BoxDecoration(borderRadius: BorderRadius.circular(size * .31), color: panel, border: Border.all(color: line), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 9, offset: Offset(5, 5)), BoxShadow(color: Color(0x223A5576), blurRadius: 8, offset: Offset(-4, -4))]), child: Text('ST', style: TextStyle(color: mint, fontWeight: FontWeight.w900, fontSize: size * .32, letterSpacing: 1)));
}

class NeumorphicPanel extends StatelessWidget {
  const NeumorphicPanel({super.key, required this.child, this.padding = const EdgeInsets.all(17)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(padding: padding, decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(21), border: Border.all(color: const Color(0xFF1D2C45)), boxShadow: const [BoxShadow(color: Color(0x99030710), blurRadius: 18, offset: Offset(8, 8)), BoxShadow(color: Color(0x222F4968), blurRadius: 15, offset: Offset(-6, -6))]), child: child);
}

class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, required this.icon, required this.onTap});
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => SizedBox(width: double.infinity, child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), gradient: const LinearGradient(colors: [mint, cyan]), boxShadow: [BoxShadow(color: mint.withOpacity(.12), blurRadius: 18, offset: const Offset(0, 6))]), child: FilledButton.icon(
    onPressed: onTap, icon: Icon(icon, color: bg, size: 18), label: Text(label, style: const TextStyle(color: bg, fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: .8)),
    style: FilledButton.styleFrom(backgroundColor: Colors.transparent, disabledBackgroundColor: Colors.transparent, foregroundColor: bg, shadowColor: Colors.transparent, padding: const EdgeInsets.symmetric(vertical: 16), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
  )));
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFF3B1D31), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFF8D4965))), child: Text(message, style: const TextStyle(color: Color(0xFFFFC1D3), fontSize: 11)));
}
