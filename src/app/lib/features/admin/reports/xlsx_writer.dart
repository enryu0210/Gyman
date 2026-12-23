import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

// 표의 제한된 서식만 사용한다. 셀 스타일 순서는 아래 cellXfs와 일치해야 한다.
enum CellStyle { text, title, header, won, count, percent, highlight, note }

typedef Cell = ({Object? value, CellStyle style});
Cell cell(Object? value, [CellStyle style = CellStyle.text]) =>
    (value: value, style: style);

class ReportSheet {
  const ReportSheet(this.name, this.widths, this.rows, {this.filterRow});
  final String name;
  final List<int> widths;
  final List<List<Cell>> rows;
  final int? filterRow;
}

const _main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _links =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _relationships =
    'http://schemas.openxmlformats.org/package/2006/relationships';
const _types = 'application/vnd.openxmlformats-officedocument.spreadsheetml';

// 직원 이름에 등호나 따옴표가 들어가도 수식과 외부 링크로 해석되지 않도록
// 문자열은 모두 인라인 텍스트로 기록하고 XML에서 허용하지 않는 제어 문자는 제거한다.
String _text(String s) => const HtmlEscape().convert(
  s.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]'), ''),
);

String _cellXml(Cell c, String ref) {
  final v = c.value;
  final attr = 'r="$ref" s="${c.style.index}"';
  if (v == null) return '<c $attr/>';
  if (v is num) return '<c $attr><v>$v</v></c>';
  return '<c $attr t="inlineStr"><is><t xml:space="preserve">${_text(v.toString())}</t></is></c>';
}

String _column(int index) => String.fromCharCode(65 + index);

String _sheetXml(ReportSheet sheet) {
  final bottom = sheet.rows.length;
  final right = _column(sheet.widths.length - 1);
  final frozen = sheet.filterRow ?? 2;
  final xml = StringBuffer('<worksheet xmlns="$_main">')
    ..write(
      '<sheetViews><sheetView workbookViewId="0" showGridLines="0">'
      '<pane ySplit="$frozen" topLeftCell="A${frozen + 1}" activePane="bottomLeft" state="frozen"/>'
      '</sheetView></sheetViews><cols>',
    );
  for (final (i, w) in sheet.widths.indexed) {
    xml.write(
      '<col min="${i + 1}" max="${i + 1}" width="$w" customWidth="1"/>',
    );
  }
  xml.write('</cols><sheetData>');
  final merged = <String>[];
  for (final (i, row) in sheet.rows.indexed) {
    final n = i + 1;
    final whole = row.length == 1;
    if (whole) merged.add('<mergeCell ref="A$n:$right$n"/>');
    xml.write(
      '<row r="$n" ht="${i == 0
          ? 34
          : whole
          ? 32
          : 24}" customHeight="1">',
    );
    for (final (k, c) in row.indexed) {
      xml.write(_cellXml(c, '${_column(k)}$n'));
    }
    xml.write('</row>');
  }
  xml.write('</sheetData>');
  if (sheet.filterRow != null && bottom > sheet.filterRow!) {
    xml.write('<autoFilter ref="A${sheet.filterRow}:$right$bottom"/>');
  }
  if (merged.isNotEmpty) {
    xml.write(
      '<mergeCells count="${merged.length}">${merged.join()}</mergeCells>',
    );
  }
  xml.write('</worksheet>');
  return xml.toString();
}

Uint8List encodeWorkbook(List<ReportSheet> sheets) {
  final zip = Archive();
  void add(String name, String xml) => zip.addFile(
    ArchiveFile.string(
      name,
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>$xml',
    ),
  );
  final types = StringBuffer(
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/xl/workbook.xml" ContentType="$_types.sheet.main+xml"/>'
    '<Override PartName="/xl/styles.xml" ContentType="$_types.styles+xml"/>',
  );
  final book = StringBuffer(
    '<workbook xmlns="$_main" xmlns:r="$_links"><sheets>',
  );
  final rel = StringBuffer('<Relationships xmlns="$_relationships">');
  for (final (i, sheet) in sheets.indexed) {
    final n = i + 1;
    final path = 'worksheets/sheet$n.xml';
    types.write(
      '<Override PartName="/xl/$path" ContentType="$_types.worksheet+xml"/>',
    );
    book.write(
      '<sheet name="${_text(sheet.name)}" sheetId="$n" r:id="rId$n"/>',
    );
    rel.write(
      '<Relationship Id="rId$n" Type="$_links/worksheet" Target="$path"/>',
    );
    add('xl/$path', _sheetXml(sheet));
  }
  add('[Content_Types].xml', '$types</Types>');
  add(
    '_rels/.rels',
    '<Relationships xmlns="$_relationships"><Relationship Id="rId1" Type="$_links/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  );
  add('xl/workbook.xml', '$book</sheets></workbook>');
  add(
    'xl/_rels/workbook.xml.rels',
    '$rel<Relationship Id="styles" Type="$_links/styles" Target="styles.xml"/></Relationships>',
  );
  add('xl/styles.xml', _styles);
  return ZipEncoder().encodeBytes(zip);
}

const _styles =
    '''
<styleSheet xmlns="$_main">
<numFmts count="2">
<numFmt numFmtId="164" formatCode="#,##0&quot;원&quot;;-#,##0&quot;원&quot;;0&quot;원&quot;"/>
<numFmt numFmtId="165" formatCode="0.0%;-0.0%;0.0%"/>
</numFmts>
<fonts count="3">
<font><sz val="11"/><color rgb="FF16181D"/><name val="맑은 고딕"/></font>
<font><b/><sz val="15"/><color rgb="FFFFFFFF"/><name val="맑은 고딕"/></font>
<font><b/><sz val="11"/><color rgb="FF16181D"/><name val="맑은 고딕"/></font>
</fonts>
<fills count="5">
<fill><patternFill patternType="none"/></fill>
<fill><patternFill patternType="gray125"/></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FF16181D"/></patternFill></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FFC6FF00"/></patternFill></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FFF3F5F1"/></patternFill></fill>
</fills>
<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
<cellXfs count="8">
<xf xfId="0" fontId="0" fillId="0" borderId="0" numFmtId="0" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
<xf xfId="0" fontId="1" fillId="2" borderId="0" numFmtId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center" indent="1"/></xf>
<xf xfId="0" fontId="2" fillId="4" borderId="0" numFmtId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center"/></xf>
<xf xfId="0" fontId="0" fillId="0" borderId="0" numFmtId="164" applyNumberFormat="1"/>
<xf xfId="0" fontId="0" fillId="0" borderId="0" numFmtId="3" applyNumberFormat="1"/>
<xf xfId="0" fontId="0" fillId="0" borderId="0" numFmtId="165" applyNumberFormat="1"/>
<xf xfId="0" fontId="2" fillId="3" borderId="0" numFmtId="164" applyNumberFormat="1" applyFont="1" applyFill="1"/>
<xf xfId="0" fontId="0" fillId="4" borderId="0" numFmtId="0" applyFill="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
</cellXfs>
<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
</styleSheet>''';
