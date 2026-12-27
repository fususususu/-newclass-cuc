import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:excel_plus/excel_plus.dart';

typedef WorkbookSheet = ({String name, List<List<String>> rows});
const maxExamFileBytes = 6 * 1024 * 1024;
const _maxRows = 8000;
const _maxCols = 128;
const _maxCells = 300000;

String _value(CellValue? value) {
  switch (value) {
    case null:
      return '';
    case FormulaCellValue():
      return value.cachedValue?.trim() ?? '';
    case DateCellValue():
      return '${value.year}年${value.month}月${value.day}日';
    case TimeCellValue():
      return '${value.hour}:${value.minute.toString().padLeft(2, '0')}';
    case DateTimeCellValue():
      return '${value.year}年${value.month}月${value.day}日 ${value.hour}:${value.minute.toString().padLeft(2, '0')}';
    case DoubleCellValue():
      if (value.value.isFinite && value.value == value.value.roundToDouble()) {
        return value.value.toInt().toString();
      }
    default:
      break;
  }
  return value.toString().trim();
}

/// 仅在有界解析任务中使用。BIFF8/OLE 与 OOXML 复用同一读取器，
/// 不执行宏或计算公式，不把原始工作表返回给缓存层。
List<WorkbookSheet> readWorkbook(Uint8List bytes) {
  if (bytes.length < 8 || bytes.length > maxExamFileBytes) {
    throw const FormatException('文件为空或超过限制');
  }
  if (bytes[0] == 0x50 && bytes[1] == 0x4b) {
    final zip = ZipDecoder().decodeBytes(bytes);
    if (zip.length > 512 ||
        zip.fold<int>(0, (total, f) => total + f.size) > 24 * 1024 * 1024) {
      throw const FormatException('压缩内容超过限制');
    }
  } else if (bytes[0] != 0xd0 || bytes[1] != 0xcf) {
    throw const FormatException('不是 Excel 工作簿');
  }
  final book = Excel.decodeBytes(bytes, maxRows: _maxRows);
  final sheets = book.tables;
  if (sheets.length > 32) throw const FormatException('工作表过多');
  var cells = 0;
  final result = <WorkbookSheet>[];
  for (final entry in sheets.entries) {
    final sheet = entry.value;
    if (sheet.visibility != SheetVisibility.visible) continue;
    final height = sheet.maxRows, width = sheet.maxColumns;
    cells += height * width;
    if (sheet.isTruncated ||
        height > _maxRows ||
        width > _maxCols ||
        cells > _maxCells) {
      throw const FormatException('工作表过大或不完整');
    }
    final rows = <List<String>>[];
    for (var r = 0; r < height; r++) {
      final src = sheet.row(r);
      rows.add([
        for (var c = 0; c < width; c++)
          c < src.length ? _value(src[c]?.value) : '',
      ]);
    }
    var filled = 0;
    for (final span in sheet.spannedItems) {
      final pair = span.split(':');
      if (pair.length != 2) continue;
      final first = CellIndex.indexByString(pair.first);
      final last = CellIndex.indexByString(pair.last);
      if (first.rowIndex >= height || first.columnIndex >= width) continue;
      final value = rows[first.rowIndex][first.columnIndex];
      for (
        int row = first.rowIndex;
        row <= last.rowIndex && row < height;
        row++
      ) {
        for (
          int col = first.columnIndex;
          col <= last.columnIndex && col < width;
          col++
        ) {
          if (++filled > _maxCells) throw const FormatException('合并区域过多');
          if (rows[row][col].isEmpty) rows[row][col] = value;
        }
      }
    }
    result.add((name: entry.key, rows: rows));
  }
  if (result.isEmpty) throw const FormatException('无可见工作表');
  return result;
}
