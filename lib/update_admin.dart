part of 'main.dart';

// ---------------------------------------------------------------------------
// Admin app-update publisher (v1.13):
//  - Pick an APK from the phone, auto-detect versionCode/versionName by
//    parsing the binary AndroidManifest.xml inside the APK (minimal ZIP +
//    AXML parser below, no extra dependency), upload it streamed to
//    Cloudflare R2 through the Worker /admin/upload-apk endpoint with a
//    progress bar, then auto-save + publish the update config.
//  - Or paste a direct APK link: HEAD fetch for size/filename, version
//    guessed from the filename, admin confirms, config saved + published.
//  - Publish/unpublish + force-update toggles, current config display.
// Config lives in config/app: updateUrl, latestVersionCode,
// latestVersionName, updateSize, updateFileName, updateSource,
// updatePublished, forceUpdate, minVersionCode, updateMessage.
// ---------------------------------------------------------------------------

class ApkInfo {
  final int? versionCode;
  final String versionName;
  final String packageName;
  const ApkInfo({this.versionCode, this.versionName = '', this.packageName = ''});
}

/// Version guess from a filename like lumi-1.13.0+14.apk / app_v2.0.1_21.apk.
(int?, String) versionFromFilename(String name) {
  final plus = RegExp(r'(\d+\.\d+(?:\.\d+)?)\+(\d+)').firstMatch(name);
  if (plus != null) {
    return (int.tryParse(plus.group(2)!), plus.group(1)!);
  }
  final dotted = RegExp(r'[vV]?(\d+)\.(\d+)\.(\d+)').firstMatch(name);
  final name3 = dotted == null
      ? ''
      : '${dotted.group(1)}.${dotted.group(2)}.${dotted.group(3)}';
  // Trailing _14 / -14 / (14) before .apk is often the versionCode.
  final code = RegExp(r'[_.\-](\d{1,6})\.apk$', caseSensitive: false)
      .firstMatch(name);
  return (code == null ? null : int.tryParse(code.group(1)!), name3);
}

// --- Minimal ZIP reader: locate + inflate one entry (AndroidManifest.xml) ---

Future<Uint8List?> _zipEntryBytes(File file, String entryName) async {
  final raf = await file.open();
  try {
    final len = await raf.length();
    if (len < 22) return null;
    // Find End Of Central Directory in the last 64KB (+ comment).
    final tailLen = math.min(len, 65557);
    await raf.setPosition(len - tailLen);
    final tail = await raf.read(tailLen);
    int eocd = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (tail[i] == 0x50 && tail[i + 1] == 0x4B && tail[i + 2] == 0x05 &&
          tail[i + 3] == 0x06) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) return null;
    final td = ByteData.sublistView(tail);
    final cdSize = td.getUint32(eocd + 12, Endian.little);
    final cdOffset = td.getUint32(eocd + 16, Endian.little);
    if (cdOffset + cdSize > len || cdSize > 64 * 1024 * 1024) return null;
    await raf.setPosition(cdOffset);
    final cd = await raf.read(cdSize);
    final cbd = ByteData.sublistView(cd);
    var p = 0;
    while (p + 46 <= cd.length) {
      if (cbd.getUint32(p, Endian.little) != 0x02014b50) break;
      final method = cbd.getUint16(p + 10, Endian.little);
      final compSize = cbd.getUint32(p + 20, Endian.little);
      final nameLen = cbd.getUint16(p + 28, Endian.little);
      final extraLen = cbd.getUint16(p + 30, Endian.little);
      final commentLen = cbd.getUint16(p + 32, Endian.little);
      final localOffset = cbd.getUint32(p + 42, Endian.little);
      if (p + 46 + nameLen > cd.length) break;
      final name = utf8.decode(
          cd.sublist(p + 46, p + 46 + nameLen),
          allowMalformed: true);
      if (name == entryName) {
        // Local header: 30 bytes + name + extra, then the data.
        await raf.setPosition(localOffset);
        final lh = await raf.read(30);
        if (lh.length < 30) return null;
        final lbd = ByteData.sublistView(lh);
        if (lbd.getUint32(0, Endian.little) != 0x04034b50) return null;
        final lNameLen = lbd.getUint16(26, Endian.little);
        final lExtraLen = lbd.getUint16(28, Endian.little);
        await raf.setPosition(localOffset + 30 + lNameLen + lExtraLen);
        final comp = await raf.read(compSize);
        if (method == 0) return comp;
        if (method == 8) {
          final out = ZLibDecoder(raw: true).convert(comp);
          return Uint8List.fromList(out);
        }
        return null;
      }
      p += 46 + nameLen + extraLen + commentLen;
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    await raf.close();
  }
}

