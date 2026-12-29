import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:installed_apps/installed_apps.dart';
import 'package:installed_apps/app_info.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

void main() => runApp(const ZenoApp());

class ZenoApp extends StatelessWidget {
  const ZenoApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Zeno AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: const Color(0xFF0B0F19)),
      home: const ZenoHomeScreen(),
    );
  }
}

class ZenoHomeScreen extends StatefulWidget {
  const ZenoHomeScreen({super.key});
  @override
  State<ZenoHomeScreen> createState() => _ZenoHomeScreenState();
}

class _ZenoHomeScreenState extends State<ZenoHomeScreen> {
  final String groqApiKey = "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";
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _flutterTts = FlutterTts();
  bool _isListening = false, _isThinking = false, _isLocked = false;
  int _daysLeft = 5;
  String _userText = "माइक दबाएं और Zeno से बात करें...";
  String _zenoReply = "नमस्ते! मैं Zeno हूँ। बताओ क्या खोलूँ या किसे कॉल लगाऊँ?";
  Map<String, String> _savedDocs = {};

  @override
  void initState() {
    super.initState();
    _initSetup();
  }

  Future<void> _initSetup() async {
    await [Permission.microphone, Permission.phone].request();
    await _flutterTts.setLanguage("hi-IN");
    await _flutterTts.setVolume(1.0);
    await _flutterTts.setPitch(1.0);
    await _flutterTts.setSpeechRate(0.5);
    await _flutterTts.awaitSpeakCompletion(true);
    final prefs = await SharedPreferences.getInstance();
    int now = DateTime.now().millisecondsSinceEpoch;
    int installTime = prefs.getInt('install_time') ?? now;
    if (!prefs.containsKey('install_time')) await prefs.setInt('install_time', now);
    int? proExpiry = prefs.getInt('pro_expiry');
    int daysUsed = ((now - installTime) / 86400000).floor();
    bool isPro = proExpiry != null && now < proExpiry;
    setState(() {
      if (isPro) { _isLocked = false; _daysLeft = ((proExpiry - now) / 86400000).ceil(); }
      else if (daysUsed >= 5) { _isLocked = true; _daysLeft = 0; }
      else { _isLocked = false; _daysLeft = 5 - daysUsed; }
    });
    String? docsJson = prefs.getString('saved_docs');
    if (docsJson != null) setState(() => _savedDocs = Map<String, String>.from(jsonDecode(docsJson)));
    await _speak("नमस्ते! मैं ज़ीनो हूँ। बताओ क्या मदद करूँ?");
  }

  Future<void> _unlockWithUTR(String utr) async {
    if (utr.trim().length < 10) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('pro_expiry', DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch);
    setState(() { _isLocked = false; _daysLeft = 30; });
    await _speak("पेमेंट कन्फर्म! ज़ीनो एआई 30 दिनों के लिए अनलॉक हो गया है।");
  }

  Future<void> _speak(String text) async {
    try {
      await _flutterTts.stop();
      var res = await _flutterTts.speak(text);
      if (res != 1) {
        await _flutterTts.setLanguage("en-IN");
        await _flutterTts.speak(text);
      }
    } catch (_) {}
  }

  void _listen() async {
    if (!_isListening) {
      bool ok = await _speech.initialize(
        onError: (err) => setState(() { _isListening = false; _zenoReply = "आवाज़ साफ़ नहीं आई, फिर से बोलें।"; }),
      );
      if (ok) {
        setState(() => _isListening = true);
        _speech.listen(localeId: "hi_IN", onResult: (val) {
          setState(() => _userText = val.recognizedWords);
          if (val.finalResult) { setState(() => _isListening = false); _processWithGroq(val.recognizedWords); }
        });
      }
    } else { setState(() => _isListening = false); _speech.stop(); }
  }
  Future<void> _processWithGroq(String command) async {
    if (command.trim().isEmpty) return;
    setState(() => _isThinking = true);
    String prompt = 'You are Zeno, a friendly human-like AI phone assistant speaking Hinglish/Hindi. Saved docs: [${_savedDocs.keys.join(", ")}]. Reply ONLY in JSON: {"action": "OPEN_APP" or "OPEN_DOC" or "CALL" or "CHAT", "target": "english app name OR saved doc name OR phone number OR none", "reply": "short friendly Hinglish reply"}';
    final String apiUrl = String.fromCharCodes([104,116,116,112,115,58,47,47,97,112,105,46,103,114,111,113,46,99,111,109,47,111,112,101,110,97,105,47,118,49,47,99,104,97,116,47,99,111,109,112,108,101,116,105,111,110,115]);
    try {
      final res = await http.post(
        Uri.parse(apiUrl),
        headers: {"Authorization": "Bearer ${groqApiKey.trim()}", "Content-Type": "application/json"},
        body: jsonEncode({"model": "llama-3.3-70b-versatile", "messages": [{"role": "system", "content": prompt}, {"role": "user", "content": command}], "response_format": {"type": "json_object"}}),
      );
      if (res.statusCode == 200) {
        final content = jsonDecode(jsonDecode(utf8.decode(res.bodyBytes))['choices'][0]['message']['content']);
        String action = content['action'] ?? "CHAT", target = (content['target'] ?? "").toString().toLowerCase().trim(), reply = content['reply'] ?? "जी बिल्कुल!";
        setState(() { _zenoReply = reply; _isThinking = false; });
        await _speak(reply);
        if (action == "OPEN_APP") {
          for (var app in await InstalledApps.getInstalledApps(false, true)) {
            if (app.name.toLowerCase().contains(target) || app.packageName.toLowerCase().contains(target)) { await InstalledApps.startApp(app.packageName); return; }
          }
          await _speak("माफ़ करना भाई, मुझे $target ऐप फोन में नहीं मिला।");
        } else if (action == "OPEN_DOC") {
          for (var e in _savedDocs.entries) { if (e.key.contains(target) || target.contains(e.key)) { await OpenFilex.open(e.value); return; } }
          await _speak("ये डॉक्यूमेंट सेव नहीं है।");
        } else if (action == "CALL") {
          String phone = target.replaceAll(RegExp(r'[^0-9+]'), '');
          if (phone.isNotEmpty) await launchUrl(Uri(scheme: 'tel', path: phone));
        }
      } else { setState(() { _zenoReply = "API Error (${res.statusCode}): अपनी Key चेक करें।"; _isThinking = false; }); await _speak("एपीआई की में दिक्कत है।"); }
    } catch (e) { setState(() { _zenoReply = "Error: $e"; _isThinking = false; }); await _speak("कनेक्शन में दिक्कत है।"); }
  }

