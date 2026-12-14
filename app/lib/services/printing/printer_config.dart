/// Printer ulanish turi.
enum PrinterConnection {
  none('none', "O'chirilgan"),

  /// Wi-Fi / LAN printer (ESC/POS, odatda 9100-port). Barcha platformalarda ishlaydi.
  network('network', 'Tarmoq (Wi-Fi/LAN)'),

  /// Bluetooth termoprinter (Android, iOS, macOS, Windows).
  bluetooth('bluetooth', 'Bluetooth'),

  /// Kompyuterga USB orqali ulangan va tizimga o'rnatilgan printer
  /// (Windows: spooler RAW, macOS/Linux: CUPS `lp -o raw`, yoki /dev/usb/lp0).
  system('system', 'USB / tizim printeri'),

  /// Server (PosServer.exe) turgan kompyuterga ulangan printer: telefon chekni
  /// sinxronlash serveri orqali yuboradi (Wi-Fi yoki Tailscale orqali).
  server('server', 'Kompyuter printeri (server orqali)'),

  /// Oddiy (lazer, purkagichli, A4) printer: chek PDF ko'rinishida tizimning
  /// chop etish xizmati orqali chiqariladi (Windows/macOS drayveri, Android
  /// "Chop etish" xizmati). Printer nomi bo'sh bo'lsa — har safar tanlash oynasi.
  document('document', 'Oddiy printer (lazer/A4, tizim orqali)');

  const PrinterConnection(this.code, this.label);
  final String code;
  final String label;

  static PrinterConnection fromCode(String? c) =>
      PrinterConnection.values.firstWhere((x) => x.code == c, orElse: () => PrinterConnection.none);
}

/// Printer turi: chek (ESC/POS) yoki yorliq/etiketka printeri (TSPL —
/// Xprinter XP-245B, XP-365B, TSC va o'xshashlar).
enum PrinterKind {
  receipt('receipt', 'Chek printeri'),
  label('label', 'Yorliq (etiketka) printeri');

  const PrinterKind(this.code, this.title);
  final String code;
  final String title;

  static PrinterKind fromCode(String? c) =>
      PrinterKind.values.firstWhere((x) => x.code == c, orElse: () => PrinterKind.receipt);
}

/// Bitta printer sozlamasi. Ilovada 2 ta printer slot bor (masalan:
/// 1-kassa printeri va 2-kassa printeri, yoki kassa + ombor nusxasi).
class PrinterConfig {
  const PrinterConfig({
    this.connection = PrinterConnection.none,
    this.name = '',
    this.address = '',
    this.port = 9100,
    this.paperMm = 80,
    this.copies = 1,
    this.cut = true,
    this.openDrawer = false,
    this.codeTable = 'CP866',
    this.kind = PrinterKind.receipt,
    this.labelWidthMm = 38,
    this.labelHeightMm = 35,
    this.labelGapMm = 2,
    this.docPaper = DocPaper.a4,
  });

  final PrinterConnection connection;

  /// Ko'rinadigan nom (masalan "Kassa 1 — Xprinter").
  final String name;

  /// network: IP manzil; bluetooth: MAC manzil; system: printer nomi yoki /dev/usb/lp0.
  final String address;
  final int port;

  /// Qog'oz kengligi: 58 yoki 80 mm.
  final int paperMm;
  final int copies;
  final bool cut;

  /// Naqd to'lovda pul qutisini ochish (printerga ulangan bo'lsa).
  final bool openDrawer;
  final String codeTable;

  final PrinterKind kind;

  /// Yorliq printeri uchun etiketka o'lchami va oralig'i (mm).
  final double labelWidthMm;
  final double labelHeightMm;
  final double labelGapMm;

  /// Oddiy printer (document) uchun qog'oz formati.
  final DocPaper docPaper;