// --- Minimal binary AndroidManifest.xml (AXML) parser ---

ApkInfo? parseAxmlManifest(Uint8List bytes) {
  try {
    if (bytes.length < 8) return null;
    final bd = ByteData.sublistView(bytes);
    if (bd.getUint32(0, Endian.little) != 0x00080003) return null;
    var strings = <String>[];
    String pool(int idx) =>
        (idx >= 0 && idx < strings.length) ? strings[idx] : '';

    var off = 8;
    while (off + 8 <= bytes.length) {
      final type = bd.getUint16(off, Endian.little);
      final headerSize = bd.getUint16(off + 2, Endian.little);
      final size = bd.getUint32(off + 4, Endian.little);
      if (size < 8 || off + size > bytes.length + 8) break;
      if (type == 0x0001) {
        // String pool chunk.
        final count = bd.getUint32(off + 8, Endian.little);
        final flags = bd.getUint32(off + 16, Endian.little);
        final stringsStart = bd.getUint32(off + 20, Endian.little);
        final utf8Pool = (flags & 0x100) != 0;
        strings = List<String>.filled(count, '');
        for (var i = 0; i < count; i++) {
          final rel = bd.getUint32(off + headerSize + i * 4, Endian.little);
          var p = off + stringsStart + rel;
          if (p >= bytes.length) continue;
          if (utf8Pool) {
            // char length, then byte length (each 1-2 bytes), then bytes.
            var b = bytes[p++];
            if ((b & 0x80) != 0) p++;
            b = bytes[p++];
            var byteLen = b & 0x7F;
            if ((b & 0x80) != 0) byteLen = (byteLen << 8) | bytes[p++];
            final end = math.min(bytes.length, p + byteLen);
            strings[i] =
                utf8.decode(bytes.sublist(p, end), allowMalformed: true);
          } else {
            var charLen = bd.getUint16(p, Endian.little);
            p += 2;
            if ((charLen & 0x8000) != 0) {
              charLen = ((charLen & 0x7FFF) << 16) |
                  bd.getUint16(p, Endian.little);
              p += 2;
            }
            final units = <int>[];
            for (var c = 0; c < charLen && p + 2 <= bytes.length; c++) {
              units.add(bd.getUint16(p, Endian.little));
              p += 2;
            }
            strings[i] = String.fromCharCodes(units);
          }
        }
      } else if (type == 0x0102) {
        // Start element.
        final nameIdx = bd.getUint32(off + 20, Endian.little);
        if (pool(nameIdx) == 'manifest') {
          final attrStart = bd.getUint16(off + 24, Endian.little);
          final attrSize = bd.getUint16(off + 26, Endian.little);
          final attrCount = bd.getUint16(off + 28, Endian.little);
          int? versionCode;
          var versionName = '';
          var packageName = '';
          for (var i = 0; i < attrCount; i++) {
            final a = off + 16 + attrStart + i * attrSize;
            if (a + 20 > bytes.length) break;
            final aName = pool(bd.getUint32(a + 4, Endian.little));
            final rawIdx = bd.getUint32(a + 8, Endian.little);
            final dataType = bytes[a + 15];
            final data = bd.getUint32(a + 16, Endian.little);
            String strVal() {
              if (rawIdx != 0xFFFFFFFF) return pool(rawIdx);
              if (dataType == 0x03) return pool(data);
              return '';
            }

            if (aName == 'versionCode') {
              versionCode = (dataType == 0x10 || dataType == 0x11)
                  ? data
                  : int.tryParse(strVal());
            } else if (aName == 'versionName') {
              versionName = strVal();
            } else if (aName == 'package') {
              packageName = strVal();
            }
          }
          return ApkInfo(
              versionCode: versionCode,
              versionName: versionName,
              packageName: packageName);
        }
      }
      off += size;
    }
  } catch (_) {}
  return null;
}

