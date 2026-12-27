import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'admin_report_query.dart';
import 'approval_priority.dart';

typedef _Thumbnail = ({Uint8List png, int width, int height});

Future<_Thumbnail> _thumbnail(Uint8List data) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(data),
    getTargetSize: (width, height) {
      final scale = math.min(1.0, math.min(144 / width, 88 / height));
      return ui.TargetImageSize(
        width: math.max(1, (width * scale).round()),
        height: math.max(1, (height * scale).round()),
      );
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return (
        png: Uint8List.sublistView(png),
        width: image.width,
        height: image.height,
      );
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

Future<({List<int> bytes, int unavailable})> prepareAdminWorkbook(
  List<AdminReportRow> reports, {
  required bool includeReporterEmail,
  required Map<String, ReportPriority> priorities,
}) async {
  final rows = AdminCsvExporter.buildReportRows(
    reports,
    includeReporterEmail: includeReporterEmail,
    priorities: priorities,
  );
  rows.first.addAll(['Street', 'Photo']);
  final photos = <int, _Thumbnail>{};
  var unavailable = 0;
  final client = http.Client();
  try {
    Future<void> addPhoto(int i) async {
      final report = reports[i];
      final row = rows[i + 1];
      row.add(
        report.streetName.isEmpty ? 'Street not recorded' : report.streetName,
      );
      if (report.imageUrl.isEmpty) {
        row.add('No photo');
        return;
      }
      try {
        final uri = Uri.parse(report.imageUrl);
        if (!['http', 'https'].contains(uri.scheme)) {
          throw const FormatException();
        }
        final response = await client
            .get(uri)
            .timeout(const Duration(seconds: 10));
        if (response.statusCode != 200) throw StateError('Photo unavailable');
        photos[i + 1] = await _thumbnail(response.bodyBytes);
        row.add(null);
      } catch (_) {
        unavailable++;
        row.add('Photo unavailable');
      }
    }

    for (var i = 0; i < reports.length; i += 4) {
      await Future.wait([
        for (var j = i; j < math.min(i + 4, reports.length); j++) addPhoto(j),
      ]);
    }
  } finally {
    client.close();
  }
  return (bytes: _encodeWorkbook(rows, photos), unavailable: unavailable);
}

List<int> buildAdminReportsWorkbook(List<List<Object?>> rows) =>
    _encodeWorkbook(rows, const {});

List<int> _encodeWorkbook(
  List<List<Object?>> rows,
  Map<int, _Thumbnail> photos,
) {
  final workbook = Excel.createExcel();
  workbook.rename('Sheet1', 'Reports');
  final sheet = workbook['Reports'];
  for (final row in rows) {
    sheet.appendRow([
      for (final value in row)
        switch (value) {
          null => null,
          int n => IntCellValue(n),
          double n when n.isFinite => DoubleCellValue(n),
          double _ => null,
          bool b => BoolCellValue(b),
          _ => TextCellValue(value.toString()),
        },
    ]);
  }
  for (final row in photos.keys) {
    sheet.setRowHeight(row, 72);
  }
  final headerStyle = CellStyle(bold: true);
  for (var column = 0; column < rows.first.length; column++) {
    final index = CellIndex.indexByColumnRow(columnIndex: column, rowIndex: 0);
    sheet.cell(index).cellStyle = headerStyle;
    sheet.setColumnWidth(column, 24);
  }
  // The excel package writes cells and styles but has no drawing or filter API.
  final archive = ZipDecoder().decodeBytes(workbook.encode()!);
  XmlDocument readPart(String path) => XmlDocument.parse(
    utf8.decode(archive.findFile(path)!.content as List<int>),
  );
  void put(String path, List<int> bytes) =>
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
  const sheetPath = 'xl/worksheets/sheet1.xml';
  final sheetXml = readPart(sheetPath);
  final data = sheetXml.rootElement.getElement('sheetData')!;
  final column = rows.first.length - 1;
  final last = getColumnAlphabet(column);
  sheetXml.rootElement.children.insert(
    sheetXml.rootElement.children.indexOf(data) + 1,
    XmlElement(XmlName('autoFilter'), [
      XmlAttribute(XmlName('ref'), 'A1:$last${rows.length}'),
    ]),
  );
  if (photos.isNotEmpty) {
    const rel =
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
    const drawing = 'http://schemas.openxmlformats.org/drawingml/2006';
    const typesPath = '[Content_Types].xml';
    final types = readPart(typesPath);
    types.rootElement.children.add(
      XmlElement(XmlName('Default'), [
        XmlAttribute(XmlName('Extension'), 'png'),
        XmlAttribute(XmlName('ContentType'), 'image/png'),
      ]),
    );
    put(typesPath, utf8.encode(types.toXmlString()));
    sheetXml.rootElement.children.add(
      XmlElement(XmlName('drawing'), [
        XmlAttribute(XmlName('id', 'r'), 'rId1'),
      ]),
    );
    final anchors = StringBuffer();
    final links = StringBuffer();
    for (final entry in photos.entries) {
      final row = entry.key, photo = entry.value;
      put('xl/media/photo$row.png', photo.png);
      links.write(
        '<Relationship Id="rId$row" Type="$rel/image" Target="../media/photo$row.png"/>',
      );
      String corner(String tag, int x, int y) =>
          '<xdr:$tag><xdr:col>$column</xdr:col><xdr:colOff>${x * 9525}</xdr:colOff><xdr:row>$row</xdr:row><xdr:rowOff>${y * 9525}</xdr:rowOff></xdr:$tag>';
      anchors.write(
        '<xdr:twoCellAnchor>${corner("from", 3, 3)}${corner("to", 3 + photo.width, 3 + photo.height)}'
        '<xdr:pic><xdr:nvPicPr><xdr:cNvPr id="$row" name="Report photo $row"/><xdr:cNvPicPr/></xdr:nvPicPr>'
        '<xdr:blipFill><a:blip r:embed="rId$row"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill>'
        '<xdr:spPr><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic><xdr:clientData/></xdr:twoCellAnchor>',
      );
    }
    put(
      'xl/drawings/drawing1.xml',
      utf8.encode(
        '<xdr:wsDr xmlns:xdr="$drawing/spreadsheetDrawing" xmlns:a="$drawing/main" xmlns:r="$rel">$anchors</xdr:wsDr>',
      ),
    );
    put(
      'xl/drawings/_rels/drawing1.xml.rels',
      utf8.encode(
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">$links</Relationships>',
      ),
    );
  }
  put(sheetPath, utf8.encode(sheetXml.toXmlString()));
  return ZipEncoder().encode(archive)!;
}