  /// Oddiy printerda nom bo'sh bo'lishi mumkin — unda tanlash oynasi chiqadi.
  bool get enabled =>
      connection == PrinterConnection.document ||
      (connection != PrinterConnection.none && address.trim().isNotEmpty);

  bool get isDocument => connection == PrinterConnection.document;

  /// Bir qatordagi belgilar soni (Font A).
  int get charsPerLine => paperMm <= 58 ? 32 : 48;

  Map<String, dynamic> toJson() => {
        'connection': connection.code,
        'name': name,
        'address': address,
        'port': port,
        'paperMm': paperMm,
        'copies': copies,
        'cut': cut,
        'openDrawer': openDrawer,
        'codeTable': codeTable,
        'kind': kind.code,
        'labelW': labelWidthMm,
        'labelH': labelHeightMm,
        'labelGap': labelGapMm,
        'docPaper': docPaper.code,
      };

  factory PrinterConfig.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const PrinterConfig();
    return PrinterConfig(
      connection: PrinterConnection.fromCode(j['connection'] as String?),
      name: (j['name'] as String?) ?? '',
      address: (j['address'] as String?) ?? '',
      port: (j['port'] as num?)?.toInt() ?? 9100,
      paperMm: (j['paperMm'] as num?)?.toInt() ?? 80,
      copies: (j['copies'] as num?)?.toInt() ?? 1,
      cut: (j['cut'] as bool?) ?? true,
      openDrawer: (j['openDrawer'] as bool?) ?? false,
      codeTable: (j['codeTable'] as String?) ?? 'CP866',
      kind: PrinterKind.fromCode(j['kind'] as String?),
      labelWidthMm: (j['labelW'] as num?)?.toDouble() ?? 38,
      labelHeightMm: (j['labelH'] as num?)?.toDouble() ?? 35,
      labelGapMm: (j['labelGap'] as num?)?.toDouble() ?? 2,
      docPaper: DocPaper.fromCode(j['docPaper'] as String?),
    );
  }

  PrinterConfig copyWith({
    PrinterConnection? connection,
    String? name,
    String? address,
    int? port,
    int? paperMm,
    int? copies,
    bool? cut,
    bool? openDrawer,
    PrinterKind? kind,
    double? labelWidthMm,
    double? labelHeightMm,
    double? labelGapMm,
    DocPaper? docPaper,
  }) =>
      PrinterConfig(
        connection: connection ?? this.connection,
        name: name ?? this.name,
        address: address ?? this.address,
        port: port ?? this.port,
        paperMm: paperMm ?? this.paperMm,
        copies: copies ?? this.copies,
        cut: cut ?? this.cut,
        openDrawer: openDrawer ?? this.openDrawer,
        codeTable: codeTable,
        kind: kind ?? this.kind,
        labelWidthMm: labelWidthMm ?? this.labelWidthMm,
        labelHeightMm: labelHeightMm ?? this.labelHeightMm,
        labelGapMm: labelGapMm ?? this.labelGapMm,
        docPaper: docPaper ?? this.docPaper,
      );
}

/// Chek qaysi printer(lar)ga chiqariladi.
enum PrintTarget {
  first('first', '1-printer'),
  second('second', '2-printer'),
  both('both', 'Ikkalasi');

  const PrintTarget(this.code, this.label);
  final String code;
  final String label;

  static PrintTarget fromCode(String? c) =>
      PrintTarget.values.firstWhere((x) => x.code == c, orElse: () => PrintTarget.first);
}

/// Oddiy printer uchun qog'oz formati.
enum DocPaper {
  a4('a4', 'A4'),
  a5('a5', 'A5'),
  roll80('roll80', 'Lenta 80 mm'),
  roll58('roll58', 'Lenta 58 mm');

  const DocPaper(this.code, this.label);
  final String code;
  final String label;

  bool get isRoll => this == roll80 || this == roll58;

  static DocPaper fromCode(String? c) => DocPaper.values.firstWhere((x) => x.code == c, orElse: () => DocPaper.a4);
}