Future<ApkInfo?> readApkInfo(File file) async {
  final manifest = await _zipEntryBytes(file, 'AndroidManifest.xml');
  if (manifest == null) return null;
  return parseAxmlManifest(manifest);
}

// ---------------------------------------------------------------------------
// Admin update publisher page
// ---------------------------------------------------------------------------

class AdminUpdatePage extends StatefulWidget {
  final AppUser me;
  const AdminUpdatePage({super.key, required this.me});
  @override
  State<AdminUpdatePage> createState() => _AdminUpdatePageState();
}

class _AdminUpdatePageState extends State<AdminUpdatePage> {
  final linkC = TextEditingController();
  final latestC = TextEditingController();
  final nameC = TextEditingController();
  final minC = TextEditingController();
  final urlC = TextEditingController();
  final msgC = TextEditingController();
  bool _loaded = false;
  bool busy = false;
  double? uploadProgress;
  String status = '';
  // Fetched link info awaiting confirm.
  int? linkSize;
  String linkFileName = '';

  @override
  void dispose() {
    for (final c in [linkC, latestC, nameC, minC, urlC, msgC]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _setCfg(Map<String, dynamic> v, String log) async {
    await db.collection('config').doc('app').set(v, SetOptions(merge: true));
    await adminLog(widget.me, log, v.toString());
  }

  void _loadOnce(Map<String, dynamic> cfg) {
    if (_loaded) return;
    _loaded = true;
    latestC.text = '${(cfg['latestVersionCode'] as num?)?.toInt() ?? 0}';
    nameC.text = (cfg['latestVersionName'] ?? '').toString();
    minC.text = '${(cfg['minVersionCode'] as num?)?.toInt() ?? 0}';
    urlC.text = (cfg['updateUrl'] ?? '').toString();
    msgC.text =
        (cfg['updateMessage'] ?? 'A new version is available. Please update.')
            .toString();
  }

  Future<bool> _confirmVersion({
    required String title,
    required String detail,
    required int? detectedCode,
    required String detectedName,
    required int currentLatest,
  }) async {
    final codeC = TextEditingController(
        text: '${detectedCode ?? (currentLatest > 0 ? currentLatest + 1 : appVersionCode + 1)}');
    final vNameC = TextEditingController(text: detectedName);
    final ok = await lumiDialog<bool>(context,
        title: title,
        subtitle: detail,
        child: Column(children: [
          TextField(
            controller: codeC,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: textMain),
            decoration: inputDeco(
                detectedCode != null
                    ? 'Version code (auto-detected)'
                    : 'Version code (check & confirm)',
                CupertinoIcons.number),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: vNameC,
            style: const TextStyle(color: textMain),
            decoration: inputDeco('Version name (e.g. 1.13.0)',
                CupertinoIcons.tag_fill),
          ),
        ]),
        actions: [
          lumiCancelBtn(context),
          lumiActionBtn('Publish update', () {
            latestC.text = codeC.text.trim();
            nameC.text = vNameC.text.trim();
            Navigator.pop(context, true);
          }),
        ]);
    return ok == true;
  }

  Future<void> _pickAndUpload(Map<String, dynamic> cfg) async {
    if (busy) return;
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['apk'],
      withData: false,
    );
    final path = picked?.files.single.path;
    if (path == null || !mounted) return;
    final file = File(path);
    final fileName = picked!.files.single.name;
    final size = await file.length();
    setState(() {
      busy = true;
      status = 'Reading APK version...';
    });
    var info = await readApkInfo(file);
    var code = info?.versionCode;
    var vName = info?.versionName ?? '';
    if (code == null) {
      final (fc, fn) = versionFromFilename(fileName);
      code = fc;
      if (vName.isEmpty) vName = fn;
    }
    if (!mounted) return;
    setState(() => busy = false);
    final currentLatest = (cfg['latestVersionCode'] as num?)?.toInt() ?? 0;
    final ok = await _confirmVersion(
      title: 'Upload & publish APK',
      detail: '$fileName • ${fmtBytes(size)}'
          '${(info?.packageName ?? '').isNotEmpty ? '\nPackage: ${info!.packageName}' : ''}'
          '${code != null ? '\nVersion auto-detected from the APK.' : '\nVersion could not be read from the APK — confirm it below.'}',
      detectedCode: code,
      detectedName: vName,
      currentLatest: currentLatest,
    );
    if (!ok || !mounted) return;
    final versionCode = int.tryParse(latestC.text.trim()) ?? 0;
    if (versionCode <= 0) {
      showToast(context, 'Enter a valid version code', error: true);
      return;
    }
    setState(() {
      busy = true;
      uploadProgress = 0;
      status = 'Uploading APK to Cloudflare...';
    });
    try {
      final token = await auth.currentUser?.getIdToken();
      final uri = Uri.parse('$r2UploadEndpoint/admin/upload-apk').replace(
          queryParameters: {
            'versionCode': '$versionCode',
            'versionName': nameC.text.trim(),
            'fileName': fileName,
          });
      final req = http.StreamedRequest('POST', uri);
      req.headers['authorization'] = 'Bearer ${token ?? ''}';
      req.headers['content-type'] = 'application/vnd.android.package-archive';
      req.contentLength = size;
      final respFuture = req.send();
      var sent = 0;
      var lastPct = -1;
      await req.sink.addStream(file.openRead().map((chunk) {
        sent += chunk.length;
        final pct = size == 0 ? 100 : (sent * 100 ~/ size);
        if (pct != lastPct && mounted) {
          lastPct = pct;
          setState(() {
            uploadProgress = size == 0 ? 1 : sent / size;
            status =
                'Uploading APK... $pct% (${fmtBytes(sent)} / ${fmtBytes(size)})';
          });
        }
        return chunk;
      }));
      await req.sink.close();
      final resp = await respFuture.timeout(const Duration(minutes: 15));
      final body = await resp.stream.bytesToString();
      if (resp.statusCode != 200) {
        throw resp.statusCode == 404
            ? 'Worker endpoint not found — deploy the updated worker.js in Cloudflare first.'
            : 'Upload failed (${resp.statusCode}): $body';
      }
      final data = jsonDecode(body) as Map<String, dynamic>;
      final url = (data['url'] ?? '').toString();
      if (url.isEmpty) throw 'Upload finished but no URL returned';
      urlC.text = url;
      await _setCfg({
        'updateUrl': url,
        'latestVersionCode': versionCode,
        'latestVersionName': nameC.text.trim(),
        'updateSize': size,
        'updateFileName': fileName,
        'updateSource': 'upload',
        'updatePublished': true,
        'updateMessage': msgC.text.trim().isEmpty
            ? 'A new version is available. Please update.'
            : msgC.text.trim(),
        'updatePublishedAt': FieldValue.serverTimestamp(),
      }, 'update_apk_upload_v$versionCode');
      if (mounted) {
        showToast(context, 'Update v$versionCode published for all users');
      }
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          uploadProgress = null;
          status = '';
        });
      }
    }
  }

  Future<void> _fetchLink(Map<String, dynamic> cfg) async {
    final url = linkC.text.trim();
    if (busy) return;
    if (!url.startsWith('http')) {
      showToast(context, 'Paste a direct APK link first', error: true);
      return;
    }
    setState(() {
      busy = true;
      status = 'Fetching link info...';
      linkSize = null;
      linkFileName = '';
    });
    try {
      var res = await http
          .head(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      var headers = res.headers;
      if (res.statusCode >= 400) {
        // Some hosts reject HEAD; probe with a 1-byte range GET.
        final probe = http.Request('GET', Uri.parse(url))
          ..headers['range'] = 'bytes=0-0';
        final streamed =
            await probe.send().timeout(const Duration(seconds: 20));
        headers = streamed.headers;
        await streamed.stream.drain<void>();
        if (streamed.statusCode >= 400) {
          throw 'Link returned ${streamed.statusCode}';
        }
      }
      var fileName = '';
      final disp = headers['content-disposition'] ?? '';
      final dm = RegExp(r'filename\*?=(?:UTF-8..)?["]?([^";]+)["]?')
          .firstMatch(disp);
      if (dm != null) fileName = Uri.decodeComponent(dm.group(1)!);
      if (fileName.isEmpty) {
        final seg = Uri.parse(url).pathSegments;
        fileName = seg.isEmpty ? 'update.apk' : seg.last;
      }
      int? size = int.tryParse(headers['content-length'] ?? '');
      final range = headers['content-range'] ?? '';
      final rm = RegExp(r'/(\d+)$').firstMatch(range);
      if (rm != null) size = int.tryParse(rm.group(1)!);
      if (!mounted) return;
      setState(() {
        linkSize = size;
        linkFileName = fileName;
        status = '';
      });
      final (fc, fn) = versionFromFilename(fileName);
      final currentLatest = (cfg['latestVersionCode'] as num?)?.toInt() ?? 0;
      final ok = await _confirmVersion(
        title: 'Publish update from link',
        detail: '$fileName${size != null ? ' • ${fmtBytes(size)}' : ''}'
            '${fc != null ? '\nVersion guessed from the file name — confirm below.' : '\nVersion not found in the file name — enter it below.'}',
        detectedCode: fc,
        detectedName: fn,
        currentLatest: currentLatest,
      );
      if (!ok || !mounted) return;
      final versionCode = int.tryParse(latestC.text.trim()) ?? 0;
      if (versionCode <= 0) {
        showToast(context, 'Enter a valid version code', error: true);
        return;
      }
      urlC.text = url;
      await _setCfg({
        'updateUrl': url,
        'latestVersionCode': versionCode,
        'latestVersionName': nameC.text.trim(),
        'updateSize': size ?? 0,
        'updateFileName': fileName,
        'updateSource': 'link',
        'updatePublished': true,
        'updateMessage': msgC.text.trim().isEmpty
            ? 'A new version is available. Please update.'
            : msgC.text.trim(),
        'updatePublishedAt': FieldValue.serverTimestamp(),
      }, 'update_link_publish_v$versionCode');
      if (mounted) {
        showToast(context, 'Update v$versionCode published for all users');
      }
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          status = '';
        });
      }
    }
  }

  Future<void> _saveManual() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await _setCfg({
        'latestVersionCode': int.tryParse(latestC.text.trim()) ?? 0,
        'latestVersionName': nameC.text.trim(),
        'minVersionCode': int.tryParse(minC.text.trim()) ?? 0,
        'updateUrl': urlC.text.trim(),
        'updateMessage': msgC.text.trim(),
        'updateSource': 'manual',
      }, 'update_settings_manual');
      if (mounted) showToast(context, 'Update settings saved');
    } catch (e) {
      if (mounted) showToast(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _field(String label, TextEditingController c, IconData icon,
          {TextInputType? type}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: type,
          style: const TextStyle(color: textMain),
          decoration: inputDeco(label, icon),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: textMain),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('App update',
            style: TextStyle(color: textMain, fontWeight: FontWeight.w900)),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: db.collection('config').doc('app').snapshots(),
        builder: (context, snap) {
          final cfg = snap.data?.data() ?? <String, dynamic>{};
          if (snap.hasData) _loadOnce(cfg);
          final published = cfg['updatePublished'] != false;
          final forced = cfg['forceUpdate'] == true;
          final latest = (cfg['latestVersionCode'] as num?)?.toInt() ?? 0;
          final size = (cfg['updateSize'] as num?)?.toInt() ?? 0;
          final url = (cfg['updateUrl'] ?? '').toString();
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
            children: [
              GlowCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        const Icon(CupertinoIcons.arrow_down_circle_fill,
                            color: Color(0xFF2DD4BF), size: 26),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            latest > 0
                                ? 'Published update: v${(cfg['latestVersionName'] ?? '').toString().isEmpty ? latest : cfg['latestVersionName']} ($latest)'
                                : 'No update published yet',
                            style: const TextStyle(
                                color: textMain,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w900),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: (published && latest > 0
                                    ? const Color(0xFF2DD4BF)
                                    : const Color(0xFFFF6B6B))
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            published && latest > 0 ? 'LIVE' : 'HIDDEN',
                            style: TextStyle(
                                color: published && latest > 0
                                    ? const Color(0xFF2DD4BF)
                                    : const Color(0xFFFF6B6B),
                                fontSize: 11,
                                fontWeight: FontWeight.w900),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 10),
                      Text(
                        'This phone: Lumi Chat v$realVersionName ($realVersionCode)\n'
                        '${(cfg['updateFileName'] ?? '').toString().isEmpty ? '' : 'File: ${cfg['updateFileName']}\n'}'
                        '${size > 0 ? 'Size: ${fmtBytes(size)}\n' : ''}'
                        'Source: ${(cfg['updateSource'] ?? 'manual').toString()}\n'
                        '${url.isEmpty ? 'No APK link set.' : url}',
                        style: const TextStyle(
                            color: textDim, fontSize: 13, height: 1.5),
                      ),
                      const Divider(color: Color(0xFF232B4D), height: 26),
                      MenuRow(
                        icon: CupertinoIcons.eye_fill,
                        title: 'Update published',
                        subtitle: published
                            ? 'Users see the update prompt'
                            : 'Hidden — nobody is prompted',
                        trailing: LumiSwitch(
                          value: published,
                          onChanged: (v) => _setCfg(
                              {'updatePublished': v}, 'update_published=$v'),
                        ),
                      ),
                      MenuRow(
                        icon: CupertinoIcons.lock_fill,
                        title: 'Force update',
                        subtitle: 'Users must update to continue',
                        color: const Color(0xFFFF6B6B),
                        trailing: LumiSwitch(
                          value: forced,
                          onChanged: (v) =>
                              _setCfg({'forceUpdate': v}, 'force_update=$v'),
                        ),
                      ),
                    ]),
              ),
              const SizedBox(height: 18),
              GlowCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Upload APK from this phone',
                          style: TextStyle(
                              color: textMain,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w900)),
                      const SizedBox(height: 6),
                      const Text(
                          'Pick the APK file — version is read from the file, '
                          'it uploads to Cloudflare and publishes automatically.',
                          style: TextStyle(
                              color: textDim, fontSize: 13, height: 1.45)),
                      if (uploadProgress != null) ...[
                        const SizedBox(height: 16),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: LinearProgressIndicator(
                            value: uploadProgress,
                            minHeight: 12,
                            backgroundColor: card2,
                            color: const Color(0xFF2DD4BF),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(status,
                            style: const TextStyle(
                                color: textMain,
                                fontSize: 13,
                                fontWeight: FontWeight.w700)),
                      ] else if (status.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(status,
                            style: const TextStyle(
                                color: textDim, fontSize: 13)),
                      ],
                      const SizedBox(height: 16),
                      lumiActionBtn(
                          busy ? 'Working...' : 'Choose APK & publish',
                          () => _pickAndUpload(cfg)),
                    ]),
              ),
              const SizedBox(height: 18),
              GlowCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Publish from a link',
                          style: TextStyle(
                              color: textMain,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w900)),
                      const SizedBox(height: 6),
                      const Text(
                          'Paste a direct .apk link. Size and version are '
                          'fetched automatically, then you confirm.',
                          style: TextStyle(
                              color: textDim, fontSize: 13, height: 1.45)),
                      const SizedBox(height: 14),
                      _field('Direct APK link', linkC, CupertinoIcons.link),
                      if (linkFileName.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                              '$linkFileName${linkSize != null ? ' • ${fmtBytes(linkSize!)}' : ''}',
                              style: const TextStyle(
                                  color: textDim, fontSize: 13)),
                        ),
                      lumiActionBtn(
                          busy ? 'Working...' : 'Fetch & publish',
                          () => _fetchLink(cfg)),
                    ]),
              ),
              const SizedBox(height: 18),
              GlowCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Manual settings',
                          style: TextStyle(
                              color: textMain,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w900)),
                      const SizedBox(height: 14),
                      _field('Latest version code', latestC,
                          CupertinoIcons.number,
                          type: TextInputType.number),
                      _field('Latest version name', nameC,
                          CupertinoIcons.tag_fill),
                      _field('Min version code (force below this)', minC,
                          CupertinoIcons.number,
                          type: TextInputType.number),
                      _field('Update APK link (direct .apk)', urlC,
                          CupertinoIcons.link),
                      _field('Update message', msgC,
                          CupertinoIcons.text_bubble),
                      lumiActionBtn('Save manual settings', _saveManual),
                    ]),
              ),
            ],
          );
        },
      ),
    );
  }
}