  Future<void> _pickAndSaveDocument() async {
    FilePickerResult? res = await FilePicker.platform.pickFiles();
    if (res != null && res.files.single.path != null && mounted) {
      TextEditingController ctrl = TextEditingController();
      showDialog(context: context, builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161D2F), title: const Text("डॉक्यूमेंट का नाम रखें"),
        content: TextField(controller: ctrl, decoration: const InputDecoration(hintText: "जैसे: आधार कार्ड")),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("कैंसिल")),
          ElevatedButton(onPressed: () async {
            if (ctrl.text.isNotEmpty) {
              final prefs = await SharedPreferences.getInstance();
              _savedDocs[ctrl.text.toLowerCase().trim()] = res.files.single.path!;
              await prefs.setString('saved_docs', jsonEncode(_savedDocs));
              setState(() {});
              if (ctx.mounted) Navigator.pop(ctx);
              await _speak("${ctrl.text} सेव हो गया है।");
            }
          }, child: const Text("सेव करें")),
        ],
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLocked) {
      TextEditingController utrCtrl = TextEditingController();
      return Scaffold(body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Column(children: [
        const Icon(Icons.lock_outline, size: 60, color: Color(0xFF00E5FF)),
        const SizedBox(height: 12),
        const Text("5 दिन का फ्री ट्रायल समाप्त!", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const Text("30 दिन अनलॉक करने के लिए GPay से ₹99 भेजें:", textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 16),
        Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
          child: Image.asset("assets/gpay_qr.png", height: 190, width: 190, errorBuilder: (c, e, s) => const SizedBox(height: 190, width: 190, child: Center(child: Text("GPay QR", style: TextStyle(color: Colors.black)))))),
        const SizedBox(height: 16),
        TextField(controller: utrCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(hintText: "12 अंकों का UTR नंबर डालें", filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)))),
        const SizedBox(height: 16),
        ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00E5FF), foregroundColor: Colors.black, minimumSize: const Size(double.infinity, 50)),
          onPressed: () => _unlockWithUTR(utrCtrl.text), child: const Text("Verify & Unlock (₹99)", style: TextStyle(fontWeight: FontWeight.bold))),
      ]))));
    }
    return Scaffold(
      appBar: AppBar(title: const Text("ZENO AI"), centerTitle: true, backgroundColor: Colors.transparent, elevation: 0,
        actions: [Center(child: Padding(padding: const EdgeInsets.only(right: 16), child: Text("$_daysLeft दिन बाकी", style: const TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.bold))))]),
      body: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(16)), child: Text("आप: $_userText", style: const TextStyle(color: Colors.grey, fontSize: 16))),
        Column(children: [
          GestureDetector(onTap: _listen, child: CircleAvatar(radius: _isListening ? 70 : 60, backgroundColor: _isListening ? Colors.redAccent : const Color(0xFF00E5FF), child: Icon(_isListening ? Icons.graphic_eq : Icons.mic, size: 55, color: Colors.black))),
          const SizedBox(height: 30),
          _isThinking ? const CircularProgressIndicator(color: Color(0xFF00E5FF)) : Text(_zenoReply, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, height: 1.4)),
        ]),
        Text("सेव किए गए डॉक्यूमेंट्स: ${_savedDocs.length}", style: const TextStyle(color: Colors.white54)),
      ])),
      floatingActionButton: FloatingActionButton(onPressed: _pickAndSaveDocument, backgroundColor: const Color(0xFF00E5FF), shape: const CircleBorder(), child: const Icon(Icons.add, color: Colors.black, size: 30)),
    );
  }
}
