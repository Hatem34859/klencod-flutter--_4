import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

// غيّر هذين السطرين فقط (رابط خادمك وكلمة السر التي وضعتها فيه)
const serverUrl = 'https://YOUR-SERVER.example.com';
const appToken = 'CHANGE-ME';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF00796B)),
        builder: (c, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final picker = ImagePicker();
  XFile? video, face;
  VideoPlayerController? player;
  String? resultUrl, message;
  bool consent = false, busy = false;
  double seconds = 0;

  Future<void> pickVideo() async {
    final file = await picker.pickVideo(source: ImageSource.gallery);
    if (file == null) return;
    final check = VideoPlayerController.file(File(file.path));
    try {
      await check.initialize();
      final length = check.value.duration.inMilliseconds / 1000;
      if (!mounted) return;
      setState(() {
        if (length > 30) {
          message = 'الفيديو أطول من 30 ثانية. اختر مقطعاً أقصر.';
        } else {
          video = file;
          seconds = length;
          message = null;
        }
      });
    } catch (_) {
      if (mounted) setState(() => message = 'تعذر فتح هذا الفيديو.');
    } finally {
      await check.dispose();
    }
  }

  Future<void> pickFace() async {
    final file = await picker.pickImage(
        source: ImageSource.gallery, maxWidth: 1600);
    if (file != null && mounted) setState(() => face = file);
  }

  Future<void> start() async {
    setState(() {
      busy = true;
      resultUrl = null;
      message = 'جارٍ رفع الملفات...';
    });
    await player?.dispose();
    player = null;
    try {
      final req = http.MultipartRequest('POST', Uri.parse('$serverUrl/jobs'))
        ..headers['x-app-token'] = appToken
        ..fields['consent'] = 'true'
        ..fields['seconds'] = seconds.toStringAsFixed(2)
        ..files.add(await http.MultipartFile.fromPath('video', video!.path))
        ..files.add(await http.MultipartFile.fromPath('face', face!.path));
      final res = await http.Response.fromStream(await req.send());
      if (res.statusCode != 200) throw 'رفض الخادم الطلب (${res.statusCode})';
      final id = jsonDecode(res.body)['id'];

      setState(() => message = 'جارٍ تبديل الوجه، قد يستغرق دقائق...');
      for (var i = 0; i < 200; i++) {
        await Future.delayed(const Duration(seconds: 3));
        final r = await http.get(Uri.parse('$serverUrl/jobs/$id'),
            headers: {'x-app-token': appToken});
        if (r.statusCode != 200) throw 'تعذر متابعة الطلب';
        final job = jsonDecode(r.body);
        if (job['status'] == 'error') throw 'فشلت المعالجة أو رُفض المحتوى';
        if (job['status'] == 'done') {
          final url = '$serverUrl/results/$id';
          final p = VideoPlayerController.networkUrl(Uri.parse(url),
              httpHeaders: {'x-app-token': appToken});
          await p.initialize();
          if (!mounted) return;
          setState(() {
            player = p;
            resultUrl = url;
            message = 'الفيديو جاهز';
          });
          return;
        }
      }
      throw 'انتهت مهلة الانتظار';
    } catch (e) {
      if (mounted) setState(() => message = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    player?.dispose();
    super.dispose();
  }

  Widget pickCard(String title, IconData icon, XFile? file, VoidCallback tap) =>
      Card(
        child: ListTile(
          contentPadding: const EdgeInsets.all(16),
          leading: Icon(file == null ? icon : Icons.check_circle, size: 36),
          title: Text(title),
          subtitle: Text(file?.name ?? 'اضغط للاختيار'),
          onTap: busy ? null : tap,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ready = video != null && face != null && consent && !busy;
    return Scaffold(
      appBar: AppBar(title: const Text('تبديل الوجه في الفيديو')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          pickCard('الفيديو (حتى 30 ثانية)', Icons.movie, video, pickVideo),
          pickCard('صورة الوجه الجديد', Icons.face, face, pickFace),
          CheckboxListTile(
            value: consent,
            onChanged: busy ? null : (v) => setState(() => consent = v!),
            title: const Text(
                'كل من يظهر وجهه بالغ (18+) ووافق على هذا التعديل'),
          ),
          FilledButton(
              onPressed: ready ? start : null,
              child: const Text('ابدأ التبديل')),
          const SizedBox(height: 16),
          if (busy) const LinearProgressIndicator(),
          if (message != null) Text(message!, textAlign: TextAlign.center),
          if (player != null) ...[
            const SizedBox(height: 16),
            AspectRatio(
                aspectRatio: player!.value.aspectRatio,
                child: VideoPlayer(player!)),
            IconButton(
              iconSize: 48,
              icon: Icon(player!.value.isPlaying
                  ? Icons.pause_circle
                  : Icons.play_circle),
              onPressed: () => setState(() => player!.value.isPlaying
                  ? player!.pause()
                  : player!.play()),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('تحميل الفيديو'),
              onPressed: () => launchUrl(
                  Uri.parse('$resultUrl?token=$appToken'),
                  mode: LaunchMode.externalApplication),
            ),
          ],
        ],
      ),
    );
  }
}
